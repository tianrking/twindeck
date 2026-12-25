import XCTest
@testable import BleForge

final class BLECoreTests: XCTestCase {
    func testBLEChunkerSplitsPayloadByMTU() {
        let payload = Data(repeating: 0xAB, count: 105)
        let chunks = BLEChunker.split(payload, mtuPayloadSize: 20)
        XCTAssertEqual(chunks.count, 6)
        XCTAssertEqual(chunks[0].count, 20)
        XCTAssertEqual(chunks[5].count, 5)
        let reassembled = chunks.reduce(Data(), +)
        XCTAssertEqual(reassembled, payload)
    }

    func testMockRobotEndToEndWithLuaRuntime() throws {
        let transport = MockBLETransport()
        let runtime = RuntimeContainer()
        let pkg = BuiltinTemplates.robotChassisLua()
        if case .failure(let err) = runtime.hotSwap(package: pkg) {
            XCTFail("Robot template failed to load: \(err)")
        }

        let connectedExp = expectation(description: "Mock robot connected")
        let telemetryExp = expectation(description: "Decoded telemetry received")
        var armedObserved = false

        transport.onConnectionStateChanged = { state in
            if state.isConnected {
                connectedExp.fulfill()
            }
        }
        transport.onCharacteristicUpdated = { _, ch, data in
            guard ch == BleForgeUUIDs.robotRX else { return }
            if let decoded = try? runtime.decode(alias: "rx", bytes: Array(data), state: [:]) {
                if decoded.values["armed"]?.boolValue == true, !armedObserved {
                    armedObserved = true
                    XCTAssertGreaterThan(decoded.values["battery"]?.doubleValue ?? 0, 10.0)
                    telemetryExp.fulfill()
                }
            }
        }

        transport.startScan()
        transport.connect(deviceID: MockBLETransport.mockRobotID)
        wait(for: [connectedExp], timeout: 2.0)

        try transport.setNotify(serviceUUID: BleForgeUUIDs.robotService, characteristicUUID: BleForgeUUIDs.robotRX, enabled: true)

        guard let encoded = try runtime.encode(action: "set_armed", value: .bool(true), state: [:]) else {
            return XCTFail("Expected Lua encode result")
        }
        try transport.write(serviceUUID: BleForgeUUIDs.robotService, characteristicUUID: BleForgeUUIDs.robotTX, data: Data(encoded.bytes), mode: .withoutResponse)

        wait(for: [telemetryExp], timeout: 2.0)
        transport.disconnect()
    }
}
