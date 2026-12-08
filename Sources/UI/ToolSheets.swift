import SwiftUI

/// Ferramentas da barra de baixo. Cada uma abre um painel que deixa o vídeo visível em cima.
enum EditorTool: String, Identifiable {
    case edit, style, move, animate, effects, timing, keyframes, track, people
    case captions, captionAnimate, captionStyle, captionList, captionEdit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .edit: return "Editar texto"
        case .style: return "Estilo"
        case .move: return "Mover e girar"
        case .animate: return "Animar"
        case .effects: return "Efeitos"
        case .timing: return "Tempo na tela"
        case .keyframes: return "Keyframes"
        case .track: return "Rastrear câmera"
        case .people: return "Pessoas na frente"
        case .captions, .captionAnimate, .captionStyle, .captionList: return "Legendas"
        case .captionEdit: return "Corrigir legenda"
        }
    }

    var icon: String {
        switch self {
        case .edit: return "pencil"
        case .style: return "paintpalette"
        case .move: return "move.3d"
        case .animate: return "sparkles"
        case .effects: return "wand.and.stars"
        case .timing: return "clock"
        case .keyframes: return "diamond"
        case .track: return "scope"
        case .people: return "person.crop.rectangle"
        case .captions, .captionAnimate, .captionStyle, .captionList: return "captions.bubble"
        case .captionEdit: return "text.cursor"
        }
    }

    var help: String? {
        switch self {
        case .edit: return nil
        case .style: return "Cor, material e profundidade das letras 3D."
        case .move: return "Você também pode mexer direto no vídeo: arraste para mover, pinça para mudar o tamanho, dois dedos para girar."
        case .animate: return "Escolha uma animação pronta. Ela vira keyframes que você pode ajustar depois."
        case .effects: return "Brilho, sombra e desfoque. Os efeitos aparecem no preview e no vídeo exportado."
        case .timing: return "Quando o texto aparece e some. Você também pode arrastar as pontas brancas da barra na timeline."
        case .keyframes: return "Modo avançado, como no After Effects: cada propriedade tem um cronômetro. Ligado, mudar o valor grava um keyframe no tempo atual."
        case .track: return "Faz o texto acompanhar o movimento da câmera, como se estivesse no lugar de verdade. Ele fica flutuando onde você colocou."
        case .people: return "Recorta as pessoas do vídeo para o texto passar por trás delas."
        case .captions, .captionAnimate, .captionStyle, .captionList, .captionEdit: return nil
        }
    }

    var detents: Set<PresentationDetent> {
        switch self {
        case .keyframes: return [.large]
        case .captions, .captionAnimate, .captionStyle, .captionList: return [.medium, .large]
        default: return [.height(340), .medium, .large]
        }
    }
}

/// Conteúdo de cada ferramenta (reaproveita os painéis do editor).
struct ToolSheetContent: View {
    @ObservedObject var model: EditorModel
    let tool: EditorTool
    let onDone: () -> Void

    var body: some View {
        if tool == .keyframes {
            VStack(spacing: 0) {
                HStack {
                    Label(tool.title, systemImage: tool.icon).font(.headline)
                    Spacer()
                    Button("Pronto", action: onDone)
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.top, 18)
                if let help = tool.help {
                    Text(help)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                }
                TimelinePanel(model: model)
            }
            .background(Theme.bg)
        } else {
            ToolSheet(title: tool.title, icon: tool.icon, help: tool.help, onDone: onDone) {
                content
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch tool {
        case .track:
            TrackingPanel(model: model, section: .camera)
        case .people:
            TrackingPanel(model: model, section: .people)
        case .captions:
            CaptionsPanel(model: model, tab: .create)
        case .captionAnimate:
            CaptionsPanel(model: model, tab: .animate)
        case .captionStyle:
            CaptionsPanel(model: model, tab: .style)
        case .captionList:
            CaptionsPanel(model: model, tab: .list)
        case .captionEdit:
            CaptionSegmentPanel(model: model, clock: model.clock)
        default:
            if let layer = model.selectedLayer {
                switch tool {
                case .edit: TextEditPanel(model: model, layer: layer)
                case .style: StylePanel(model: model, layer: layer)
                case .move: PropertiesPanel(model: model)
                case .animate: AnimatePanel(model: model)
                case .effects: EffectsSection(model: model, layer: layer)
                case .timing: TimingSection(model: model)
                default: EmptyView()
                }
            } else {
                NoSelection()
            }
        }
    }
}

// MARK: - Editar texto

struct TextEditPanel: View {
    @ObservedObject var model: EditorModel
    let layer: Layer
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 12) {
            TextField("Digite seu texto", text: model.binding(\.text.string, default: "", key: "string"), axis: .vertical)
                .lineLimit(1...4)
                .font(.title3.weight(.semibold))
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface))
                .focused($focused)
                .onAppear {
                    if layer.text.string == TextStyle().string { focused = true }
                }

