import Foundation

private final class LuaHostContext {
    var logs: [String] = []
}

public final class LuaScriptEngine: ScriptEngine {
    public let kind: ScriptRuntimeKind = .lua

    private let lock = NSLock()
    private var state: OpaquePointer?
    private let hostContext = LuaHostContext()
    private var contextPointer: UnsafeMutableRawPointer?
    private let instructionLimit: Int32

    public init(instructionLimit: Int32 = 250_000) {
        self.instructionLimit = instructionLimit
    }

    deinit {
        lock.lock()
        defer { lock.unlock() }
        teardownLocked()
    }

    private func teardownLocked() {
        if let L = state {
            lua_close(L)
            state = nil
        }
        if let ptr = contextPointer {
            Unmanaged<LuaHostContext>.fromOpaque(ptr).release()
            contextPointer = nil
        }
    }

    public func validateSyntax(_ script: String) throws {
        guard !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        var errBuf = [CChar](repeating: 0, count: 512)
        let status = script.withCString { cStr in
            bf_lua_syntax_check(cStr, strlen(cStr), "protocol.lua", &errBuf, errBuf.count)
        }
        if status != 0 {
            throw ScriptEngineError.syntaxError(String(cString: errBuf))
        }
    }

    public func load(script: String) throws {
        lock.lock()
        defer { lock.unlock() }

        teardownLocked()

        guard let L = bf_lua_new_sandbox() else {
            throw ScriptEngineError.runtimeError("无法初始化 Lua 5.4 沙盒状态机")
        }
        self.state = L

        let retained = Unmanaged.passRetained(hostContext).toOpaque()
        self.contextPointer = retained
        bf_lua_set_host_ctx(L, retained)

        registerHostAPI(L)

        guard !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }

