import XCTest
@testable import BleForge

final class SelfDescribingLoaderTests: XCTestCase {
    func testChannel2SelfDescribingFetchFromMockRobot() throws {
        let transport = MockBLETransport()
        let loader = SelfDescribingLoader()

        let connectedExp = expectation(description: "Mock connected")
        let loadedExp = expectation(description: "Self-describing profile loaded")
        var loadedPackage: ProfilePackage?

        transport.onConnectionStateChanged = { state in
            if state.isConnected { connectedExp.fulfill() }
        }
        transport.onCharacteristicUpdated = { svc, ch, data in
            loader.handleCharacteristicUpdate(serviceUUID: svc, characteristicUUID: ch, data: data)
        }
        loader.onCompleted = { pkg in
            loadedPackage = pkg
            loadedExp.fulfill()
        }
        loader.onFailed = { err in
            XCTFail("Self-describing load failed: \(err)")
        }

        transport.connect(deviceID: MockBLETransport.mockRobotID)
        wait(for: [connectedExp], timeout: 2.0)

        loader.start(using: transport)
        wait(for: [loadedExp], timeout: 4.0)

        XCTAssertEqual(loadedPackage?.source, .bleSelfDescribing)
        XCTAssertEqual(loadedPackage?.manifest.id, BuiltinTemplates.robotChassisLua().manifest.id)
        XCTAssertEqual(loadedPackage?.manifest.runtime, .lua)

        // Ensure loaded package compiles cleanly in Lua engine
        let runtime = RuntimeContainer()
        if let pkg = loadedPackage, case .failure(let err) = runtime.hotSwap(package: pkg) {
            XCTFail("Loaded self-describing package failed hotSwap: \(err)")
        }
        transport.disconnect()
    }

    func testChannel2RejectsCorruptedChecksum() throws {
        let transport = MockBLETransport()
        let loader = SelfDescribingLoader()

        let connectedExp = expectation(description: "Mock connected")
        let failedExp = expectation(description: "Corrupted payload rejected")
        var receivedError: Error?

        transport.onConnectionStateChanged = { state in
            if state.isConnected { connectedExp.fulfill() }
        }
        transport.onCharacteristicUpdated = { svc, ch, data in
            var mutated = data
            // Corrupt a payload byte inside chunk 0
            if ch == BleForgeUUIDs.selfDescribingData, mutated.count > 10, mutated[0] == 0, mutated[1] == 0 {
                mutated[10] ^= 0xFF
            }
            loader.handleCharacteristicUpdate(serviceUUID: svc, characteristicUUID: ch, data: mutated)
        }
        loader.onCompleted = { _ in
            XCTFail("Corrupted self-describing payload must not succeed")
        }
        loader.onFailed = { err in
            receivedError = err
            failedExp.fulfill()
        }

        transport.connect(deviceID: MockBLETransport.mockSensorID)
        wait(for: [connectedExp], timeout: 2.0)

        loader.start(using: transport)
        wait(for: [failedExp], timeout: 4.0)

        XCTAssertEqual(receivedError as? SelfDescribingError, .checksumMismatch)
        transport.disconnect()
    }
}
