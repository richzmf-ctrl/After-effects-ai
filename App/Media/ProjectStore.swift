import AVFoundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import ZMFCore

struct ProjectSummary: Identifiable, Hashable {
    var id: URL { url }
    var url: URL
    var name: String
    var modified: Date
    var detail: String
    var isReference: Bool
    var folder: String?
    var thumbnail: URL { ProjectStore.thumbnail(url) }
}

/// File locations and copying. Originals are only ever read.
enum ProjectStore {
    static var folder: URL { URL.documentsDirectory.appendingPathComponent("Projects") }

    static func thumbnail(_ package: URL) -> URL { package.appendingPathComponent("thumbnail.jpg") }

    // MARK: Folders

    /// Folder names by project file name. Files stay where they are, so shared and backed-up projects keep working.
    static var folders: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "projectFolders") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "projectFolders") }
    }

    // MARK: Backups

    private static let backupLimit = 12
    static func backupFolder(_ package: URL) -> URL { package.appendingPathComponent("backups", isDirectory: true) }

    /// Keeps a copy of the project file at most every five minutes, oldest dropped first.
    static func backUp(_ package: URL) {
        let fm = FileManager.default, dir = backupFolder(package), known = backups(package)
        if let last = known.first, last.date.timeIntervalSinceNow > -300 { return }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? fm.copyItem(at: ProjectArchive.projectFile(in: package), to: dir.appendingPathComponent("\(Int(Date().timeIntervalSince1970)).json"))
        for old in known.dropFirst(backupLimit - 1) { try? fm.removeItem(at: old.url) }
    }

    /// Newest first.
    static func backups(_ package: URL) -> [(url: URL, date: Date)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: backupFolder(package), includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { u in Double(u.deletingPathExtension().lastPathComponent).map { (u, Date(timeIntervalSince1970: $0)) } }.sorted { $0.1 > $1.1 }
    }

    static func rename(_ s: ProjectSummary, to name: String) throws {
        var p = try ProjectArchive.load(from: s.url)
        p.name = name
        try ProjectArchive.save(p, to: s.url)
    }

    static func list() -> [ProjectSummary] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let folders = Self.folders
        return urls.filter { ProjectArchive.readableExtensions.contains($0.pathExtension) }.compactMap { u in
            guard let p = try? ProjectArchive.load(from: u) else { return nil }
            let c = p.main
            return ProjectSummary(url: u, name: p.name, modified: p.modified, detail: "\(c.width)×\(c.height) · \(c.frameRate.formatted(.number.precision(.fractionLength(0...2)))) fps · \(timecode(c.duration))", isReference: p.referenceAssetID != nil, folder: folders[u.lastPathComponent])
        }.sorted { $0.modified > $1.modified }
    }

    static func create(_ project: Project) throws -> URL {
        let safe = project.name.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
        var url = folder.appendingPathComponent("\(safe).\(ProjectArchive.fileExtension)"), n = 2
        while FileManager.default.fileExists(atPath: url.path) { url = folder.appendingPathComponent("\(safe) \(n).\(ProjectArchive.fileExtension)"); n += 1 }
        try ProjectArchive.save(project, to: url)
        return url
    }

    static func duplicate(_ s: ProjectSummary) throws {
        var p = try ProjectArchive.load(from: s.url)
        p.id = UUID(); p.name += " copy"; p.modified = Date()
        let url = try create(p)
        try copyFiles(from: s.url, to: url)
    }

    /// Media and lookup tables; proxies and backups are made again as needed.
    private static func copyFiles(from a: URL, to b: URL) throws {
        let fm = FileManager.default
        for dir in [ProjectArchive.mediaFolder, "luts"] {
            let from = a.appendingPathComponent(dir), to = b.appendingPathComponent(dir)
            guard let files = try? fm.contentsOfDirectory(at: from, includingPropertiesForKeys: nil) else { continue }
            try fm.createDirectory(at: to, withIntermediateDirectories: true)
            for f in files where !fm.fileExists(atPath: to.appendingPathComponent(f.lastPathComponent).path) { try fm.copyItem(at: f, to: to.appendingPathComponent(f.lastPathComponent)) }
        }
    }

    /// Brings in a project shared from another device, after validating it.
    static func importPackage(_ url: URL) throws -> URL {
        let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let p = try ProjectArchive.load(from: url)
        let dst = try create(p)
        try copyFiles(from: url, to: dst)
        return dst
    }

    /// Copies a file into the project and reads its basic properties.
    static func importMedia(_ url: URL, name: String? = nil, into package: URL) async throws -> MediaAsset {
        let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let title = name ?? url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        var file = "\(UUID().uuidString).\(ext.isEmpty ? "mov" : ext)"
        var dst = package.appendingPathComponent(ProjectArchive.mediaFolder).appendingPathComponent(file)
        try FileManager.default.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: url, to: dst)
        do {
            if ObjectRenderer.fileExtensions.contains(ext) {
                // Loading it once proves that it can be drawn.
                _ = try ObjectRenderer.load(dst)
                return MediaAsset(name: title, kind: .model, fileName: file)
            }
            if let s = CGImageSourceCreateWithURL(dst as CFURL, nil), CGImageSourceGetCount(s) > 1, CGImageSourceGetType(s).map({ $0 as String }) == UTType.gif.identifier {
                // Animated GIFs become a movie, so they can be trimmed, retimed and tracked like any clip.
                let movie = dst.deletingPathExtension().appendingPathExtension("mov")
                try await ClipAnalysis.movie(fromGIF: s, to: movie)
                try? FileManager.default.removeItem(at: dst)
                dst = movie; file = movie.lastPathComponent
            }
            if let s = CGImageSourceCreateWithURL(dst as CFURL, nil), let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
               var w = p[kCGImagePropertyPixelWidth] as? Int, var h = p[kCGImagePropertyPixelHeight] as? Int {
                if let o = p[kCGImagePropertyOrientation] as? Int, o > 4 { swap(&w, &h) }
                return MediaAsset(name: title, kind: .image, fileName: file, width: w, height: h)
            }
            let asset = AVURLAsset(url: dst)
            let duration = try await asset.load(.duration).seconds, audio = try await !asset.loadTracks(withMediaType: .audio).isEmpty
            if let v = try await asset.loadTracks(withMediaType: .video).first {
                let (size, tf, fps) = try await v.load(.naturalSize, .preferredTransform, .nominalFrameRate)
                let s = size.applying(tf)
                return MediaAsset(name: title, kind: .video, fileName: file, duration: duration, width: Int(abs(s.width).rounded()), height: Int(abs(s.height).rounded()), frameRate: Double(fps), hasAudio: audio)
            }
            guard audio else { throw MediaError.unreadable(title) }
            return MediaAsset(name: title, kind: .audio, fileName: file, duration: duration, hasAudio: true)
        } catch {
            try? FileManager.default.removeItem(at: dst)
            throw error is MediaError ? error : MediaError.unreadable(title)
        }
    }

    /// Direct links to media files only; pages that merely embed a video are refused.
    static func download(_ url: URL) async throws -> URL {
        guard url.scheme == "https" else { throw MediaError.unsupported("Use a secure (https) link that points directly to a video file.") }
        let (tmp, response) = try await URLSession.shared.download(from: url)
        guard let r = response as? HTTPURLResponse, r.statusCode == 200, let type = r.mimeType, type.hasPrefix("video/") || type.hasPrefix("audio/") || type == "application/octet-stream" else {
            throw MediaError.unsupported("That link doesn't lead to a video file. Download the video yourself and import it from Files or Photos.")
        }
        let ext = UTType(mimeType: type)?.preferredFilenameExtension ?? (url.pathExtension.isEmpty ? "mp4" : url.pathExtension)
        let dst = FileManager.default.temporaryDirectory.appendingPathComponent("\(url.deletingPathExtension().lastPathComponent.prefix(60)).\(ext)")
        try? FileManager.default.removeItem(at: dst)
        try FileManager.default.moveItem(at: tmp, to: dst)
        return dst
    }

    static func size(of url: URL) -> Int64 {
        if !url.hasDirectoryPath, let n = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true { return Int64(n) }
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var n: Int64 = 0
        for case let f as URL in e { n += Int64((try? f.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0) }
        return n
    }

    static var freeSpace: Int64 { (try? URL.documentsDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? 0 }
}

func timecode(_ s: Double) -> String {
    let t = max(0, s)
    return String(format: "%d:%05.2f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60))
}

/// The same file moved between Photos and the app.
struct PickedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { r in try PickedMovie(url: keep(r.file)) }
    }
    static func keep(_ u: URL) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dst = dir.appendingPathComponent(u.lastPathComponent)
        try FileManager.default.copyItem(at: u, to: dst)
        return dst
    }
}
struct PickedImage: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .image) { SentTransferredFile($0.url) } importing: { r in try PickedImage(url: PickedMovie.keep(r.file)) }
    }
}

extension UTType {
    static let zmfproject = UTType(exportedAs: "com.zmfstudios.afterfx.project")
    static let zmfstyle = UTType(exportedAs: "com.zmfstudios.afterfx.style")
    static let zmfpreset = UTType(exportedAs: "com.zmfstudios.afterfx.effects")
    static let zmfdna = UTType(exportedAs: "com.zmfstudios.afterfx.editdna")
    static let cubeLUT = UTType(importedAs: "com.adobe.cube-lut")
}
