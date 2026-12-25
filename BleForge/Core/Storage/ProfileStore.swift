import Foundation
import UniformTypeIdentifiers

public extension UTType {
    static let bleForgeProfile = UTType(exportedAs: "eu.w0x7ce.twindeck.profile", conformingTo: .data)
    static let twinDeckProfile = bleForgeProfile
}

public final class ProfileStore {
    public var onICloudPackageUpdated: ((ProfilePackage) -> Void)?
    public var onLog: ((LogDirection, String, String, String?) -> Void)?

    private let fm = FileManager.default
    private let localDirectory: URL
    private var iCloudDirectory: URL?
    private var metadataQuery: NSMetadataQuery?

    public private(set) var iCloudAvailable: Bool = false

    public init(baseDirectory: URL? = nil) {
        if let baseDirectory {
            self.localDirectory = baseDirectory
        } else {
            let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.localDirectory = docs.appendingPathComponent("Profiles", isDirectory: true)
        }
        try? fm.createDirectory(at: localDirectory, withIntermediateDirectories: true)
    }

    deinit {
        metadataQuery?.stop()
    }

    public func probeICloudAndStartMonitor() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            guard let container = self.fm.url(forUbiquityContainerIdentifier: nil) else {
                self.iCloudAvailable = false
                return
            }
            let cloudDir = container
                .appendingPathComponent("Documents", isDirectory: true)
                .appendingPathComponent("Profiles", isDirectory: true)
            try? self.fm.createDirectory(at: cloudDir, withIntermediateDirectories: true)
            self.iCloudDirectory = cloudDir
            self.iCloudAvailable = true
            self.emitLog(.system, "ICLOUD", "已检测到 iCloud Drive 容器，开启 .blepkg 自动同步监听")
            DispatchQueue.main.async {
                self.startMetadataQuery()
            }
        }
    }

    public func loadAll() -> [ProfilePackage] {
        var map: [String: ProfilePackage] = [:]

        for dir in [localDirectory, iCloudDirectory].compactMap({ $0 }) {
            let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            for url in files where ["blepkg", "tdpkg", "json"].contains(url.pathExtension.lowercased()) {
                if let data = try? Data(contentsOf: url),
                   let pkg = try? ProfilePackage.decodeBinary(data) {
                    if let existing = map[pkg.manifest.id] {
                        if pkg.updatedAt > existing.updatedAt {
                            map[pkg.manifest.id] = pkg
                        }
                    } else {
                        map[pkg.manifest.id] = pkg
                    }
                }
            }
        }

        return map.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func save(_ package: ProfilePackage, syncToICloud: Bool = true) throws {
        let filename = Self.safeFilename(for: package.manifest.id)
        let data = try package.encodeBinary(compressed: true)

        try fm.createDirectory(at: localDirectory, withIntermediateDirectories: true)
        let localURL = localDirectory.appendingPathComponent(filename)
        try data.write(to: localURL, options: .atomic)

        if syncToICloud, let cloudDir = iCloudDirectory {
            try? fm.createDirectory(at: cloudDir, withIntermediateDirectories: true)
            let cloudURL = cloudDir.appendingPathComponent(filename)
            try? data.write(to: cloudURL, options: .atomic)
        }
    }

    public func delete(profileID: String) {
        let filename = Self.safeFilename(for: profileID)
        try? fm.removeItem(at: localDirectory.appendingPathComponent(filename))
        if let cloudDir = iCloudDirectory {
            try? fm.removeItem(at: cloudDir.appendingPathComponent(filename))
        }
    }

    public func importFile(at url: URL) throws -> ProfilePackage {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        let data = try Data(contentsOf: url)
        let pkg = try ProfilePackage.decodeBinary(data, overrideSource: .file)
        try ManifestValidator.validate(pkg.manifest)
        try save(pkg)
        return pkg
    }

    public func exportToTemporaryFile(_ package: ProfilePackage) throws -> URL {
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("BleForgeExports", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let fileURL = tmpDir.appendingPathComponent(Self.safeFilename(for: package.manifest.id))
        let data = try package.encodeBinary(compressed: true)
        try data.write(to: fileURL, options: .atomic)
        return fileURL
    }

    public static func safeFilename(for profileID: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
        let cleaned = profileID.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let base = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return (base.isEmpty ? "profile" : base) + ".blepkg"
    }

    // MARK: - iCloud NSMetadataQuery

    private func startMetadataQuery() {
        metadataQuery?.stop()
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(format: "%K LIKE '*.tdpkg' OR %K LIKE '*.blepkg'", NSMetadataItemFSNameKey, NSMetadataItemFSNameKey)

        NotificationCenter.default.addObserver(
            forName: .NSMetadataQueryDidUpdate,
            object: query,
            queue: .main
        ) { [weak self] _ in
            self?.processMetadataResults(query)
        }
        query.start()
        self.metadataQuery = query
    }

    private func processMetadataResults(_ query: NSMetadataQuery) {
        query.disableUpdates()
        defer { query.enableUpdates() }

        for case let item as NSMetadataItem in query.results {
            guard let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL else { continue }
            if let data = try? Data(contentsOf: url),
               let pkg = try? ProfilePackage.decodeBinary(data, overrideSource: .icloud) {
                onICloudPackageUpdated?(pkg)
            }
        }
    }

    private func emitLog(_ dir: LogDirection, _ tag: String, _ msg: String) {
        DispatchQueue.main.async { [weak self] in
            self?.onLog?(dir, tag, msg, nil)
        }
    }
}
