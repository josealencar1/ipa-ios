import SwiftUI
import simd
import UIKit

// MARK: - Utilidades

struct ValueSlider: View {
    let title: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    var format: String = "%.2f"

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.caption)
                .frame(width: 92, alignment: .leading)
            Slider(value: $value, in: range)
            Text(String(format: format, value))
                .font(.caption.monospacedDigit())
                .frame(width: 52, alignment: .trailing)
        }
    }
}

extension RGBA {
    var color: Color {
        Color(.sRGB, red: Double(r), green: Double(g), blue: Double(b), opacity: Double(a))
    }

    init(_ color: Color) {
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        func c(_ v: CGFloat) -> Float { Float(min(max(v, 0), 1)) }
        self.init(r: c(r), g: c(g), b: c(b), a: c(a))
    }
}

private struct NoSelection: View {
    var body: some View {
        Text("Selecione uma camada em Camadas.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.top, 20)
    }
}

// MARK: - Camadas

struct LayersPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button { model.addTextLayer() } label: { Label("Texto", systemImage: "plus") }
                    .buttonStyle(.borderedProminent)
                Spacer()
                Button { model.duplicateSelected() } label: { Image(systemName: "plus.square.on.square") }
                    .disabled(model.selectedLayer == nil)
                Button(role: .destructive) { model.deleteSelected() } label: { Image(systemName: "trash") }
                    .disabled(model.selectedLayer == nil)
            }
            .buttonStyle(.bordered)

            ForEach(Array(model.project.layers.reversed())) { layer in
                HStack {
                    Image(systemName: "textformat")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(layer.name).font(.subheadline.weight(.semibold))
                        Text(layer.text.string.replacingOccurrences(of: "\n", with: " "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button { model.toggleVisibility(layer.id) } label: {
                        Image(systemName: layer.visible ? "eye" : "eye.slash")
                    }
                    .buttonStyle(.borderless)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(layer.id == model.selectedLayerID ? Color.accentColor.opacity(0.3) : Color.white.opacity(0.06))
                )
                .contentShape(Rectangle())
                .onTapGesture { model.selectedLayerID = layer.id }
            }
        }
    }
}

// MARK: - Texto

struct TextPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        if let layer = model.selectedLayer {
            VStack(spacing: 10) {
                TextField("Digite o texto", text: model.binding(\.text.string, default: "", key: "string"), axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)

                HStack {
                    Menu {
                        ForEach(FontCatalog.choices) { f in
                            Button(f.label) { model.updateSelected("font") { $0.text.fontName = f.name } }
                        }
                    } label: {
                        Label(FontCatalog.label(for: layer.text.fontName), systemImage: "textformat")
                    }
                    Spacer()
                    Picker("Alinhamento", selection: model.binding(\.text.alignment, default: .center, key: "align")) {
                        Image(systemName: "text.alignleft").tag(TextAlign.left)
                        Image(systemName: "text.aligncenter").tag(TextAlign.center)
                        Image(systemName: "text.alignright").tag(TextAlign.right)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 140)
                }

                ValueSlider(title: "Tamanho", value: model.binding(\.text.size, default: 0.4, key: "size"), range: 0.05...3)
                ValueSlider(title: "Profundidade", value: model.binding(\.text.extrusion, default: 0.06, key: "extrusion"), range: 0.001...1, format: "%.3f")
                ValueSlider(title: "Entre letras", value: model.binding(\.text.tracking, default: 0, key: "tracking"), range: -200...800, format: "%.0f")
                ValueSlider(title: "Entre linhas", value: model.binding(\.text.lineSpacing, default: 1, key: "lineSpacing"), range: 0.5...3)
            }
        } else {
            NoSelection()
        }
    }
}

// MARK: - Posição (transformação 3D completa)

