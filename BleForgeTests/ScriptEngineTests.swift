import XCTest
@testable import BleForge

final class ScriptEngineTests: XCTestCase {
    func testLuaEncodeDecodeWithCRC16AndBitOps() throws {
        let script = """
        function encode(action, value, state)
            if action == "set_speed" then
                local spd = math.floor(value)
                local frame = { 0xAA, 0x10, (spd >> 8) & 0xFF, spd & 0xFF }
                local crc = bleforge.crc16(frame)
                table.insert(frame, crc & 0xFF)
                table.insert(frame, (crc >> 8) & 0xFF)
                bleforge.log("Encoded speed=" .. tostring(spd))
                return { target = "tx", bytes = frame }
            end
            return nil
        end

        function decode(alias, bytes, state)
            if #bytes >= 4 and bytes[1] == 0x55 then
                local rawVolt = (bytes[2] << 8) | bytes[3]
                return {
                    battery = rawVolt / 100.0,
                    armed = (bytes[4] == 1)
                }
            end
            return nil
        end
        """

        let engine = LuaScriptEngine()
        try engine.validateSyntax(script)
        try engine.load(script: script)

        let encoded = try engine.encode(action: "set_speed", value: .double(300), state: [:])
        XCTAssertNotNil(encoded)
        XCTAssertEqual(encoded?.target, "tx")
        XCTAssertEqual(encoded?.bytes.count, 6)
        let expectedCrc = ProtocolCryptoHelper.crc16Modbus([0xAA, 0x10, 0x01, 0x2C])
        XCTAssertEqual(encoded?.bytes[4], UInt8(expectedCrc & 0xFF))
        XCTAssertEqual(encoded?.bytes[5], UInt8((expectedCrc >> 8) & 0xFF))
        XCTAssertEqual(encoded?.logs.first, "Encoded speed=300")

        let decoded = try engine.decode(alias: "rx", bytes: [0x55, 0x04, 0xCE, 0x01], state: [:])
        XCTAssertEqual(decoded.values["battery"]?.doubleValue ?? 0, 12.30, accuracy: 0.001)
        XCTAssertEqual(decoded.values["armed"]?.boolValue, true)
    }

    func testLuaSandboxBlocksUnsafeGlobalsAndInfiniteLoops() throws {
        let sandboxCheck = """
        function decode(alias, bytes)
            return {
                os_blocked = (os == nil),
                io_blocked = (io == nil),
                dofile_blocked = (dofile == nil),
                loadfile_blocked = (loadfile == nil)
            }
        end
        """
        let engine = LuaScriptEngine()
        try engine.load(script: sandboxCheck)
        let res = try engine.decode(alias: "rx", bytes: [], state: [:])
        XCTAssertEqual(res.values["os_blocked"], .bool(true))
        XCTAssertEqual(res.values["io_blocked"], .bool(true))
        XCTAssertEqual(res.values["dofile_blocked"], .bool(true))
        XCTAssertEqual(res.values["loadfile_blocked"], .bool(true))

        let loopScript = """
        function encode(action, value)
            while true do end
        end
        """
        let guarded = LuaScriptEngine(instructionLimit: 10_000)
        try guarded.load(script: loopScript)
        XCTAssertThrowsError(try guarded.encode(action: "hang", value: .null, state: [:]))
    }

    func testJSEngineEncodeDecode() throws {
        let script = """
        function encode(action, value, state) {
            if (action === "ping") {
                const payload = [0xAA, 0x01, value & 0xFF];
                const crc = bleforge.crc8(payload);
                payload.push(crc);
                bleforge.log("JS ping sent");
                return { target: "tx", bytes: payload };
            }
            return null;
        }

        function decode(alias, bytes, state) {
            if (bytes.length >= 2 && bytes[0] === 0x55) {
                return { temp: bytes[1] * 0.5, ok: true };
            }
            return null;
        }
        """
        let engine = JSScriptEngine()
        try engine.validateSyntax(script)
        try engine.load(script: script)

        let encoded = try engine.encode(action: "ping", value: .int(42), state: [:])
        XCTAssertEqual(encoded?.target, "tx")
        XCTAssertEqual(encoded?.bytes.count, 4)
        XCTAssertEqual(encoded?.bytes[3], ProtocolCryptoHelper.crc8Maxim([0xAA, 0x01, 42]))
        XCTAssertEqual(encoded?.logs.first, "JS ping sent")

        let decoded = try engine.decode(alias: "rx", bytes: [0x55, 50], state: [:])
        XCTAssertEqual(decoded.values["temp"]?.doubleValue ?? 0, 25.0, accuracy: 0.001)
        XCTAssertEqual(decoded.values["ok"]?.boolValue, true)
    }

    func testRuntimeContainerAtomicHotSwapPreservesPreviousVersionOnError() throws {
        let container = RuntimeContainer()
        let baseManifest = ProfileManifest(
            id: "eu.w0x7ce.test.atomic",
            name: "Atomic Test",
            runtime: .lua,
            gatt: ["tx": GATTEndpoint(service: "FFF0", characteristic: "FFF1")],
            pages: [DashboardPage(id: "p1", title: "P1", widgets: [
                WidgetSpec(id: "b1", type: .button, title: "Go", action: "go", target: "tx")
            ])]
        )
        let goodPkg = ProfilePackage(
            manifest: baseManifest,
            script: "function encode(a,v) return {0x01, 0x02} end",
            revision: "v1"
        )
        let badPkg = ProfilePackage(
            manifest: baseManifest,
            script: "function encode(a,v) return {0x01, -- broken syntax",
            revision: "v2-broken"
        )

        if case .failure(let err) = container.hotSwap(package: goodPkg) {
            XCTFail("Expected v1 to succeed: \(err)")
        }
        XCTAssertEqual(container.activePackage?.revision, "v1")

        // Attempting hot-swap with broken syntax MUST fail and preserve v1 runtime intact
        if case .success = container.hotSwap(package: badPkg) {
            XCTFail("Expected broken package to fail hot-swap")
        }
        XCTAssertEqual(container.activePackage?.revision, "v1")
        let encoded = try container.encode(action: "go", value: .null, state: [:])
        XCTAssertEqual(encoded?.bytes, [0x01, 0x02])
    }
}
