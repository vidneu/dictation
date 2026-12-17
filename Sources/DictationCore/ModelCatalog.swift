import Foundation

public enum ModelID: String, Codable, CaseIterable, Sendable {
    case parakeetV3 = "parakeet-v3"
    case parakeetUltra = "parakeet-ultra"

    /// The models the user can pick (F11).
    public static var selectable: [ModelID] { [.parakeetV3, .parakeetUltra] }
}

public struct ModelFile: Codable, Equatable, Sendable {
    public var path: String   // relative to the model's folder
    public var size: Int64    // expected size in bytes

    public init(path: String, size: Int64) {
        self.path = path
        self.size = size
    }
}

public struct ModelSpec: Codable, Equatable, Sendable {
    public var id: ModelID
    public var displayName: String
    public var repo: String?
    /// Every file a complete model needs. Empty until the real list is
    /// filled in (P6, once FluidAudio is pinned).
    public var files: [ModelFile]
    /// Download size shown in the picker before the model is on disk.
    public var approximateBytes: Int64?

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case repo
        case files
        case approximateBytes = "approximate_bytes"
    }

    public init(id: ModelID, displayName: String, repo: String?, files: [ModelFile], approximateBytes: Int64? = nil) {
        self.id = id
        self.displayName = displayName
        self.repo = repo
        self.files = files
        self.approximateBytes = approximateBytes
    }

    public var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }

    /// Exact size from the file list when there is one, else the approximate download size.
    public var displayBytes: Int64? { files.isEmpty ? approximateBytes : totalBytes }
}

/// What is on disk for one model.
public enum ModelDiskState: Equatable, Sendable {
    /// The model has no file list yet, so completeness can't be judged.
    case manifestMissing
    case notDownloaded
    case incomplete(bytesPresent: Int64, bytesTotal: Int64)
    case ready
}

/// What the model picker shows: disk state plus a running download, if any.
public enum ModelStatus: Equatable, Sendable {
    case manifestMissing
    case notDownloaded
    case downloading(fraction: Double)
    case incomplete(bytesPresent: Int64, bytesTotal: Int64)
    case ready
}

/// Model list, expected sizes and download state. Models live in a folder
/// outside the app bundle (Application Support), so app updates never delete them.
public struct ModelCatalog: Sendable {
    public let baseDirectory: URL
    public let models: [ModelSpec]

    private struct Manifest: Decodable { let models: [ModelSpec] }

    public init(baseDirectory: URL, models: [ModelSpec]) {
        self.baseDirectory = baseDirectory
        self.models = models
    }

    /// `~/Library/Application Support/<appName>/Models`.
    public static func defaultBaseDirectory(appName: String) throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
            .appendingPathComponent(appName, isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
    }

    /// The bundled model list.
    public static func loadDefault(baseDirectory: URL) throws -> ModelCatalog {
        guard let url = Bundle.module.url(forResource: "models", withExtension: "json") else {
            throw TextRules.LoadError.resourceMissing
        }
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: url))
        return ModelCatalog(baseDirectory: baseDirectory, models: manifest.models)
    }

    public func spec(for id: ModelID) -> ModelSpec? {
        models.first { $0.id == id }
    }

    public func directory(for id: ModelID) -> URL {
        baseDirectory.appendingPathComponent(id.rawValue, isDirectory: true)
    }

    /// Checks every expected file by existence and exact size.
    public func diskState(of id: ModelID) -> ModelDiskState {
        guard let spec = spec(for: id), !spec.files.isEmpty else { return .manifestMissing }
        let dir = directory(for: id)
        var present: Int64 = 0
        var complete = true
        for file in spec.files {
            let url = dir.appendingPathComponent(file.path)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map { Int64($0) }
            if let size, size == file.size {
                present += size
            } else {
                complete = false
                if let size { present += min(size, file.size) }
            }
        }
        if complete { return .ready }
        return present == 0 ? .notDownloaded : .incomplete(bytesPresent: present, bytesTotal: spec.totalBytes)
    }

    public func status(of id: ModelID, downloadFraction: Double? = nil) -> ModelStatus {
        if let fraction = downloadFraction { return .downloading(fraction: min(max(fraction, 0), 1)) }
        switch diskState(of: id) {
        case .manifestMissing: return .manifestMissing
        case .notDownloaded: return .notDownloaded
        case .incomplete(let present, let total): return .incomplete(bytesPresent: present, bytesTotal: total)
        case .ready: return .ready
        }
    }

    /// "Modell löschen": frees the disk space. Not an error if nothing is there.
    public func delete(_ id: ModelID) throws {
        let dir = directory(for: id)
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
    }
}
