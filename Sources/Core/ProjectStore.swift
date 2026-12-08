import Foundation

/// Projetos ficam em Documents/Projetos/<id>/ (project.json + vídeo copiado).
/// Exportações ficam em Documents/Exportados/ (visível no app Arquivos).
enum ProjectStore {
    private static var fm: FileManager { FileManager.default }

    static var documents: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var projectsRoot: URL {
        let url = documents.appendingPathComponent("Projetos", isDirectory: true)
        try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var exportsRoot: URL {
        let url = documents.appendingPathComponent("Exportados", isDirectory: true)
        try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func folder(for id: UUID) -> URL {
        projectsRoot.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    static func projectFile(for id: UUID) -> URL {
        folder(for: id).appendingPathComponent("project.json")
    }

    static func videoURL(for project: Project) -> URL? {
        guard let name = project.videoFileName else { return nil }
        return folder(for: project.id).appendingPathComponent(name)
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    static func save(_ project: Project) throws {
        try fm.createDirectory(at: folder(for: project.id), withIntermediateDirectories: true)
        let data = try encoder.encode(project)
        try data.write(to: projectFile(for: project.id), options: .atomic)
    }

    static func load(_ id: UUID) throws -> Project {
        let url = projectFile(for: id)
        guard fm.fileExists(atPath: url.path) else { throw ProjectError.notFound }
        let data = try Data(contentsOf: url)
        return try decoder.decode(Project.self, from: data)
    }

    static func listAll() -> [Project] {
        let dirs = (try? fm.contentsOfDirectory(at: projectsRoot, includingPropertiesForKeys: nil)) ?? []
        var result: [Project] = []
        for dir in dirs {
            guard let id = UUID(uuidString: dir.lastPathComponent),
                  let p = try? load(id) else { continue }
            result.append(p)
        }
        return result.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    static func delete(_ id: UUID) {
        try? fm.removeItem(at: folder(for: id))
    }

    /// Copia o vídeo para dentro do projeto, lê as propriedades e salva.
    static func createProject(fromVideoAt source: URL, name: String) async throws -> Project {
        var project = Project(name: name)
        let dir = folder(for: project.id)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension.lowercased()
        let dest = dir.appendingPathComponent("video.\(ext)")
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        try fm.copyItem(at: source, to: dest)
        project.videoFileName = dest.lastPathComponent
        do {
            project.video = try await VideoInfo.load(from: dest)
        } catch {
            try? fm.removeItem(at: dir)
            throw error
        }
        project.layers = [Layer()]
        try save(project)
        return project
    }
}