            Card(title: "Fonte") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(FontCatalog.choices) { f in
                            let isOn = f.name == layer.text.fontName
                            Button {
                                Theme.haptic()
                                model.updateSelected("font") { $0.text.fontName = f.name }
                            } label: {
                                VStack(spacing: 4) {
                                    Text("Aa")
                                        .font(Font(FontCatalog.font(named: f.name, size: 24)))
                                        .frame(height: 30)
                                    Text(f.label)
                                        .font(.system(size: 10))
                                        .lineLimit(1)
                                        .frame(width: 76)
                                }
                                .foregroundStyle(isOn ? .white : Theme.secondary)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(isOn ? Theme.accent.opacity(0.25) : Theme.surface2)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(isOn ? Theme.accent : .clear, lineWidth: 1.5)
                                )
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                }
            }

            Card(title: "Tamanho e espaçamento") {
                Picker("Alinhamento", selection: model.binding(\.text.alignment, default: .center, key: "align")) {
                    Image(systemName: "text.alignleft").tag(TextAlign.left)
                    Image(systemName: "text.aligncenter").tag(TextAlign.center)
                    Image(systemName: "text.alignright").tag(TextAlign.right)
                }
                .pickerStyle(.segmented)
                ValueSlider(title: "Tamanho", value: model.binding(\.text.size, default: 0.4, key: "size"), range: 0.05...3)
                ValueSlider(title: "Entre letras", value: model.binding(\.text.tracking, default: 0, key: "tracking"), range: -200...800, format: "%.0f")
                ValueSlider(title: "Entre linhas", value: model.binding(\.text.lineSpacing, default: 1, key: "lineSpacing"), range: 0.5...3)
            }

            Card(title: "Nome na timeline") {
                TextField("Nome", text: model.binding(\.name, default: "", key: "name"))
                    .textFieldStyle(.roundedBorder)
            }
        }
    }
}

// MARK: - Estilo

struct StylePanel: View {
    @ObservedObject var model: EditorModel
    let layer: Layer

    private let materialIcons: [SurfaceMaterial: String] = [
        .matte: "circle.fill", .glossy: "circle.lefthalf.filled", .metal: "sparkle", .neon: "lightbulb.fill",
    ]

    var body: some View {
        VStack(spacing: 12) {
            if let color = PropertyRegistry.descriptor(id: "color", in: layer) {
                PropRow(model: model, clock: model.clock, layerID: layer.id, desc: color)
            }
            Card(title: "Material") {
                HStack(spacing: 8) {
                    ForEach(SurfaceMaterial.allCases) { m in
                        let isOn = layer.text.material == m
                        Button {
                            Theme.haptic()
                            model.updateSelected("material") { $0.text.material = m }
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: materialIcons[m] ?? "circle")
                                    .font(.system(size: 20))
                                Text(m.label).font(.caption)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .foregroundStyle(isOn ? .white : Theme.secondary)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(isOn ? Theme.accent : Theme.surface2)
                            )
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
            }
            if let depth = PropertyRegistry.descriptor(id: "extrusion", in: layer) {
                PropRow(model: model, clock: model.clock, layerID: layer.id, desc: depth)
            }
        }
    }
}