        var errBuf = [CChar](repeating: 0, count: 512)
        let status = script.withCString { cStr in
            bf_lua_load_and_run(L, cStr, strlen(cStr), "protocol.lua", &errBuf, errBuf.count)
        }
        if status != 0 {
            teardownLocked()
            throw ScriptEngineError.syntaxError(String(cString: errBuf))
        }
    }

    public func encode(action: String, value: AnyValue, state appState: [String: AnyValue]) throws -> ScriptEncodeResult? {
        lock.lock()
        defer { lock.unlock() }

        guard let L = state else { throw ScriptEngineError.notLoaded }
        hostContext.logs.removeAll(keepingCapacity: true)

        lua_getglobal(L, "encode")
        if lua_type(L, -1) != LUA_TFUNCTION {
            bf_lua_pop(L, 1)
            return nil
        }

        lua_pushstring(L, action)
        pushAnyValue(L, value)
        pushDictionary(L, appState)

        bf_lua_set_instruction_limit(L, instructionLimit)
        let status = bf_lua_pcall(L, 3, 1)
        bf_lua_clear_instruction_limit(L)

        if status != 0 {
            let msg = readLuaString(L, index: -1) ?? "Lua encode 运行失败"
            bf_lua_pop(L, 1)
            throw ScriptEngineError.runtimeError(msg)
        }

        defer { bf_lua_pop(L, 1) }

        let retType = lua_type(L, -1)
        if retType == LUA_TNIL {
            return nil
        }
        if retType == LUA_TSTRING {
            var len: Int = 0
            if let ptr = bf_lua_tostring(L, -1, &len) {
                let bytes = Array(UnsafeBufferPointer(start: UnsafeRawPointer(ptr).assumingMemoryBound(to: UInt8.self), count: len))
                return ScriptEncodeResult(target: nil, bytes: bytes, logs: hostContext.logs)
            }
            return nil
        }
        guard retType == LUA_TTABLE else {
            throw ScriptEngineError.invalidReturnType("encode() 必须返回字节数组表、字节串或 { target, bytes } 表")
        }

        // Check if table has explicit "bytes" field
        lua_getfield(L, -1, "bytes")
        let hasBytesField = lua_type(L, -1) != LUA_TNIL
        if hasBytesField {
            let bytes = extractByteArray(L, index: -1)
            bf_lua_pop(L, 1)

            lua_getfield(L, -1, "target")
            let target = readLuaString(L, index: -1)
            bf_lua_pop(L, 1)

            lua_getfield(L, -1, "log")
            if let extraLog = readLuaString(L, index: -1) {
                hostContext.logs.append(extraLog)
            }
            bf_lua_pop(L, 1)

            return ScriptEncodeResult(target: target, bytes: bytes, logs: hostContext.logs)
        } else {
            bf_lua_pop(L, 1)
            let bytes = extractByteArray(L, index: -1)
            return ScriptEncodeResult(target: nil, bytes: bytes, logs: hostContext.logs)
        }
    }

    public func decode(alias: String, bytes: [UInt8], state appState: [String: AnyValue]) throws -> ScriptDecodeResult {
        lock.lock()
        defer { lock.unlock() }

        guard let L = state else { throw ScriptEngineError.notLoaded }
        hostContext.logs.removeAll(keepingCapacity: true)

        lua_getglobal(L, "decode")
        if lua_type(L, -1) != LUA_TFUNCTION {
            bf_lua_pop(L, 1)
            return ScriptDecodeResult(values: [:], logs: hostContext.logs)
        }

        lua_pushstring(L, alias)
        pushByteArray(L, bytes)
        pushDictionary(L, appState)

        bf_lua_set_instruction_limit(L, instructionLimit)
        let status = bf_lua_pcall(L, 3, 1)
        bf_lua_clear_instruction_limit(L)

        if status != 0 {
            let msg = readLuaString(L, index: -1) ?? "Lua decode 运行失败"
            bf_lua_pop(L, 1)
            throw ScriptEngineError.runtimeError(msg)
        }

        defer { bf_lua_pop(L, 1) }

        if lua_type(L, -1) == LUA_TNIL {
            return ScriptDecodeResult(values: [:], logs: hostContext.logs)
        }
        guard lua_type(L, -1) == LUA_TTABLE else {
            throw ScriptEngineError.invalidReturnType("decode() 必须返回键值对 table 或 nil")
        }

        let values = extractDictionary(L, index: -1)
        return ScriptDecodeResult(values: values, logs: hostContext.logs)
    }

    // MARK: - Host API Registration

    private func registerHostAPI(_ L: OpaquePointer) {
        lua_createtable(L, 0, 6)

        lua_pushcclosure(L, bfLuaCRC16, 0)
        lua_setfield(L, -2, "crc16")

        lua_pushcclosure(L, bfLuaCRC16Mavlink, 0)
        lua_setfield(L, -2, "crc16Mavlink")

        lua_pushcclosure(L, bfLuaCRC8, 0)
        lua_setfield(L, -2, "crc8")

        lua_pushcclosure(L, bfLuaToHex, 0)
        lua_setfield(L, -2, "toHex")

        lua_pushcclosure(L, bfLuaFromHex, 0)
        lua_setfield(L, -2, "fromHex")

        lua_pushcclosure(L, bfLuaLog, 0)
        lua_setfield(L, -2, "log")

        lua_setglobal(L, "bleforge")

        // Redirect print() into BleForge console logs
        lua_pushcclosure(L, bfLuaLog, 0)
        lua_setglobal(L, "print")
    }

    // MARK: - Lua Stack Marshalling

    private func pushAnyValue(_ L: OpaquePointer, _ value: AnyValue) {
        switch value {
        case .null:
            lua_pushnil(L)
        case .bool(let b):
            lua_pushboolean(L, b ? 1 : 0)
        case .int(let i):
            lua_pushinteger(L, lua_Integer(i))
        case .double(let d):
            lua_pushnumber(L, d)
        case .string(let s):
            lua_pushstring(L, s)
        case .bytes(let arr):
            pushByteArray(L, arr)
        case .object(let dict):
            pushDictionary(L, dict)
        }
    }

    private func pushByteArray(_ L: OpaquePointer, _ bytes: [UInt8]) {
        lua_createtable(L, Int32(bytes.count), 0)
        for (i, b) in bytes.enumerated() {
            lua_pushinteger(L, lua_Integer(b))
            lua_rawseti(L, -2, lua_Integer(i + 1))
        }
    }

    private func pushDictionary(_ L: OpaquePointer, _ dict: [String: AnyValue]) {
        lua_createtable(L, 0, Int32(dict.count))
        for (k, v) in dict {
            pushAnyValue(L, v)
            lua_setfield(L, -2, k)
        }
    }

    private func readLuaString(_ L: OpaquePointer, index: Int32) -> String? {
        guard lua_type(L, index) == LUA_TSTRING else { return nil }
        var len: Int = 0
        guard let ptr = bf_lua_tostring(L, index, &len) else { return nil }
        let data = Data(bytes: ptr, count: len)
        return String(data: data, encoding: .utf8)
    }

    private func extractByteArray(_ L: OpaquePointer, index: Int32) -> [UInt8] {
        let absIndex = lua_absindex(L, index)
        if lua_type(L, absIndex) == LUA_TSTRING {
            var len: Int = 0
            if let ptr = bf_lua_tostring(L, absIndex, &len) {
                return Array(UnsafeBufferPointer(start: UnsafeRawPointer(ptr).assumingMemoryBound(to: UInt8.self), count: len))
            }
            return []
        }
        guard lua_type(L, absIndex) == LUA_TTABLE else { return [] }
        let count = Int(bf_lua_rawlen(L, absIndex))
        var bytes: [UInt8] = []
        bytes.reserveCapacity(count)
        for i in 1...max(1, count) where count > 0 {
            lua_rawgeti(L, absIndex, lua_Integer(i))
            let v = lua_tointegerx(L, -1, nil)
            bytes.append(UInt8(truncatingIfNeeded: v))
            bf_lua_pop(L, 1)
        }
        return bytes
    }

    private func extractDictionary(_ L: OpaquePointer, index: Int32) -> [String: AnyValue] {
        let absIndex = lua_absindex(L, index)
        var result: [String: AnyValue] = [:]
        lua_pushnil(L)
        while lua_next(L, absIndex) != 0 {
            if lua_type(L, -2) == LUA_TSTRING, let key = readLuaString(L, index: -2) {
                result[key] = extractAnyValue(L, index: -1)
            }
            bf_lua_pop(L, 1)
        }
        return result
    }

    private func extractAnyValue(_ L: OpaquePointer, index: Int32) -> AnyValue {
        let t = lua_type(L, index)
        switch t {
        case LUA_TBOOLEAN:
            return .bool(lua_toboolean(L, index) != 0)
        case LUA_TNUMBER:
            if bf_lua_isinteger(L, index) != 0 {
                return .int(Int64(lua_tointegerx(L, index, nil)))
            }
            return .double(lua_tonumberx(L, index, nil))
        case LUA_TSTRING:
            return .string(readLuaString(L, index: index) ?? "")
        case LUA_TTABLE:
            return .bytes(extractByteArray(L, index: index))
        default:
            return .null
        }
    }
}

