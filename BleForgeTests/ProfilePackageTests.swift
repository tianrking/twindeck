import XCTest
@testable import BleForge

final class ProfilePackageTests: XCTestCase {
    private func makeSamplePackage(runtime: ScriptRuntimeKind = .lua) -> ProfilePackage {
        let manifest = ProfileManifest(
            id: "eu.w0x7ce.test.robot",
            name: "测试机器人",
            version: "1.2.0",
            description: "单元测试配置包",
            runtime: runtime,
            deviceFilter: DeviceFilter(namePrefixes: ["BF-Robot"], serviceUUIDs: ["BF000100-7CE0-4B1E-8F00-000000000001"]),
            gatt: [
                "tx": GATTEndpoint(service: "BF000100-7CE0-4B1E-8F00-000000000001", characteristic: "BF000101-7CE0-4B1E-8F00-000000000001", writeType: .withoutResponse),
                "rx": GATTEndpoint(service: "BF000100-7CE0-4B1E-8F00-000000000001", characteristic: "BF000102-7CE0-4B1E-8F00-000000000001", notify: true)
            ],
            pages: [
                DashboardPage(id: "main", title: "主面板", widgets: [
                    WidgetSpec(id: "btn_start", type: .button, title: "启动", action: "start", target: "tx"),
                    WidgetSpec(id: "sld_speed", type: .slider, title: "速度", action: "set_speed", target: "tx", min: 0, max: 100, step: 5),
                    WidgetSpec(id: "cht_imu", type: .chart, title: "IMU", channels: [
                        ChartChannel(key: "pitch", label: "Pitch", color: "#38BDF8")
                    ])
                ])
            ]
        )
        return ProfilePackage(
            manifest: manifest,
            script: "function encode(a,v) return {0xAA, 0x01} end",
            revision: "rev-001",
            source: .lan
        )
    }

    func testGzipRoundTripAndPlainAutoDetect() throws {
        let pkg = makeSamplePackage()
        let compressed = try pkg.encodeBinary(compressed: true)
        XCTAssertTrue(GzipCodec.isGzipped(compressed))

        let decodedCompressed = try ProfilePackage.decodeBinary(compressed)
        XCTAssertEqual(decodedCompressed.manifest, pkg.manifest)
        XCTAssertEqual(decodedCompressed.script, pkg.script)
        XCTAssertEqual(decodedCompressed.revision, pkg.revision)

        let plain = try pkg.encodeBinary(compressed: false)
        XCTAssertFalse(GzipCodec.isGzipped(plain))

        let decodedPlain = try ProfilePackage.decodeBinary(plain, overrideSource: .mqtt)
        XCTAssertEqual(decodedPlain.source, .mqtt)
        XCTAssertEqual(decodedPlain.manifest.id, pkg.manifest.id)
    }

    func testManifestValidatorRejectsInvalidConfigs() {
        var pkg = makeSamplePackage()
        XCTAssertNoThrow(try ManifestValidator.validate(pkg.manifest))

        pkg.manifest.pages[0].widgets[1].min = 100
        pkg.manifest.pages[0].widgets[1].max = 50
        XCTAssertThrowsError(try ManifestValidator.validate(pkg.manifest))

        var pkg2 = makeSamplePackage()
        pkg2.manifest.pages[0].widgets[0].target = "non_existent"
        XCTAssertThrowsError(try ManifestValidator.validate(pkg2.manifest))
    }
}
