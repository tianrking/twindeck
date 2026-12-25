import XCTest
@testable import BleForge

final class BootstrapTests: XCTestCase {
    func testLuaSandboxBoots() {
        let state = bf_lua_new_sandbox()
        XCTAssertNotNil(state)
        if let state {
            var errBuf = [CChar](repeating: 0, count: 256)
            let code = "local x = (0xAA << 8) | 0x55; assert(x == 0xAA55)"
            let status = bf_lua_load_and_run(state, code, code.utf8.count, "bootstrap.lua", &errBuf, errBuf.count)
            XCTAssertEqual(status, 0, String(cString: errBuf))
            lua_close(state)
        }
    }
}
