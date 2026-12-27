import Foundation

/// Atomic hot-swap container that keeps the previous working profile & script engine alive
/// whenever an incoming hot-reload package fails validation or compilation.
public final class RuntimeContainer {
    private let lock = NSLock()
    private var _activePackage: ProfilePackage?
    private var _activeEngine: ScriptEngine?

    public init() {}

    public var activePackage: ProfilePackage? {
        lock.lock()
        defer { lock.unlock() }
        return _activePackage
    }

    public func hotSwap(package: ProfilePackage) -> Result<HotReloadEvent, Error> {
        do {
            try ManifestValidator.validate(package.manifest)
            try package.validateRig()

            let candidateEngine: ScriptEngine?
            switch package.manifest.runtime {
            case .lua:
                let engine = LuaScriptEngine()
                try engine.validateSyntax(package.script)
                try engine.load(script: package.script)
                candidateEngine = engine
            case .js:
                let engine = JSScriptEngine()
                try engine.validateSyntax(package.script)
                try engine.load(script: package.script)
                candidateEngine = engine
            case .none:
                candidateEngine = nil
            }

            // Atomic commit: replace active state only after full validation & compilation succeeded.
            lock.lock()
            _activePackage = package
            _activeEngine = candidateEngine
            lock.unlock()

            let event = HotReloadEvent(
                source: package.source,
                profileID: package.manifest.id,
                revision: package.revision,
                succeeded: true
            )
            return .success(event)
        } catch {
            // Keep existing _activePackage and _activeEngine untouched.
            return .failure(error)
        }
    }

    public func encode(action: String, value: AnyValue, state: [String: AnyValue]) throws -> ScriptEncodeResult? {
        lock.lock()
        let engine = _activeEngine
        lock.unlock()
        guard let engine else { return nil }
        return try engine.encode(action: action, value: value, state: state)
    }

    public func decode(alias: String, bytes: [UInt8], state: [String: AnyValue]) throws -> ScriptDecodeResult {
        lock.lock()
        let engine = _activeEngine
        lock.unlock()
        guard let engine else { return ScriptDecodeResult(values: [:], logs: []) }
        return try engine.decode(alias: alias, bytes: bytes, state: state)
    }
}
