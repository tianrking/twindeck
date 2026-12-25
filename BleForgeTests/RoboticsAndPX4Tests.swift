import XCTest
@testable import BleForge

final class RoboticsAndPX4Tests: XCTestCase {
    func testAllBuiltinRoboticsAndPX4TemplatesValidateAndCompile() throws {
        let all = BuiltinTemplates.all()
        XCTAssertEqual(all.count, 18)
        XCTAssertEqual(NvidiaRobotTemplates.all().count, 6)
        XCTAssertEqual(RoboticsAndPX4Templates.all().count, 7)
        XCTAssertEqual(DynamicRigTemplates.all().count, 2)

        let container = RuntimeContainer()
        for pkg in all {
            XCTAssertNoThrow(try ManifestValidator.validate(pkg.manifest), "Manifest failed: \(pkg.manifest.id)")
            switch container.hotSwap(package: pkg) {
            case .success:
                break
            case .failure(let err):
                XCTFail("Template \(pkg.manifest.id) failed to compile/load: \(err)")
            }
        }
    }

    func testPX4ServoCommandEncodingForFixedWingAndUUV() throws {
        let runtime = RuntimeContainer()
        _ = runtime.hotSwap(package: RoboticsAndPX4Templates.px4UUVSubmarine())
        guard let servoCmd = try runtime.encode(action: "px4_servo", value: .object(["joint": .string("s7"), "value": .double(1750)]), state: [:]) else {
            return XCTFail("Expected MAVLink v2 DO_SET_SERVO frame")
        }
        XCTAssertEqual(servoCmd.bytes.first, 0xFD)
        XCTAssertEqual(servoCmd.bytes[7], 76) // COMMAND_LONG
    }

    func testPX4MavlinkV2EndToEndWithMockFlightController() throws {
        let transport = MockBLETransport()
        let runtime = RuntimeContainer()
        let px4Pkg = RoboticsAndPX4Templates.px4Multicopter()
        if case .failure(let err) = runtime.hotSwap(package: px4Pkg) {
            XCTFail("PX4 template load failed: \(err)")
        }

        let connectedExp = expectation(description: "Mock PX4 connected")
        let armedExp = expectation(description: "PX4 HEARTBEAT reports ARMED")
        let attitudeExp = expectation(description: "PX4 ATTITUDE decoded")
        var gotArmed = false
        var gotAttitude = false

        transport.onConnectionStateChanged = { state in
            if state.isConnected { connectedExp.fulfill() }
        }
        transport.onCharacteristicUpdated = { _, ch, data in
            guard ch == BleForgeUUIDs.mavlinkRX else { return }
            if let dec = try? runtime.decode(alias: "rx", bytes: Array(data), state: [:]) {
                if dec.values["armed"]?.boolValue == true && !gotArmed {
                    gotArmed = true
                    armedExp.fulfill()
                }
                if dec.values["pitch"]?.doubleValue != nil && dec.values["roll"]?.doubleValue != nil && !gotAttitude {
                    gotAttitude = true
                    attitudeExp.fulfill()
                }
            }
        }

        transport.connect(deviceID: MockBLETransport.mockPX4ID)
        wait(for: [connectedExp], timeout: 2.0)
        try transport.setNotify(serviceUUID: BleForgeUUIDs.mavlinkService, characteristicUUID: BleForgeUUIDs.mavlinkRX, enabled: true)

        // Encode authentic MAVLink v2 COMMAND_LONG (MAV_CMD_COMPONENT_ARM_DISARM = 400)
        guard let armCmd = try runtime.encode(action: "px4_arm", value: .bool(true), state: [:]) else {
            return XCTFail("Expected MAVLink v2 ARM frame")
        }
        XCTAssertEqual(armCmd.bytes.first, 0xFD) // MAVLink v2 STX
        XCTAssertEqual(armCmd.bytes[7], 76)      // COMMAND_LONG msgid=76
        try transport.write(serviceUUID: BleForgeUUIDs.mavlinkService, characteristicUUID: BleForgeUUIDs.mavlinkTX, data: Data(armCmd.bytes), mode: .withoutResponse)

        // Also send right joystick pitch/roll via MANUAL_CONTROL (69)
        guard let rcCmd = try runtime.encode(action: "rc_right", value: .object(["x": .double(0.5), "y": .double(0.4)]), state: [:]) else {
            return XCTFail("Expected MAVLink v2 MANUAL_CONTROL frame")
        }
        XCTAssertEqual(rcCmd.bytes.first, 0xFD)
        XCTAssertEqual(rcCmd.bytes[7], 69)
        try transport.write(serviceUUID: BleForgeUUIDs.mavlinkService, characteristicUUID: BleForgeUUIDs.mavlinkTX, data: Data(rcCmd.bytes), mode: .withoutResponse)

        wait(for: [armedExp, attitudeExp], timeout: 3.0)
        transport.disconnect()
    }

    func testRoboticArm6DOFJointTrackingWithMockArm() throws {
        let transport = MockBLETransport()
        let runtime = RuntimeContainer()
        let armPkg = RoboticsAndPX4Templates.roboticArm6DOF()
        if case .failure(let err) = runtime.hotSwap(package: armPkg) {
            XCTFail("Arm template load failed: \(err)")
        }

        let connectedExp = expectation(description: "Mock Arm connected")
        let jointMovedExp = expectation(description: "Arm J1 moved toward 45 deg")
        var observedMove = false

        transport.onConnectionStateChanged = { state in
            if state.isConnected { connectedExp.fulfill() }
        }
        transport.onCharacteristicUpdated = { _, ch, data in
            guard ch == BleForgeUUIDs.armRX else { return }
            if let dec = try? runtime.decode(alias: "rx", bytes: Array(data), state: [:]),
               let j1 = dec.values["j1"]?.doubleValue,
               j1 > 10.0, !observedMove {
                observedMove = true
                jointMovedExp.fulfill()
            }
        }

        transport.connect(deviceID: MockBLETransport.mockArmID)
        wait(for: [connectedExp], timeout: 2.0)
        try transport.setNotify(serviceUUID: BleForgeUUIDs.armService, characteristicUUID: BleForgeUUIDs.armRX, enabled: true)

        guard let moveCmd = try runtime.encode(action: "set_joint", value: .object(["joint": .string("j1"), "value": .double(45.0)]), state: [:]) else {
            return XCTFail("Expected Arm joint command")
        }
        try transport.write(serviceUUID: BleForgeUUIDs.armService, characteristicUUID: BleForgeUUIDs.armTX, data: Data(moveCmd.bytes), mode: .withoutResponse)

        wait(for: [jointMovedExp], timeout: 3.0)
        transport.disconnect()
    }
}
