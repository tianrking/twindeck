import XCTest
@testable import BleForge

final class Channel1Tests: XCTestCase {
    func testLANHotReloadServerHealthAndAtomicReload() throws {
        let runtime = RuntimeContainer()
        let initialPkg = BuiltinTemplates.robotChassisLua()
        _ = runtime.hotSwap(package: initialPkg)

        let server = LANHotReloadServer()
        let readyExp = expectation(description: "LAN server ready")
        var boundPort: UInt16 = 0

        server.onStatusChanged = { running, port, _ in
            if running && port > 0 && boundPort == 0 {
                boundPort = port
                readyExp.fulfill()
            }
        }
        server.healthProvider = {
            LANHealthSnapshot(
                status: "ok",
                deviceName: "TestPhone",
                activeProfileID: runtime.activePackage?.manifest.id ?? "",
                revision: runtime.activePackage?.revision ?? "",
                bleConnected: true,
                port: boundPort
            )
        }
        server.onReceivePackage = { pkg in
            runtime.hotSwap(package: pkg)
        }

        server.start(port: 0, serviceName: "BleForgeUnitTest", enableBonjour: false)
        wait(for: [readyExp], timeout: 3.0)
        defer { server.stop() }

        // 1. GET /api/v1/health
        let healthExp = expectation(description: "Health 200")
        let healthURL = URL(string: "http://127.0.0.1:\(boundPort)/api/v1/health")!
        URLSession.shared.dataTask(with: healthURL) { data, resp, err in
            XCTAssertNil(err)
            XCTAssertEqual((resp as? HTTPURLResponse)?.statusCode, 200)
            if let data, let snap = try? JSONDecoder().decode(LANHealthSnapshot.self, from: data) {
                XCTAssertEqual(snap.activeProfileID, initialPkg.manifest.id)
                XCTAssertTrue(snap.bleConnected)
            } else {
                XCTFail("Failed to decode health response")
            }
            healthExp.fulfill()
        }.resume()
        wait(for: [healthExp], timeout: 3.0)

        // 2. POST /api/v1/reload with valid GZIP .blepkg -> 200 OK
        var updatedPkg = BuiltinTemplates.sensorHubJS()
        updatedPkg.revision = "lan-push-v2"
        let gzipBody = try updatedPkg.encodeBinary(compressed: true)

        let reloadOKExp = expectation(description: "Reload 200")
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(boundPort)/api/v1/reload")!)
        req.httpMethod = "POST"
        req.httpBody = gzipBody
        URLSession.shared.dataTask(with: req) { _, resp, err in
            XCTAssertNil(err)
            XCTAssertEqual((resp as? HTTPURLResponse)?.statusCode, 200)
            reloadOKExp.fulfill()
        }.resume()
        wait(for: [reloadOKExp], timeout: 3.0)
        XCTAssertEqual(runtime.activePackage?.revision, "lan-push-v2")

        // 3. POST /api/v1/reload with syntax-broken Lua -> 422 and preserves lan-push-v2
        var brokenPkg = BuiltinTemplates.robotChassisLua()
        brokenPkg.revision = "broken-v3"
        brokenPkg.script = "function encode(a) return { -- unclosed"
        let brokenBody = try brokenPkg.encodeBinary(compressed: true)

        let reloadFailExp = expectation(description: "Reload 422")
        var badReq = URLRequest(url: URL(string: "http://127.0.0.1:\(boundPort)/api/v1/reload")!)
        badReq.httpMethod = "POST"
        badReq.httpBody = brokenBody
        URLSession.shared.dataTask(with: badReq) { _, resp, err in
            XCTAssertNil(err)
            XCTAssertEqual((resp as? HTTPURLResponse)?.statusCode, 422)
            reloadFailExp.fulfill()
        }.resume()
        wait(for: [reloadFailExp], timeout: 3.0)
        XCTAssertEqual(runtime.activePackage?.revision, "lan-push-v2")
    }

    func testMQTTCodecAndFragmentedStreamParsing() throws {
        // Test multi-byte remaining length encoding/decoding
        for sampleLen in [0, 127, 128, 16_383, 16_384, 65_535] {
            let encoded = MQTTPacketCodec.encodeRemainingLength(sampleLen)
            let decoded = MQTTPacketCodec.decodeRemainingLength(encoded, startOffset: 0)
            XCTAssertEqual(decoded?.0, sampleLen)
            XCTAssertEqual(decoded?.1, encoded.count)
        }

        // Test CONNECT / SUBSCRIBE packet construction
        let cfg = MQTTConfig(host: "127.0.0.1", port: 1883, topic: "bleforge/bot", clientID: "bf-test", username: "dev", password: "secret")
        let connectPkt = MQTTPacketCodec.buildConnect(config: cfg)
        XCTAssertEqual(connectPkt.first, 0x10)
        let subPkt = MQTTPacketCodec.buildSubscribe(packetID: 7, topic: cfg.topic, qos: 1)
        XCTAssertEqual(subPkt.first, 0x82)

        // Test fragmented + coalesced PUBLISH stream with real GZIP .blepkg payload
        let payload = try BuiltinTemplates.robotChassisLua().encodeBinary(compressed: true)
        let pub1 = MQTTPacketCodec.buildPublish(topic: "bleforge/bot", payload: payload, qos: 1, packetID: 42)
        let connack = Data([0x20, 0x02, 0x00, 0x00])
        let pingresp = Data([0xD0, 0x00])
        let combined = connack + pub1 + pingresp

        // Feed in small irregular TCP chunks to test reassembly
        let parser = MQTTStreamParser()
        var received: [MQTTIncomingPacket] = []
        var offset = 0
        while offset < combined.count {
            let end = min(offset + 19, combined.count)
            received.append(contentsOf: parser.feed(combined.subdata(in: offset..<end)))
            offset = end
        }

        XCTAssertEqual(received.count, 3)
        XCTAssertEqual(received[0], .connack(returnCode: 0))
        if case .publish(let topic, let qos, let pid, let rxPayload) = received[1] {
            XCTAssertEqual(topic, "bleforge/bot")
            XCTAssertEqual(qos, 1)
            XCTAssertEqual(pid, 42)
            let decodedPkg = try ProfilePackage.decodeBinary(rxPayload, overrideSource: .mqtt)
            XCTAssertEqual(decodedPkg.manifest.id, BuiltinTemplates.robotChassisLua().manifest.id)
        } else {
            XCTFail("Expected publish packet at index 1")
        }
        XCTAssertEqual(received[2], .pingresp)
    }
}
