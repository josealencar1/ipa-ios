import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct HomeView: View {
    @State private var projects: [Project] = []
    @State private var path: [UUID] = []
    @State private var pickerItem: PhotosPickerItem?
    @State private var showFiles = false
    @State private var importing = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    PhotosPicker(selection: $pickerItem, matching: .videos) {
                        Label("Novo projeto da Galeria", systemImage: "photo.on.rectangle.angled")
                    }
                    Button {
                        showFiles = true
                    } label: {
                        Label("Novo projeto do Arquivos", systemImage: "folder")
                    }
                }
                Section("Projetos") {
                    if projects.isEmpty {
                        Text("Nenhum projeto ainda. Importe um vídeo para começar.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(projects) { p in
                        NavigationLink(value: p.id) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name).font(.headline)
                                Text(subtitle(for: p)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        for i in offsets { ProjectStore.delete(projects[i].id) }
                        reload()
                    }
                }
            }
            .navigationTitle("Editor 3D")
            .navigationDestination(for: UUID.self) { id in
                ProjectLoaderView(id: id)
            }
            .overlay {
                if importing {
                    ProgressView("Importando vídeo…")
                        .padding(24)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .onChange(of: pickerItem) { _, item in
                if let item = item { importFromPhotos(item) }
            }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.movie, .video],
                          allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first { importFromFiles(url) }
                case .failure(let error):
                    errorMessage = error.localizedDescription
                }
            }
            .onAppear { reload() }
            .alert("Erro", isPresented: Binding(get: { errorMessage != nil },
                                                set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func subtitle(for p: Project) -> String {
        guard let v = p.video else { return "sem vídeo" }
        let fps = Int(v.frameRate.rounded())
        return "\(v.width)×\(v.height) · \(fps) fps · \(String(format: "%.1f", v.duration)) s"
    }

    private func reload() {
        projects = ProjectStore.listAll()
    }

    private func newName() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.dateFormat = "d MMM HH:mm"
        return "Projeto \(f.string(from: Date()))"
    }

    private func importFromPhotos(_ item: PhotosPickerItem) {
        importing = true
        Task {
            do {
                guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                    throw ProjectError.noVideoTrack
                }
                let project = try await ProjectStore.createProject(fromVideoAt: movie.url, name: newName())
                try? FileManager.default.removeItem(at: movie.url)
                reload()
                path.append(project.id)
            } catch {
                errorMessage = error.localizedDescription
            }
            importing = false
            pickerItem = nil
        }
    }

    private func importFromFiles(_ url: URL) {
        importing = true
        Task {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let project = try await ProjectStore.createProject(fromVideoAt: url, name: newName())
                reload()
                path.append(project.id)
            } catch {
                errorMessage = error.localizedDescription
            }
            importing = false
        }
    }
}

/// Carrega o projeto do disco e abre o editor.
struct ProjectLoaderView: View {
    let id: UUID

    var body: some View {
        if let project = try? ProjectStore.load(id) {
            EditorView(project: project)
        } else {
            Text("Projeto não encontrado.")
                .foregroundStyle(.secondary)
        }
    }
}
