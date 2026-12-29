import Foundation

public enum ProjectArchiveError: Error, Equatable, LocalizedError {
    case notAProject
    case newerSchema(found: Int, supported: Int)
    case missingMigration(from: Int)
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case .notAProject: "This file is not a ZMF AfterFX Studio project."
        case .newerSchema(let f, let s): "This project was saved by a newer app version (schema \(f); this version reads up to \(s))."
        case .missingMigration(let v): "No migration is available from project schema \(v)."
        case .invalid(let why): "The project file is damaged: \(why)"
        }
    }
}

/// Reads and writes `project.json` inside a `.zmfproject` folder package.
/// Layout: `Name.zmfproject/project.json`, `Name.zmfproject/media/*`.
public enum ProjectArchive {
    public static let fileExtension = "zmfproject"
    /// Packages written before the rename open unchanged.
    public static let readableExtensions: Set = [fileExtension, "zmotion"]
    public static let manifestName = "project.json"
    public static let mediaFolder = "media"

    /// Each entry upgrades the raw JSON from its key version to key + 1.
    public typealias Migration = @Sendable (inout [String: Any]) throws -> Void
    static let migrations: [Int: Migration] = [:]

    public static func encode(_ project: Project) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .prettyPrinted]
        e.dateEncodingStrategy = .iso8601
        return try e.encode(project)
    }

    public static func decode(_ data: Data) throws -> Project {
        try decode(data, migrations: migrations, target: Project.currentSchemaVersion)
    }

    static func decode(_ data: Data, migrations: [Int: Migration], target: Int) throws -> Project {
        guard var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              var version = json["schemaVersion"] as? Int else { throw ProjectArchiveError.notAProject }
        guard version <= target else { throw ProjectArchiveError.newerSchema(found: version, supported: target) }
        var payload = data
        if version < target {
            while version < target {
                guard let step = migrations[version] else { throw ProjectArchiveError.missingMigration(from: version) }
                try step(&json)
                version += 1
                json["schemaVersion"] = version
            }
            payload = try JSONSerialization.data(withJSONObject: json)
        }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let project: Project
        do { project = try d.decode(Project.self, from: payload) } catch { throw ProjectArchiveError.invalid("\(error)") }
        try validate(project)
        return project
    }

    static func validate(_ p: Project) throws {
        guard !p.compositions.isEmpty else { throw ProjectArchiveError.invalid("no compositions") }
        for c in p.compositions {
            guard c.width > 0, c.height > 0, c.width <= 16384, c.height <= 16384 else { throw ProjectArchiveError.invalid("bad frame size") }
            guard c.frameRate.isFinite, c.frameRate > 0, c.frameRate <= 240 else { throw ProjectArchiveError.invalid("bad frame rate") }
        }
        // A media name must stay inside the package's media folder.
        for a in p.assets where a.fileName.contains("/") || a.fileName.contains("..") || a.fileName.isEmpty {
            throw ProjectArchiveError.invalid("unsafe media path")
        }
    }

    /// Atomic: a crash mid-save leaves the previous manifest intact.
    public static func save(_ project: Project, to package: URL) throws {
        try FileManager.default.createDirectory(at: package.appendingPathComponent(mediaFolder), withIntermediateDirectories: true)
        try encode(project).write(to: package.appendingPathComponent(manifestName), options: .atomic)
    }

    public static func load(from package: URL) throws -> Project {
        guard let data = try? Data(contentsOf: package.appendingPathComponent(manifestName)) else { throw ProjectArchiveError.notAProject }
        return try decode(data)
    }

    public static func mediaURL(_ asset: MediaAsset, in package: URL) -> URL {
        package.appendingPathComponent(mediaFolder).appendingPathComponent(asset.fileName)
    }

    /// Assets whose files are missing and need relinking.
    public static func missingMedia(_ project: Project, in package: URL) -> [MediaAsset] {
        project.assets.filter { !FileManager.default.fileExists(atPath: mediaURL($0, in: package).path) }
    }
}
