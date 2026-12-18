#if os(macOS)
import AppKit
import DictationCore
import Foundation

/// Where the app's source and backups live.
enum AppPaths {
    static let appName = "Dictation"   // working name; the final name is still open

    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(appName, isDirectory: true)
    }
    static var modelsDirectory: URL { supportDirectory.appendingPathComponent("Models", isDirectory: true) }
    static var sourceDirectory: URL { supportDirectory.appendingPathComponent("Source", isDirectory: true) }
    // .noindex keeps Spotlight from offering the backup copy as a second "Dictation".
    static var backupDirectory: URL { supportDirectory.appendingPathComponent("Backup.noindex", isDirectory: true) }
    static var settingsFile: URL { supportDirectory.appendingPathComponent("settings.json") }
}

/// Newest tag whose GitHub Actions tests (the `linux` job) passed. The `macos`
/// compile job is not required: its runners are often cancelled for lack of
/// capacity, and a failed local build keeps the old app running anyway.
struct GitHubUpdateSource: UpdateSource {
    var owner = "vidneu"
    var repo = "dictation"
    var requiredCheck = "linux"

    private struct Tag: Decodable { let name: String; let commit: Commit
        struct Commit: Decodable { let sha: String } }
    private struct CheckRuns: Decodable { let check_runs: [Run]
        struct Run: Decodable { let name: String; let conclusion: String? } }

    private func get<T: Decodable>(_ path: String, as type: T.Type) async throws -> T {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(owner)/\(repo)/\(path)")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func latestPassingTag() async throws -> String? {
        let tags = try await get("tags?per_page=20", as: [Tag].self)
        let versioned = tags.compactMap { tag in AppVersion(tag.name).map { (tag, $0) } }
            .sorted { $0.1 > $1.1 }
        for (tag, _) in versioned {
            let runs = try await get("commits/\(tag.commit.sha)/check-runs", as: CheckRuns.self)
            if runs.check_runs.contains(where: { $0.name == requiredCheck && $0.conclusion == "success" }) {
                return tag.name
            }
        }
        return nil
    }
}

/// Runs `scripts/update.sh <tag>` in the local source checkout at background
/// priority. Contract with the script: all output (compiler log) goes to
/// stdout/stderr; on success the last line is `APP_PATH=<path to the signed .app>`.
struct ScriptAppBuilder: AppBuilder {
    func build(tag: String, progress: @escaping @Sendable (UpdateProgress) -> Void) async -> BuildResult {
        let script = AppPaths.sourceDirectory.appendingPathComponent("scripts/update.sh").path
        guard FileManager.default.fileExists(atPath: script) else {
            return .failure(log: "Build script not found: \(script)")
        }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .background).async {
                let process = Process()
                // taskpolicy lives in /usr/sbin on macOS. Without it, the build still runs
                // on this background-QoS queue, just without the extra throttling.
                let fm = FileManager.default
                if let policy = ["/usr/sbin/taskpolicy", "/usr/bin/taskpolicy"].first(where: fm.isExecutableFile(atPath:)) {
                    process.executableURL = URL(fileURLWithPath: policy)
                    process.arguments = ["-b", "/bin/bash", script, tag]
                } else {
                    process.executableURL = URL(fileURLWithPath: "/bin/bash")
                    process.arguments = [script, tag]
                    process.qualityOfService = .background
                }
                process.currentDirectoryURL = AppPaths.sourceDirectory
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/Library/Developer/CommandLineTools/usr/bin"
                process.environment = env
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: .failure(log: "Could not start the build: \(error)"))
                    return
                }
                // Read the output as it comes, so the progress can follow the build.
                let handle = pipe.fileHandleForReading
                var data = Data()
                var pending = Data()
                var parser = UpdateProgressParser()
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }   // end of output: the script has finished
                    data.append(chunk)
                    pending.append(chunk)
                    // SwiftPM may end status lines with \r instead of \n.
                    while let end = pending.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                        let line = String(decoding: pending[pending.startIndex..<end], as: UTF8.self)
                        pending.removeSubrange(pending.startIndex...end)
                        if let update = parser.consume(Substring(line)) { progress(update) }
                    }
                }
                process.waitUntilExit()
                let log = String(decoding: data, as: UTF8.self)
                if process.terminationStatus == 0,
                   let line = log.split(separator: "\n").last(where: { $0.hasPrefix("APP_PATH=") }) {
                    let path = String(line.dropFirst("APP_PATH=".count))
                    continuation.resume(returning: .success(appURL: URL(fileURLWithPath: path)))
                } else {
                    continuation.resume(returning: .failure(log: log))
                }
            }
        }
    }
}

enum InstallError: Error, CustomStringConvertible {
    case noBackup
    var description: String { "Keine vorherige Version vorhanden." }
}

/// Swaps the running app for the staged one and keeps the previous version as backup.
/// The swap is done so that a failure leaves the current app in place.
struct ApplicationsInstaller: AppInstaller {
    var destination: URL = {
        let current = Bundle.main.bundleURL
        return current.pathExtension == "app"
            ? current
            : URL(fileURLWithPath: "/Applications/\(AppPaths.appName).app")
    }()

    private var backup: URL {
        AppPaths.backupDirectory.appendingPathComponent(destination.lastPathComponent)
    }

    func install(_ app: URL) throws {
        let fm = FileManager.default
        let incoming = destination.deletingLastPathComponent()
            .appendingPathComponent(destination.lastPathComponent + ".incoming")
        try? fm.removeItem(at: incoming)
        try fm.copyItem(at: app, to: incoming)                       // nothing changed yet if this fails

        try fm.createDirectory(at: AppPaths.backupDirectory, withIntermediateDirectories: true)
        try? fm.removeItem(at: backup)
        do {
            try fm.moveItem(at: destination, to: backup)             // old app becomes the backup
        } catch {
            try? fm.removeItem(at: incoming)
            throw error
        }
        do {
            try fm.moveItem(at: incoming, to: destination)
        } catch {
            try? fm.moveItem(at: backup, to: destination)            // put the old app back
            try? fm.removeItem(at: incoming)
            throw error
        }
    }

    func rollback() throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: backup.path) else { throw InstallError.noBackup }
        let parking = destination.deletingLastPathComponent()
            .appendingPathComponent(destination.lastPathComponent + ".replaced")
        try? fm.removeItem(at: parking)
        try fm.moveItem(at: destination, to: parking)
        do {
            try fm.moveItem(at: backup, to: destination)
        } catch {
            try? fm.moveItem(at: parking, to: destination)
            throw error
        }
        try? fm.moveItem(at: parking, to: backup)                    // the replaced version becomes the backup
    }
}
#endif
