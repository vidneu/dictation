#if os(macOS)
import CoreML
import DictationCore
import FluidAudio
import Foundation

enum ModelStoreError: Error {
    case notSelectable
}

/// Parakeet files on disk (outside the app bundle) and their download.
/// FluidAudio knows which files each version needs, so readiness and download
/// come from its own helpers; DictationCore's catalog supplies names and sizes.
struct ModelStore {
    let catalog: ModelCatalog

    func version(for id: ModelID) -> AsrModelVersion? {
        switch id {
        case .parakeetV3: return .v3
        case .parakeetUltra: return .ultra
        }
    }

    /// `<base>/<FluidAudio's repo folder name>`; FluidAudio resolves its files from there.
    func directory(for id: ModelID) -> URL? {
        guard let version = version(for: id) else { return nil }
        let folder = AsrModels.defaultCacheDirectory(for: version).lastPathComponent
        return catalog.baseDirectory.appendingPathComponent(folder, isDirectory: true)
    }

    func isReady(_ id: ModelID) -> Bool {
        guard let version = version(for: id), let dir = directory(for: id) else { return false }
        return AsrModels.modelsExist(at: dir, version: version)
    }

    func download(_ id: ModelID, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let version = version(for: id), let dir = directory(for: id) else { throw ModelStoreError.notSelectable }
        try FileManager.default.createDirectory(at: catalog.baseDirectory, withIntermediateDirectories: true)
        _ = try await AsrModels.download(to: dir, version: version) { p in
            progress(p.fractionCompleted)
        }
    }

    /// Size on disk in bytes, 0 if the model is not there.
    func bytesOnDisk(_ id: ModelID) -> Int64 {
        guard let dir = directory(for: id),
              let walker = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in walker {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return total
    }

    /// "Modell löschen".
    func delete(_ id: ModelID) throws {
        guard let dir = directory(for: id), FileManager.default.fileExists(atPath: dir.path) else { return }
        try FileManager.default.removeItem(at: dir)
    }
}
#endif
