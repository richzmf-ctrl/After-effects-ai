import SwiftUI
import UIKit
import ZMFCore

/// Keeps the screen on while at least one long task runs.
@MainActor enum KeepAwake {
    private static var count = 0
    static func begin() { count += 1; UIApplication.shared.isIdleTimerDisabled = true }
    static func end() { count = max(0, count - 1); if count == 0 { UIApplication.shared.isIdleTimerDisabled = false } }
}

@MainActor @Observable final class RenderQueue {
    @MainActor @Observable final class Job: Identifiable {
        /// `interrupted` keeps the finished pieces, so the export can continue.
        enum State: Equatable { case waiting, rendering, finished, cancelled, interrupted, failed(String) }
        let id: UUID
        let project: Project
        let package: URL
        let settings: ExportSettings
        let output: URL
        var state = State.waiting
        var progress = 0.0
        var started: Date?
        init(id: UUID = UUID(), project: Project, package: URL, settings: ExportSettings, output: URL) {
            self.id = id; self.project = project; self.package = package; self.settings = settings; self.output = output
        }
        var remaining: TimeInterval? {
            guard state == .rendering, let started, progress - before > 0.03 else { return nil }
            return -started.timeIntervalSinceNow / (progress - before) * (1 - progress)
        }
        /// Progress already made when this attempt started.
        var before = 0.0
        /// Finished pieces and what is needed to continue after the app was closed.
        var parts: URL { RenderQueue.workFolder.appendingPathComponent(id.uuidString, isDirectory: true) }
    }

    private(set) var jobs: [Job] = []
    private var running: Task<Void, Never>?
    private var runningID: UUID?
    /// The running export was stopped by iOS, not by a person.
    private var expired = false

    nonisolated static var folder: URL { URL.documentsDirectory.appendingPathComponent("Exports") }

    nonisolated static var workFolder: URL { URL.applicationSupportDirectory.appendingPathComponent("Unfinished exports", isDirectory: true) }

    private struct Saved: Codable { var id: UUID; var project: Project; var package: String; var settings: ExportSettings; var output: String; var progress: Double }

    private func remember(_ j: Job) {
        let s = Saved(id: j.id, project: j.project, package: j.package.lastPathComponent, settings: j.settings, output: j.output.lastPathComponent, progress: j.progress)
        try? FileManager.default.createDirectory(at: j.parts, withIntermediateDirectories: true)
        try? JSONEncoder().encode(s).write(to: j.parts.appendingPathComponent("job.json"), options: .atomic)
    }
    private func forget(_ j: Job) { try? FileManager.default.removeItem(at: j.parts) }

    /// Lists exports that were still running when the app was closed.
    func restore() {
        let fm = FileManager.default
        for u in (try? fm.contentsOfDirectory(at: Self.workFolder, includingPropertiesForKeys: nil)) ?? [] where !jobs.contains(where: { $0.id.uuidString == u.lastPathComponent }) {
            guard let d = try? Data(contentsOf: u.appendingPathComponent("job.json")), let s = try? JSONDecoder().decode(Saved.self, from: d) else { try? fm.removeItem(at: u); continue }
            // The app's folder moves when it is updated, so only names are stored.
            let package = ProjectStore.folder.appendingPathComponent(s.package)
            guard fm.fileExists(atPath: package.path) else { try? fm.removeItem(at: u); continue }
            let j = Job(id: s.id, project: s.project, package: package, settings: s.settings, output: Self.folder.appendingPathComponent(s.output))
            j.state = .interrupted; j.progress = s.progress
            jobs.append(j)
        }
    }

    /// System errors get their codes, because "The operation could not be completed" says nothing.
    static func describe(_ e: Error) -> String {
        if e is LocalizedError { return e.localizedDescription }
        let n = e as NSError, inner = n.userInfo[NSUnderlyingErrorKey] as? NSError
        return "\(n.localizedDescription) (\(n.domain) \(n.code)\(inner.map { ", \($0.domain) \($0.code)" } ?? ""))"
    }

    /// Called when the app is in front again. Exports left over from an earlier launch wait for a tap,
    /// in case one of them is why the app closed.
    func continueInterrupted() { for j in jobs where j.state == .interrupted && j.started != nil { j.state = .waiting }; pump() }

    /// Snapshots the project, so editing can continue while it renders.
    @discardableResult func add(_ project: Project, package: URL, settings: ExportSettings) throws -> Job {
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let base = project.name.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
        func url(_ n: Int) -> URL {
            let name = n == 0 ? base : "\(base) \(n + 1)"
            return Self.folder.appendingPathComponent(settings.format == .png ? name + " frames" : "\(name).\(settings.fileExtension)")
        }
        var n = 0
        while FileManager.default.fileExists(atPath: url(n).path) || jobs.contains(where: { $0.output == url(n) }) { n += 1 }
        let j = Job(project: project, package: package, settings: settings, output: url(n))
        jobs.append(j)
        remember(j)
        pump()
        return j
    }

    func cancel(_ j: Job) {
        if j.id == runningID { expired = false; running?.cancel() } else if j.state == .waiting || j.state == .interrupted { j.state = .cancelled; forget(j) }
    }

    func retry(_ j: Job) { if j.state != .interrupted { j.progress = 0 }; j.state = .waiting; remember(j); pump() }

    /// Forgets the entry; finished files stay in the Exports folder.
    func remove(_ j: Job) { if j.id != runningID { jobs.removeAll { $0.id == j.id }; forget(j) } }

    private func pump() {
        guard running == nil, let j = jobs.first(where: { $0.state == .waiting }) else { return }
        j.state = .rendering; j.started = Date(); j.before = j.progress; runningID = j.id; expired = false
        KeepAwake.begin()
        // iOS grants a short grace period after backgrounding, nothing more.
        var bg = UIBackgroundTaskIdentifier.invalid
        bg = UIApplication.shared.beginBackgroundTask(withName: "Export") { [weak self] in
            MainActor.assumeIsolated { self?.expired = true; self?.running?.cancel(); UIApplication.shared.endBackgroundTask(bg); bg = .invalid }
        }
        running = Task {
            do {
                try await ExportEngine.export(j.project, package: j.package, settings: j.settings, to: j.output, parts: j.parts) { p in Task { @MainActor in if j.state == .rendering { j.progress = max(j.progress, p) } } }
                j.progress = 1; j.state = .finished; forget(j)
            } catch where expired || UIApplication.shared.applicationState == .background {
                // iOS also takes the encoder away in the background, which arrives here as another error.
                j.state = .interrupted; remember(j)
            } catch is CancellationError { j.state = .cancelled; forget(j) } catch { j.state = .failed(Self.describe(error)); forget(j) }
            if bg != .invalid { UIApplication.shared.endBackgroundTask(bg) }
            running = nil; runningID = nil; expired = false
            KeepAwake.end()
            // An interrupted queue waits until the app is in front again.
            if j.state != .interrupted { pump() } else if UIApplication.shared.applicationState == .active { continueInterrupted() }
        }
    }
}