struct TransformPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        if model.selectedLayer != nil {
            VStack(spacing: 8) {
                Text("Arraste no vídeo para mover, pinça para escalar, gire com 2 dedos.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Group {
                    ValueSlider(title: "Posição X", value: model.binding(\.transform.position.x, default: 0, key: "px"), range: -10...10)
                    ValueSlider(title: "Posição Y", value: model.binding(\.transform.position.y, default: 0, key: "py"), range: -10...10)
                    ValueSlider(title: "Distância", value: distance, range: 0.2...50)
                }
                Group {
                    ValueSlider(title: "Giro X", value: model.binding(\.transform.rotation.x, default: 0, key: "rx"), range: -180...180, format: "%.0f°")
                    ValueSlider(title: "Giro Y", value: model.binding(\.transform.rotation.y, default: 0, key: "ry"), range: -180...180, format: "%.0f°")
                    ValueSlider(title: "Giro Z", value: model.binding(\.transform.rotation.z, default: 0, key: "rz"), range: -180...180, format: "%.0f°")
                }
                ValueSlider(title: "Escala", value: uniformScale, range: 0.05...10)
                HStack {
                    Button("Zerar giro") { model.updateSelected("resetRot") { $0.transform.rotation = .zero } }
                    Button("Escala 100%") { model.updateSelected("resetScale") { $0.transform.scale = SIMD3<Float>(repeating: 1) } }
                    Button("Centralizar") {
                        model.updateSelected("center") { $0.transform.position.x = 0; $0.transform.position.y = 0 }
                    }
                }
                .buttonStyle(.bordered)
                .font(.caption)

                TimingSection(model: model)
            }
        } else {
            NoSelection()
        }
    }

    /// Distância até a câmera (positiva para o usuário; Z negativo internamente).
    private var distance: Binding<Float> {
        Binding(
            get: { -(model.selectedLayer?.transform.position.z ?? -3) },
            set: { v in model.updateSelected("pz") { $0.transform.position.z = -v } }
        )
    }

    private var uniformScale: Binding<Float> {
        Binding(
            get: { model.selectedLayer?.transform.scale.x ?? 1 },
            set: { v in model.updateSelected("scale") { $0.transform.scale = SIMD3<Float>(repeating: v) } }
        )
    }
}

struct TimingSection: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        let duration = Float(max(model.duration, 0.01))
        VStack(spacing: 6) {
            Text("Tempo na tela")
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            ValueSlider(title: "Entra em", value: Binding(
                get: { Float(model.selectedLayer?.startTime ?? 0) },
                set: { v in model.updateSelected("start") { $0.startTime = Double(v) } }
            ), range: 0...duration, format: "%.1fs")
            ValueSlider(title: "Sai em", value: Binding(
                get: { Float(model.selectedLayer?.endTime ?? Double(duration)) },
                set: { v in
                    model.updateSelected("end") { l in
                        l.endTime = v >= duration - 0.01 ? nil : Double(v)
                    }
                }
            ), range: 0...duration, format: "%.1fs")
        }
        .padding(.top, 6)
    }
}

// MARK: - Aparência

struct LookPanel: View {
    @ObservedObject var model: EditorModel
    private let swatches: [RGBA] = [
        RGBA(r: 1, g: 1, b: 1, a: 1), RGBA(r: 0.05, g: 0.05, b: 0.05, a: 1),
        RGBA(r: 1, g: 0.84, b: 0.2, a: 1), RGBA(r: 1, g: 0.45, b: 0.1, a: 1),
        RGBA(r: 0.95, g: 0.15, b: 0.2, a: 1), RGBA(r: 1, g: 0.3, b: 0.7, a: 1),
        RGBA(r: 0.2, g: 0.85, b: 1, a: 1), RGBA(r: 0.3, g: 1, b: 0.4, a: 1),
    ]

    var body: some View {
        if model.selectedLayer != nil {
            VStack(spacing: 12) {
                Picker("Material", selection: model.binding(\.text.material, default: .matte, key: "material")) {
                    ForEach(SurfaceMaterial.allCases) { m in Text(m.label).tag(m) }
                }
                .pickerStyle(.segmented)

                HStack(spacing: 10) {
                    ForEach(0..<swatches.count, id: \.self) { i in
                        Circle()
                            .fill(swatches[i].color)
                            .frame(width: 26, height: 26)
                            .overlay(Circle().stroke(Color.white.opacity(0.5), lineWidth: 1))
                            .onTapGesture { model.updateSelected("color") { $0.text.color = swatches[i] } }
                    }
                    ColorPicker("", selection: Binding(
                        get: { model.selectedLayer?.text.color.color ?? .white },
                        set: { c in model.updateSelected("color") { $0.text.color = RGBA(c) } }
                    ), supportsOpacity: false)
                    .labelsHidden()
                }

                ValueSlider(title: "Opacidade", value: model.binding(\.opacity, default: 1, key: "opacity"), range: 0...1)
            }
        } else {
            NoSelection()
        }
    }
}
