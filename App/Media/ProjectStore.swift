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
}

/// File locations and copying. Originals are only ever read.
enum ProjectStore {
    static var folder: URL { URL.documentsDirectory.appendingPathComponent("Projects") }

    static func list() -> [ProjectSummary] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { ProjectArchive.readableExtensions.contains($0.pathExtension) }.compactMap { u in
            guard let p = try? ProjectArchive.load(from: u) else { return nil }
            let c = p.main
            return ProjectSummary(url: u, name: p.name, modified: p.modified, detail: "\(c.width)×\(c.height) · \(c.frameRate.formatted(.number.precision(.fractionLength(0...2)))) fps · \(timecode(c.duration))", isReference: p.referenceAssetID != nil)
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
        for f in try FileManager.default.contentsOfDirectory(at: s.url.appendingPathComponent(ProjectArchive.mediaFolder), includingPropertiesForKeys: nil) {
            try FileManager.default.copyItem(at: f, to: url.appendingPathComponent(ProjectArchive.mediaFolder).appendingPathComponent(f.lastPathComponent))
        }
    }

    /// Brings in a project shared from another device, after validating it.
    static func importPackage(_ url: URL) throws -> URL {
        let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let p = try ProjectArchive.load(from: url)
        let dst = try create(p)
        for a in p.assets {
            let from = ProjectArchive.mediaURL(a, in: url)
            if FileManager.default.fileExists(atPath: from.path) { try FileManager.default.copyItem(at: from, to: ProjectArchive.mediaURL(a, in: dst)) }
        }
        return dst
    }

    /// Copies a file into the project and reads its basic properties.
    static func importMedia(_ url: URL, name: String? = nil, into package: URL) async throws -> MediaAsset {
        let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let title = name ?? url.lastPathComponent
        let ext = url.pathExtension.lowercased(), file = "\(UUID().uuidString).\(ext.isEmpty ? "mov" : ext)"
        let dst = package.appendingPathComponent(ProjectArchive.mediaFolder).appendingPathComponent(file)
        try FileManager.default.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: url, to: dst)
        do {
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
}
