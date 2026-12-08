import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import AVFoundation

struct HomeView: View {
    @State private var projects: [Project] = []
    @State private var path: [UUID] = []
    @State private var pickerItem: PhotosPickerItem?
    @State private var showFiles = false
    @State private var importing = false
    @State private var errorMessage: String?

    @State private var toDelete: Project?
    @State private var showTutorial = false

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    newProjectCard
                    if projects.isEmpty {
                        emptyState
                    } else {
                        Text("Seus projetos")
                            .font(.title3.weight(.bold))
                        LazyVGrid(columns: columns, spacing: 14) {
                            ForEach(projects) { p in
                                NavigationLink(value: p.id) {
                                    ProjectCard(project: p, subtitle: subtitle(for: p))
                                }
                                .buttonStyle(PressableStyle())
                                .contextMenu {
                                    Button(role: .destructive) { toDelete = p } label: {
                                        Label("Apagar projeto", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
            .background(Theme.bg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: UUID.self) { id in
                ProjectLoaderView(id: id)
            }
            .overlay {
                if importing {
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large).tint(.white)
                        Text("Importando vídeo…").font(.subheadline)
                    }
                    .padding(28)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.surface2))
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
            .confirmationDialog("Apagar \"\(toDelete?.name ?? "")\"?", isPresented: Binding(
                get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }), titleVisibility: .visible) {
                Button("Apagar projeto", role: .destructive) {
                    if let p = toDelete { ProjectStore.delete(p.id) }
                    toDelete = nil
                    reload()
                }
            } message: {
                Text("O projeto e as análises somem deste app. O vídeo original na sua Galeria continua lá.")
            }
            .fullScreenCover(isPresented: $showTutorial) {
                OnboardingView { showTutorial = false }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Editor 3D")
                    .font(.system(size: 34, weight: .heavy))
                Text("Texto 3D dentro dos seus vídeos")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
            }
            Spacer()
            Button { showTutorial = true } label: {
                Image(systemName: "questionmark")
                    .font(.system(size: 15, weight: .bold))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Theme.surface2))
            }
            .foregroundStyle(.white)
            .accessibilityLabel("Como usar")
        }
        .padding(.top, 14)
    }

    private var newProjectCard: some View {
        VStack(spacing: 10) {
            PhotosPicker(selection: $pickerItem, matching: .videos) {
                HStack(spacing: 14) {
                    Image(systemName: "plus")
                        .font(.system(size: 22, weight: .bold))
                        .frame(width: 50, height: 50)
                        .background(Circle().fill(.white.opacity(0.2)))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Novo projeto").font(.headline)
                        Text("Escolha um vídeo da Galeria").font(.subheadline).opacity(0.85)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.headline).opacity(0.7)
                }
                .foregroundStyle(.white)
                .padding(18)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.accent))
            }
            .buttonStyle(PressableStyle())
            Button { showFiles = true } label: {
                Label("Importar do app Arquivos", systemImage: "folder")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface))
            }
            .buttonStyle(PressableStyle())
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "film.stack")
                .font(.system(size: 40))
                .foregroundStyle(Theme.muted)
            Text("Comece seu primeiro projeto").font(.headline)
            Text("Escolha um vídeo e adicione textos 3D que acompanham a cena.")
                .font(.subheadline)
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private func subtitle(for p: Project) -> String {
        guard let v = p.video else { return "sem vídeo" }
        let fps = Int(v.frameRate.rounded())
        let d = Int(v.duration.rounded())
        return String(format: "%d:%02d", d / 60, d % 60) + " · \(fps) fps"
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

/// Cartão de projeto com miniatura do vídeo.
struct ProjectCard: View {
    let project: Project
    let subtitle: String
    @State private var thumb: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface2)
                if let thumb {
                    Image(uiImage: thumb)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "film").font(.title).foregroundStyle(Theme.muted)
                }
            }
            .frame(height: 210)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                if !project.layers.isEmpty {
                    Label("\(project.layers.count)", systemImage: "textformat")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(.black.opacity(0.6)))
                        .padding(8)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(project.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, 2)
        }
        .foregroundStyle(.white)
        .task(id: project.id) { thumb = await ProjectThumbnails.image(for: project) }
    }
}

/// Miniatura do primeiro segundo do vídeo, guardada na pasta do projeto.
enum ProjectThumbnails {
    static func image(for project: Project) async -> UIImage? {
        let file = ProjectStore.folder(for: project.id).appendingPathComponent("thumb.jpg")
        if let data = try? Data(contentsOf: file), let img = UIImage(data: data) { return img }
        guard let url = ProjectStore.videoURL(for: project) else { return nil }
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 480, height: 480)
        guard let cg = try? await gen.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image else { return nil }
        let img = UIImage(cgImage: cg)
        if let jpg = img.jpegData(compressionQuality: 0.8) { try? jpg.write(to: file) }
        return img
    }
}
