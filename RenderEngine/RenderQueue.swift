import SwiftUI
import UIKit
import ZMFCore

@MainActor @Observable final class RenderQueue {
    @MainActor @Observable final class Job: Identifiable {
        enum State: Equatable { case waiting, rendering, finished, cancelled, failed(String) }
        let id = UUID()
        let project: Project
        let package: URL
        let settings: ExportSettings
        let output: URL
        var state = State.waiting
        var progress = 0.0
        var started: Date?
        init(project: Project, package: URL, settings: ExportSettings, output: URL) {
            self.project = project; self.package = package; self.settings = settings; self.output = output
        }
        var remaining: TimeInterval? {
            guard state == .rendering, let started, progress > 0.03 else { return nil }
            return -started.timeIntervalSinceNow / progress * (1 - progress)
        }
    }

    private(set) var jobs: [Job] = []
    private var running: Task<Void, Never>?
    private var runningID: UUID?

    nonisolated static var folder: URL { URL.documentsDirectory.appendingPathComponent("Exports") }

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
        pump()
        return j
    }

    func cancel(_ j: Job) {
        if j.id == runningID { running?.cancel() } else if j.state == .waiting { j.state = .cancelled }
    }

    func retry(_ j: Job) { j.state = .waiting; j.progress = 0; pump() }

    /// Forgets the entry; finished files stay in the Exports folder.
    func remove(_ j: Job) { if j.id != runningID { jobs.removeAll { $0.id == j.id } } }

    private func pump() {
        guard running == nil, let j = jobs.first(where: { $0.state == .waiting }) else { return }
        j.state = .rendering; j.started = Date(); runningID = j.id
        UIApplication.shared.isIdleTimerDisabled = true
        // iOS grants a short grace period after backgrounding, nothing more.
        var bg = UIBackgroundTaskIdentifier.invalid
        bg = UIApplication.shared.beginBackgroundTask(withName: "Export") { [weak self] in
            MainActor.assumeIsolated { self?.running?.cancel(); UIApplication.shared.endBackgroundTask(bg); bg = .invalid }
        }
        running = Task {
            do {
                try await ExportEngine.export(j.project, package: j.package, settings: j.settings, to: j.output) { p in Task { @MainActor in if j.state == .rendering { j.progress = max(j.progress, p) } } }
                j.progress = 1; j.state = .finished
            } catch is CancellationError {
                j.state = UIApplication.shared.applicationState == .background ? .failed("iOS stopped the export because the app was in the background. Keep the app open and retry.") : .cancelled
            } catch { j.state = .failed(error.localizedDescription) }
            if bg != .invalid { UIApplication.shared.endBackgroundTask(bg) }
            running = nil; runningID = nil
            if !jobs.contains(where: { $0.state == .waiting }) { UIApplication.shared.isIdleTimerDisabled = false }
            pump()
        }
    }
}