// MARK: - C Callbacks for Lua Host API

private func readBytesArg(_ L: OpaquePointer?, argIndex: Int32) -> [UInt8] {
    guard let L else { return [] }
    let t = lua_type(L, argIndex)
    if t == LUA_TSTRING {
        var len: Int = 0
        if let ptr = bf_lua_tostring(L, argIndex, &len) {
            return Array(UnsafeBufferPointer(start: UnsafeRawPointer(ptr).assumingMemoryBound(to: UInt8.self), count: len))
        }
        return []
    }
    if t == LUA_TTABLE {
        let count = Int(bf_lua_rawlen(L, argIndex))
        var bytes: [UInt8] = []
        bytes.reserveCapacity(count)
        if count > 0 {
            for i in 1...count {
                lua_rawgeti(L, argIndex, lua_Integer(i))
                let v = lua_tointegerx(L, -1, nil)
                bytes.append(UInt8(truncatingIfNeeded: v))
                bf_lua_pop(L, 1)
            }
        }
        return bytes
    }
    return []
}

private func bfLuaCRC16(_ L: OpaquePointer?) -> Int32 {
    guard let L else { return 0 }
    let bytes = readBytesArg(L, argIndex: 1)
    let crc = ProtocolCryptoHelper.crc16Modbus(bytes)
    lua_pushinteger(L, lua_Integer(crc))
    return 1
}

private func bfLuaCRC16Mavlink(_ L: OpaquePointer?) -> Int32 {
    guard let L else { return 0 }
    let bytes = readBytesArg(L, argIndex: 1)
    var extra: UInt8?
    if lua_gettop(L) >= 2 && lua_type(L, 2) == LUA_TNUMBER {
        extra = UInt8(truncatingIfNeeded: lua_tointegerx(L, 2, nil))
    }
    let crc = ProtocolCryptoHelper.crc16Mavlink(bytes, crcExtra: extra)
    lua_pushinteger(L, lua_Integer(crc))
    return 1
}

private func bfLuaCRC8(_ L: OpaquePointer?) -> Int32 {
    guard let L else { return 0 }
    let bytes = readBytesArg(L, argIndex: 1)
    let crc = ProtocolCryptoHelper.crc8Maxim(bytes)
    lua_pushinteger(L, lua_Integer(crc))
    return 1
}

private func bfLuaToHex(_ L: OpaquePointer?) -> Int32 {
    guard let L else { return 0 }
    let bytes = readBytesArg(L, argIndex: 1)
    let hex = ProtocolCryptoHelper.toHex(bytes)
    lua_pushstring(L, hex)
    return 1
}

private func bfLuaFromHex(_ L: OpaquePointer?) -> Int32 {
    guard let L else { return 0 }
    var len: Int = 0
    guard let ptr = bf_lua_tostring(L, 1, &len) else {
        lua_createtable(L, 0, 0)
        return 1
    }
    let str = String(data: Data(bytes: ptr, count: len), encoding: .utf8) ?? ""
    let bytes = ProtocolCryptoHelper.fromHex(str)
    lua_createtable(L, Int32(bytes.count), 0)
    for (i, b) in bytes.enumerated() {
        lua_pushinteger(L, lua_Integer(b))
        lua_rawseti(L, -2, lua_Integer(i + 1))
    }
    return 1
}

private func bfLuaLog(_ L: OpaquePointer?) -> Int32 {
    guard let L else { return 0 }
    let n = lua_gettop(L)
    var parts: [String] = []
    if n > 0 {
        for i in 1...n {
            var len: Int = 0
            if let ptr = luaL_tolstring(L, i, &len) {
                let s = String(data: Data(bytes: ptr, count: len), encoding: .utf8) ?? ""
                parts.append(s)
                bf_lua_pop(L, 1)
            }
        }
    }
    let message = parts.joined(separator: " ")
    if let ptr = bf_lua_get_host_ctx(L) {
        let ctx = Unmanaged<LuaHostContext>.fromOpaque(ptr).takeUnretainedValue()
        ctx.logs.append(message)
    }
    return 0
}
