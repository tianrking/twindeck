import Foundation
import JavaScriptCore

public final class JSScriptEngine: ScriptEngine {
    public let kind: ScriptRuntimeKind = .js

    private let lock = NSLock()
    private var context: JSContext?
    private var logs: [String] = []

    public init() {}

    public func validateSyntax(_ script: String) throws {
        guard !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard let ctx = JSContext() else {
            throw ScriptEngineError.runtimeError("无法初始化 JavaScriptCore 上下文")
        }
        var syntaxErr: String?
        ctx.exceptionHandler = { _, exc in
            syntaxErr = exc?.toString()
        }
        ctx.setObject(script, forKeyedSubscript: "__bf_check_src" as NSString)
        ctx.evaluateScript("new Function(__bf_check_src);")
        if let syntaxErr {
            throw ScriptEngineError.syntaxError(syntaxErr)
        }
    }

    public func load(script: String) throws {
        lock.lock()
        defer { lock.unlock() }

        guard let ctx = JSContext() else {
            throw ScriptEngineError.runtimeError("无法初始化 JavaScriptCore 上下文")
        }
        var capturedError: String?
        ctx.exceptionHandler = { _, exception in
            capturedError = exception?.toString() ?? "Unknown JS error"
        }

        registerHostAPI(in: ctx)

        if !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ctx.evaluateScript(script, withSourceURL: URL(string: "bleforge://protocol.js"))
            if let capturedError {
                throw ScriptEngineError.syntaxError(capturedError)
            }
        }
        self.context = ctx
    }

    public func encode(action: String, value: AnyValue, state: [String: AnyValue]) throws -> ScriptEncodeResult? {
        lock.lock()
        defer { lock.unlock() }

        guard let ctx = context else { throw ScriptEngineError.notLoaded }
        logs.removeAll(keepingCapacity: true)

        var runtimeError: String?
        ctx.exceptionHandler = { _, exc in
            runtimeError = exc?.toString()
        }

        guard let fn = ctx.objectForKeyedSubscript("encode"), !fn.isUndefined, !fn.isNull else {
            return nil
        }

        let jsValue = toJSObject(value)
        let jsState = toJSDict(state)
        let ret = fn.call(withArguments: [action, jsValue, jsState])

        if let runtimeError {
            throw ScriptEngineError.runtimeError(runtimeError)
        }
        guard let ret, !ret.isUndefined, !ret.isNull else {
            return nil
        }

        if ret.isArray, let rawArr = ret.toArray() {
            let bytes = rawArr.compactMap { ($0 as? NSNumber).map { UInt8(truncatingIfNeeded: $0.intValue) } }
            return ScriptEncodeResult(target: nil, bytes: bytes, logs: logs)
        }
        if ret.isObject, let dict = ret.toDictionary() {
            let target = dict["target"] as? String
            if let extraLog = dict["log"] as? String {
                logs.append(extraLog)
            }
            if let rawArr = dict["bytes"] as? [Any] {
                let bytes = rawArr.compactMap { ($0 as? NSNumber).map { UInt8(truncatingIfNeeded: $0.intValue) } }
                return ScriptEncodeResult(target: target, bytes: bytes, logs: logs)
            }
        }
        throw ScriptEngineError.invalidReturnType("encode() 必须返回字节数组或 { target, bytes }")
    }

    public func decode(alias: String, bytes: [UInt8], state: [String: AnyValue]) throws -> ScriptDecodeResult {
        lock.lock()
        defer { lock.unlock() }

        guard let ctx = context else { throw ScriptEngineError.notLoaded }
        logs.removeAll(keepingCapacity: true)

        var runtimeError: String?
        ctx.exceptionHandler = { _, exc in
            runtimeError = exc?.toString()
        }

        guard let fn = ctx.objectForKeyedSubscript("decode"), !fn.isUndefined, !fn.isNull else {
            return ScriptDecodeResult(values: [:], logs: logs)
        }

        let jsBytes = bytes.map { NSNumber(value: $0) }
        let jsState = toJSDict(state)
        let ret = fn.call(withArguments: [alias, jsBytes, jsState])

        if let runtimeError {
            throw ScriptEngineError.runtimeError(runtimeError)
        }
        guard let ret, !ret.isUndefined, !ret.isNull else {
            return ScriptDecodeResult(values: [:], logs: logs)
        }
        guard ret.isObject, let dict = ret.toDictionary() else {
            throw ScriptEngineError.invalidReturnType("decode() 必须返回键值对象或 null")
        }

        var mapped: [String: AnyValue] = [:]
        for (k, v) in dict {
            if let key = k as? String {
                mapped[key] = fromJSObject(v)
            }
        }
        return ScriptDecodeResult(values: mapped, logs: logs)
    }

    private func registerHostAPI(in ctx: JSContext) {
        let crc16: @convention(block) ([NSNumber]) -> NSNumber = { arr in
            let bytes = arr.map { UInt8(truncatingIfNeeded: $0.intValue) }
            return NSNumber(value: ProtocolCryptoHelper.crc16Modbus(bytes))
        }
        let crc16Mavlink: @convention(block) ([NSNumber], NSNumber?) -> NSNumber = { arr, extra in
            let bytes = arr.map { UInt8(truncatingIfNeeded: $0.intValue) }
            let extraByte = extra.map { UInt8(truncatingIfNeeded: $0.intValue) }
            return NSNumber(value: ProtocolCryptoHelper.crc16Mavlink(bytes, crcExtra: extraByte))
        }
        let crc8: @convention(block) ([NSNumber]) -> NSNumber = { arr in
            let bytes = arr.map { UInt8(truncatingIfNeeded: $0.intValue) }
            return NSNumber(value: ProtocolCryptoHelper.crc8Maxim(bytes))
        }
        let toHex: @convention(block) ([NSNumber]) -> String = { arr in
            let bytes = arr.map { UInt8(truncatingIfNeeded: $0.intValue) }
            return ProtocolCryptoHelper.toHex(bytes)
        }
        let fromHex: @convention(block) (String) -> [NSNumber] = { str in
            ProtocolCryptoHelper.fromHex(str).map { NSNumber(value: $0) }
        }
        let logFn: @convention(block) (String) -> Void = { [weak self] msg in
            self?.logs.append(msg)
        }

        let hostObj: [String: Any] = [
            "crc16": unsafeBitCast(crc16, to: AnyObject.self),
            "crc16Mavlink": unsafeBitCast(crc16Mavlink, to: AnyObject.self),
            "crc8": unsafeBitCast(crc8, to: AnyObject.self),
            "toHex": unsafeBitCast(toHex, to: AnyObject.self),
            "fromHex": unsafeBitCast(fromHex, to: AnyObject.self),
            "log": unsafeBitCast(logFn, to: AnyObject.self)
        ]
        ctx.setObject(hostObj, forKeyedSubscript: "bleforge" as NSString)
        ctx.setObject(["log": unsafeBitCast(logFn, to: AnyObject.self)], forKeyedSubscript: "console" as NSString)
    }

    private func toJSObject(_ value: AnyValue) -> Any {
        switch value {
        case .null: return NSNull()
        case .bool(let b): return NSNumber(value: b)
        case .int(let i): return NSNumber(value: i)
        case .double(let d): return NSNumber(value: d)
        case .string(let s): return s
        case .bytes(let arr): return arr.map { NSNumber(value: $0) }
        case .object(let dict): return toJSDict(dict)
        }
    }

    private func toJSDict(_ dict: [String: AnyValue]) -> [String: Any] {
        dict.mapValues { toJSObject($0) }
    }

    private func fromJSObject(_ obj: Any) -> AnyValue {
        if obj is NSNull {
            return .null
        }
        if let num = obj as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return .bool(num.boolValue)
            }
            let d = num.doubleValue
            if d.rounded() == d && abs(d) < Double(Int64.max / 2) {
                return .int(num.int64Value)
            }
            return .double(d)
        }
        if let str = obj as? String {
            return .string(str)
        }
        if let arr = obj as? [NSNumber] {
            return .bytes(arr.map { UInt8(truncatingIfNeeded: $0.intValue) })
        }
        return .string(String(describing: obj))
    }
}
