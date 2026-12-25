import XCTest
@testable import BleForge

final class WSBridgeTests: XCTestCase {
    func testWSFrameCodecMasksAndUnmasksPayloads() {
        // Construct a masked client frame for "hello"
        let text = Data("hello".utf8)
        let mask: [UInt8] = [0x12, 0x34, 0x56, 0x78]
        var wire = Data([0x81, 0x80 | UInt8(text.count)])
        wire.append(contentsOf: mask)
        for (i, b) in text.enumerated() {
            wire.append(b ^ mask[i & 3])
        }

        let frames = WSFrameCodec.parseFrames(from: &wire)
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames[0].opcode, WSFrame.opcodeText)
        XCTAssertEqual(String(data: frames[0].payload, encoding: .utf8), "hello")
        XCTAssertTrue(wire.isEmpty)
    }

    func testBidirectionalWebSocketBridgeControlsMockBLEAndStreamsRX() throws {
        let transport = MockBLETransport()
        let runtime = RuntimeContainer()
        _ = runtime.hotSwap(package: BuiltinTemplates.robotChassisLua())

        let server = LANHotReloadServer()
        let readyExp = expectation(description: "LAN/WS server ready")
        var boundPort: UInt16 = 0

        server.onStatusChanged = { running, port, _ in
            if running && port > 0 && boundPort == 0 {
                boundPort = port
                readyExp.fulfill()
            }
        }
        server.welcomeSnapshotProvider = {
            WSBridgeEventEnvelope(type: "welcome", ok: true, bleConnected: true, profileId: runtime.activePackage?.manifest.id)
        }
        server.onWSCommand = { cmd, reply in
            if cmd.type == "action", let action = cmd.action {
                do {
                    if let encoded = try runtime.encode(action: action, value: cmd.value ?? .null, state: [:]) {
                        try transport.write(
                            serviceUUID: BleForgeUUIDs.robotService,
                            characteristicUUID: BleForgeUUIDs.robotTX,
                            data: Data(encoded.bytes),
                            mode: .withoutResponse
                        )
                        reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: true, hex: ProtocolCryptoHelper.toHex(encoded.bytes)))
                    }
                } catch {
                    reply(WSBridgeEventEnvelope(type: "ack", id: cmd.id, ok: false, error: error.localizedDescription))
                }
            }
        }

        let connectedExp = expectation(description: "Mock robot connected")
        transport.onConnectionStateChanged = { state in
            if state.isConnected { connectedExp.fulfill() }
        }
        transport.onCharacteristicUpdated = { svc, ch, data in
            guard ch == BleForgeUUIDs.robotRX else { return }
            let decoded = try? runtime.decode(alias: "rx", bytes: Array(data), state: [:])
            server.broadcastWSEvent(WSBridgeEventEnvelope(
                type: "ble_rx",
                service: svc,
                characteristic: ch,
                alias: "rx",
                hex: ProtocolCryptoHelper.toHex(Array(data)),
                base64: data.base64EncodedString(),
                length: data.count,
                decoded: decoded?.values
            ))
        }

        transport.connect(deviceID: MockBLETransport.mockRobotID)
        wait(for: [connectedExp], timeout: 2.0)
        try transport.setNotify(serviceUUID: BleForgeUUIDs.robotService, characteristicUUID: BleForgeUUIDs.robotRX, enabled: true)

        server.start(port: 0, serviceName: "BleForgeWSTest", enableBonjour: false)
        wait(for: [readyExp], timeout: 3.0)
        defer {
            server.stop()
            transport.disconnect()
        }

        // Connect real URLSessionWebSocketTask to ws://127.0.0.1:<port>/api/v1/ws
        let wsURL = URL(string: "ws://127.0.0.1:\(boundPort)/api/v1/ws")!
        let wsTask = URLSession.shared.webSocketTask(with: wsURL)
        wsTask.resume()
        defer { wsTask.cancel(with: .goingAway, reason: nil) }

        let welcomeExp = expectation(description: "Received welcome")
        let ackExp = expectation(description: "Received action ack")
        let rxExp = expectation(description: "Received armed ble_rx over WS")
        var fulfilledWelcome = false
        var fulfilledAck = false
        var fulfilledRX = false

        func listen() {
            wsTask.receive { result in
                guard case .success(let msg) = result, case .string(let text) = msg else { return }
                if let data = text.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let type = obj["type"] as? String {
                    if type == "welcome" && !fulfilledWelcome {
                        fulfilledWelcome = true
                        welcomeExp.fulfill()
                    } else if type == "ack" && (obj["id"] as? String) == "cmd-arm" && (obj["ok"] as? Bool) == true && !fulfilledAck {
                        fulfilledAck = true
                        ackExp.fulfill()
                    } else if type == "ble_rx",
                              let decoded = obj["decoded"] as? [String: Any],
                              (decoded["armed"] as? Bool) == true,
                              !fulfilledRX {
                        fulfilledRX = true
                        rxExp.fulfill()
                    }
                }
                if !(fulfilledWelcome && fulfilledAck && fulfilledRX) {
                    listen()
                }
            }
        }
        listen()

        wait(for: [welcomeExp], timeout: 3.0)

        // PC sends remote Lua action command over WS to arm the robot via iPhone BLE!
        let cmdJSON = #"{"id":"cmd-arm","type":"action","action":"set_armed","value":true}"#
        wsTask.send(.string(cmdJSON)) { err in
            XCTAssertNil(err)
        }

        wait(for: [ackExp, rxExp], timeout: 3.0)
    }
}
