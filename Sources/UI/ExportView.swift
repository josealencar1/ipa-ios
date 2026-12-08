import SwiftUI
import UIKit

struct ExportView: View {
    let project: Project
    @Environment(\.dismiss) private var dismiss
    @State private var codec: ExportCodec = .hevc
    @State private var progress: Double = 0
    @State private var running = false
    @State private var resultURL: URL?
    @State private var errorMessage: String?
    @State private var savedToPhotos = false
    @State private var exporter: VideoExporter?
    @State private var startDate = Date()

    var body: some View {
        NavigationStack {
            Form {
                Section("Saída") {
                    if let v = project.video {
                        LabeledContent("Resolução", value: "\(v.width)×\(v.height)")
                        LabeledContent("Quadros/s", value: String(format: "%.2f", v.frameRate))
                        LabeledContent("Duração", value: String(format: "%.1f s", v.duration))
                    }
                    Picker("Codec", selection: $codec) {
                        ForEach(ExportCodec.allCases) { c in Text(c.label).tag(c) }
                    }
                    .disabled(running)
                }

                Section {
                    if running {
                        ProgressView(value: progress) {
                            Text("Exportando… \(Int(progress * 100))%")
                        }
                        Text("Mantenha o app aberto até terminar.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Cancelar", role: .destructive) { exporter?.cancel() }
                    } else if let url = resultURL {
                        Label("Pronto em \(String(format: "%.0f", Date().timeIntervalSince(startDate))) s", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Button {
                            Task {
                                do {
                                    try await PhotoSaver.saveVideo(url)
                                    savedToPhotos = true
                                } catch {
                                    errorMessage = error.localizedDescription
                                }
                            }
                        } label: {
                            Label(savedToPhotos ? "Salvo na Galeria" : "Salvar na Galeria", systemImage: "photo.badge.arrow.down")
                        }
                        .disabled(savedToPhotos)
                        ShareLink(item: url) { Label("Compartilhar", systemImage: "square.and.arrow.up") }
                        Text("Também fica em Arquivos > No meu iPhone > Editor 3D > Exportados.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Button { start() } label: {
                            Label("Exportar vídeo", systemImage: "film")
                        }
                    }
                }

                if let e = errorMessage {
                    Section { Text(e).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Exportar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fechar") {
                        exporter?.cancel()
                        dismiss()
                    }
                }
            }
            .interactiveDismissDisabled(running)
        }
    }

    private func start() {
        guard let source = ProjectStore.videoURL(for: project) else {
            errorMessage = "Vídeo do projeto não encontrado."
            return
        }
        let safeName = project.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let stamp = Int(Date().timeIntervalSince1970)
        let output = ProjectStore.exportsRoot.appendingPathComponent("\(safeName)-\(stamp).mp4")
        let ex = VideoExporter()
        exporter = ex
        running = true
        progress = 0
        errorMessage = nil
        savedToPhotos = false
        startDate = Date()
        UIApplication.shared.isIdleTimerDisabled = true
        let chosen = codec
        Task {
            do {
                let url = try await ex.export(project: project, sourceURL: source, outputURL: output, codec: chosen) { p in
                    DispatchQueue.main.async { progress = p }
                }
                resultURL = url
            } catch ExportError.cancelled {
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
            running = false
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }
}
