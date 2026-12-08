import SwiftUI

enum CaptionTab: String, CaseIterable, Identifiable {
    case create, animate, style, list
    var id: String { rawValue }
    var label: String {
        switch self {
        case .create: return "Gerar"
        case .animate: return "Animação"
        case .style: return "Estilo"
        case .list: return "Lista"
        }
    }
}

/// Seção exclusiva de legendas: gerar pela fala (ou digitar), regras de divisão, animação e estilo
/// aplicados em todas, e a lista de blocos para corrigir.
struct CaptionsPanel: View {
    @ObservedObject var model: EditorModel
    @State var tab: CaptionTab

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Seção", selection: $tab) {
                ForEach(CaptionTab.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)

            if let err = model.captionError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.key)
                    Text(err).font(.footnote).foregroundStyle(Theme.secondary)
                    Spacer(minLength: 0)
                    Button { model.captionError = nil } label: { Image(systemName: "xmark").font(.caption) }
                        .foregroundStyle(Theme.muted)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface))
            }

            switch tab {
            case .create: CaptionCreateSection(model: model, goTo: { tab = $0 })
            case .animate: CaptionAnimateSection(model: model)
            case .style: CaptionStyleSection(model: model)
            case .list: CaptionListSection(model: model)
            }
        }
    }
}

// MARK: - Gerar

struct CaptionCreateSection: View {
    @ObservedObject var model: EditorModel
    let goTo: (CaptionTab) -> Void
    @State private var typing = false
    @State private var typed = ""
    @State private var confirmRedo = false
    @State private var confirmDelete = false
    @State private var srtURL: URL?

    private var track: CaptionTrack { model.project.captions ?? CaptionTrack() }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let p = model.captionProgress {
                Card {
                    HStack(spacing: 10) {
                        ProgressView().tint(Theme.accent)
                        Text(model.captionStatus).font(.subheadline.weight(.medium))
                    }
                    ProgressView(value: p).tint(Theme.accent)
                    Text("Tudo é feito no seu iPhone. O vídeo não sai do aparelho.")
                        .font(.caption).foregroundStyle(Theme.muted)
                }
            } else if !model.hasCaptions {
                startButtons
            } else {
                summary
            }

            if typing { typingCard }

            SplitSettingsCard(model: model)

            if model.hasCaptions && model.captionProgress == nil {
                Card(title: "Mais") {
                    Toggle("Mostrar legendas no vídeo", isOn: Binding(
                        get: { track.enabled },
                        set: { v in model.updateCaptions { $0.enabled = v } }))
                    if let url = srtURL {
                        ShareLink(item: url) {
                            Label("Exportar arquivo .srt", systemImage: "doc.text")
                        }
                    }
                    Button { confirmRedo = true } label: {
                        Label("Reconhecer a fala de novo", systemImage: "waveform")
                    }
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label("Apagar todas as legendas", systemImage: "trash")
                    }
                }
            }
        }
        .onAppear { srtURL = model.writeSRT() }
        .onChange(of: model.project.captions) { _, _ in srtURL = model.writeSRT() }
        .confirmationDialog("Reconhecer de novo? As correções feitas no texto serão substituídas.",
                            isPresented: $confirmRedo, titleVisibility: .visible) {
            Button("Reconhecer de novo") { model.generateCaptions() }
            Button("Cancelar", role: .cancel) {}
        }
        .confirmationDialog("Apagar todas as legendas?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Apagar", role: .destructive) { model.removeAllCaptions() }
            Button("Cancelar", role: .cancel) {}
        }
    }

    private var startButtons: some View {
        VStack(spacing: 10) {
            Button {
                Theme.haptic(.medium)
                model.generateCaptions()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "waveform.badge.mic")
                        .font(.system(size: 22, weight: .semibold))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Gerar legendas da fala").font(.headline)
                        Text("Reconhece o que é dito, em português, no próprio iPhone")
                            .font(.caption).opacity(0.85)
                    }
                    Spacer()
                }
                .foregroundStyle(.white)
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.accent))
            }
            .buttonStyle(PressableStyle())
            Button { typing.toggle() } label: {
                Label("Digitar o texto (o app sincroniza com a voz)", systemImage: "keyboard")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface))
            }
            .buttonStyle(PressableStyle())
            .foregroundStyle(.white)
        }
    }

    private var summary: some View {
        Card {
            HStack {
                Image(systemName: "captions.bubble.fill").foregroundStyle(Theme.accent)
                Text("\(track.segments.count) legendas · \(track.allWords.count) palavras")
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }
            Text("Toque numa legenda na faixa da timeline para corrigir. Mude a animação e o estilo nas abas de cima: vale para todas.")
                .font(.caption).foregroundStyle(Theme.secondary)
            HStack(spacing: 8) {
                quick("Animação", "sparkles") { goTo(.animate) }
                quick("Estilo", "paintpalette") { goTo(.style) }
                quick("Lista", "list.bullet") { goTo(.list) }
            }
        }
    }

    private func quick(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surface2))
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(.white)
    }

    private var typingCard: some View {
        Card(title: "Texto falado") {
            TextField("Cole ou digite tudo o que é falado no vídeo", text: $typed, axis: .vertical)
                .lineLimit(3...8)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surface2))
            Button {
                model.captionsFromTypedText(typed)
                typing = false
            } label: {
                Label("Criar legendas com este texto", systemImage: "checkmark")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

/// Regras de divisão com exemplo ao vivo.
struct SplitSettingsCard: View {
    @ObservedObject var model: EditorModel
    static let sample = "eu andei de bicicleta e cai na escola, mas levantei rápido. Você viu?"

    private var split: CaptionSplitSettings { model.project.captions?.split ?? CaptionSplitSettings() }

    private var preview: [String] {
        let words = CaptionWordBuilder.spread(Self.sample, from: 0, to: 6)
        var s = split
        s.pauseBreak = 0
        return CaptionSegmenter.segments(from: words, settings: s).map { seg in
            CaptionSegmenter.lines(of: seg, maxChars: s.maxChars, maxLines: s.maxLines)
                .map { $0.map(\.text).joined(separator: " ") }.joined(separator: " / ")
        }
    }

    private func bind<T>(_ kp: WritableKeyPath<CaptionSplitSettings, T>, _ key: String) -> Binding<T> {
        Binding(get: { split[keyPath: kp] }, set: { v in model.setSplit(key) { $0[keyPath: kp] = v } })
    }

    var body: some View {
        Card(title: "Divisão das legendas") {
            HStack {
                Text("Letras por linha").font(.subheadline)
                Spacer()
                Stepper(value: bind(\.maxChars, "chars"), in: 4...42) {
                    Text("\(split.maxChars)").font(.headline.monospacedDigit())
                }
                .fixedSize()
            }
            Slider(value: Binding(get: { Double(split.maxChars) },
                                  set: { v in model.setSplit("chars") { $0.maxChars = Int(v.rounded()) } }),
                   in: 4...42, step: 1)
            Picker("Linhas", selection: bind(\.maxLines, "lines")) {
                Text("1 linha").tag(1)
                Text("2 linhas").tag(2)
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 6) {
                Text("Exemplo").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                FlowChips(items: preview)
            }

            Toggle("Quebrar no ponto final", isOn: bind(\.breakOnSentence, "sentence"))
            Toggle("Quebrar na vírgula", isOn: bind(\.breakOnComma, "comma"))
            Toggle("Conjunção começa a próxima (e, mas, que…)", isOn: bind(\.conjunctionsStartNext, "conj"))
            Toggle("Juntar de, na, o… com a palavra seguinte", isOn: bind(\.keepShortWordsWithNext, "short"))
            ValueSlider(title: "Quebrar em pausa", value: Binding(
                get: { Float(split.pauseBreak) },
                set: { v in model.setSplit("pause") { $0.pauseBreak = Double(v) } }), range: 0...2, format: "%.1fs")
            Text("Uma palavra nunca é cortada: se não couber, vai inteira para a próxima legenda. Mudar aqui reorganiza tudo e mantém suas correções no texto.")
                .font(.caption).foregroundStyle(Theme.muted)
        }
    }
}

/// Pedaços lado a lado, quebrando linha quando precisa.
struct FlowChips: View {
    let items: [String]

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, s in
                Text(s)
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.accent.opacity(0.22)))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.accent.opacity(0.5)))
            }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing
            rowH = max(rowH, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, maxW), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

// MARK: - Animação

struct CaptionAnimateSection: View {
    @ObservedObject var model: EditorModel

    private var anim: CaptionAnimation { model.project.captions?.animation ?? CaptionAnimation() }

    private func bind<T>(_ kp: WritableKeyPath<CaptionAnimation, T>, _ key: String) -> Binding<T> {
        Binding(get: { anim[keyPath: kp] }, set: { v in model.setCaptionAnimation(key) { $0[keyPath: kp] = v } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Um toque aplica em todas as legendas do vídeo.")
                .font(.footnote).foregroundStyle(Theme.secondary)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(CaptionAnimPreset.allCases) { p in
                    presetCard(p)
                }
            }
            Card(title: "Ajuste fino") {
                Picker("Mostrar", selection: bind(\.reveal, "reveal")) {
                    ForEach(CaptionReveal.allCases) { Text($0.label).tag($0) }
                }
                Picker("Entrada da palavra", selection: bind(\.wordIn, "wordIn")) {
                    ForEach(CaptionWordIn.allCases) { Text($0.label).tag($0) }
                }
                ValueSlider(title: "Velocidade", value: Binding(
                    get: { Float(anim.wordDuration) },
                    set: { v in model.setCaptionAnimation("dur") { $0.wordDuration = Double(v) } }),
                    range: 0.05...0.8, format: "%.2fs")
                Picker("Destaque", selection: bind(\.highlight, "hl")) {
                    ForEach(CaptionHighlight.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Caixa atrás da palavra falada", isOn: bind(\.highlightBox, "box"))
                ValueSlider(title: "Aumentar falada", value: bind(\.highlightScale, "hlscale"), range: 1...1.4, format: "%.2fx")
                Picker("Entrada da frase", selection: bind(\.blockIn, "block")) {
                    ForEach(CaptionBlockIn.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Sumir suave no fim", isOn: bind(\.fadeOut, "fadeOut"))
            }
        }
    }

    private func presetCard(_ p: CaptionAnimPreset) -> some View {
        let on = anim.preset == p.rawValue
        return Button {
            Theme.haptic()
            model.applyCaptionAnimation(p)
            if model.clock.time < 0.01, let first = model.project.captions?.segments.first {
                model.seek(to: first.start)
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: p.icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(on ? .white : Theme.accent)
                Text(p.label).font(.subheadline.weight(.semibold))
                Text(p.detail).font(.caption2).foregroundStyle(on ? .white.opacity(0.85) : Theme.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            .padding(12)
            .foregroundStyle(.white)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(on ? Theme.accent : Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? Color.white.opacity(0.7) : .clear, lineWidth: 1.5))
        }
        .buttonStyle(PressableStyle())
    }
}

// MARK: - Estilo

struct CaptionStyleSection: View {
    @ObservedObject var model: EditorModel

    private var style: CaptionStyle { model.project.captions?.style ?? CaptionStyle() }

    private func bind<T>(_ kp: WritableKeyPath<CaptionStyle, T>, _ key: String) -> Binding<T> {
        Binding(get: { style[keyPath: kp] }, set: { v in model.setCaptionStyle(key) { $0[keyPath: kp] = v } })
    }

    private func colorBind(_ kp: WritableKeyPath<CaptionStyle, RGBA>, _ key: String) -> Binding<Color> {
        Binding(get: { style[keyPath: kp].color }, set: { v in model.setCaptionStyle(key) { $0[keyPath: kp] = RGBA(v) } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CaptionStylePreset.allCases) { p in stylePresetCard(p) }
                }
            }

            Card(title: "Posição") {
                HStack(spacing: 8) {
                    posButton("Topo", 0.16)
                    posButton("Meio", 0.5)
                    posButton("Base", 0.72)
                    posButton("Rodapé", 0.86)
                }
                ValueSlider(title: "Altura", value: bind(\.positionY, "posY"), range: 0.05...0.95, format: "%.2f")
            }

            Card(title: "Letra") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(FontCatalog.choices) { f in fontCard(f) }
                    }
                }
                ValueSlider(title: "Tamanho", value: bind(\.size, "size"), range: 24...180, format: "%.0f")
                ValueSlider(title: "Entre letras", value: bind(\.tracking, "tracking"), range: -100...300, format: "%.0f")
                ValueSlider(title: "Entre linhas", value: bind(\.lineSpacing, "lineSpacing"), range: 0.7...2, format: "%.2f")
                Toggle("TUDO MAIÚSCULO", isOn: bind(\.uppercase, "upper"))
            }

            Card(title: "Cores") {
                ColorPicker("Texto", selection: colorBind(\.textColor, "textColor"))
                ColorPicker("Destaque (palavra falada)", selection: colorBind(\.highlightColor, "hlColor"))
                ColorPicker("Contorno", selection: colorBind(\.strokeColor, "strokeColor"))
                ValueSlider(title: "Contorno", value: bind(\.strokeWidth, "stroke"), range: 0...24, format: "%.0f")
            }

            Card(title: "Fundo e sombra") {
                Toggle("Caixa atrás do texto", isOn: bind(\.boxEnabled, "boxOn"))
                if style.boxEnabled {
                    ColorPicker("Cor da caixa", selection: colorBind(\.boxColor, "boxColor"), supportsOpacity: true)
                }
                Toggle("Sombra", isOn: bind(\.shadowEnabled, "shadowOn"))
                if style.shadowEnabled {
                    ColorPicker("Cor da sombra", selection: colorBind(\.shadowColor, "shadowColor"), supportsOpacity: true)
                    ValueSlider(title: "Suavidade", value: bind(\.shadowBlur, "shadowBlur"), range: 0...40, format: "%.0f")
                    ValueSlider(title: "Distância", value: bind(\.shadowOffset, "shadowOffset"), range: 0...30, format: "%.0f")
                }
            }
        }
    }

    private func posButton(_ title: String, _ y: Float) -> some View {
        let on = abs(style.positionY - y) < 0.02
        return Button {
            Theme.haptic()
            model.setCaptionStyle("posY") { $0.positionY = y }
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(on ? Theme.accent : Theme.surface2))
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(.white)
    }

    private func stylePresetCard(_ p: CaptionStylePreset) -> some View {
        let s = p.style
        let on = style.preset == p.rawValue
        return Button {
            Theme.haptic()
            model.applyCaptionStyle(p)
        } label: {
            VStack(spacing: 6) {
                HStack(spacing: 3) {
                    Text(s.uppercase ? "OLÁ" : "Olá")
                        .foregroundStyle(s.textColor.color)
                    Text(s.uppercase ? "VOCÊ" : "você")
                        .foregroundStyle(s.highlightColor.color)
                }
                .font(Font(FontCatalog.font(named: s.fontName, size: 17)))
                .shadow(color: s.strokeWidth > 0 ? s.strokeColor.color : .clear, radius: 0.8)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(s.boxEnabled ? s.boxColor.color : .clear))
                .frame(width: 104, height: 44)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(white: 0.32)))
                Text(p.label).font(.caption2.weight(.semibold))
                    .foregroundStyle(on ? .white : Theme.secondary)
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(on ? Theme.accent.opacity(0.25) : Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? Theme.accent : .clear, lineWidth: 1.5))
        }
        .buttonStyle(PressableStyle())
    }

    private func fontCard(_ f: FontChoice) -> some View {
        let on = f.name == style.fontName
        return Button {
            Theme.haptic()
            model.setCaptionStyle("font") { $0.fontName = f.name }
        } label: {
            VStack(spacing: 4) {
                Text("Aa").font(Font(FontCatalog.font(named: f.name, size: 22))).frame(height: 28)
                Text(f.label).font(.system(size: 10)).lineLimit(1).frame(width: 76)
            }
            .foregroundStyle(on ? .white : Theme.secondary)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(on ? Theme.accent.opacity(0.25) : Theme.surface2))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? Theme.accent : .clear, lineWidth: 1.5))
        }
        .buttonStyle(PressableStyle())
    }
}

// MARK: - Lista

struct CaptionListSection: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        let segs = model.project.captions?.segments ?? []
        VStack(alignment: .leading, spacing: 8) {
            if segs.isEmpty {
                Text("Ainda não há legendas. Vá em Gerar.")
                    .font(.footnote).foregroundStyle(Theme.secondary)
            } else {
                Text("Toque no horário para ir até a legenda. Edite o texto direto aqui.")
                    .font(.footnote).foregroundStyle(Theme.secondary)
                LazyVStack(spacing: 6) {
                    ForEach(segs) { seg in
                        CaptionListRow(model: model, segment: seg, selected: seg.id == model.selectedCaptionID)
                    }
                }
            }
            Button {
                model.addCaption(text: "Nova legenda")
            } label: {
                Label("Adicionar legenda no cursor", systemImage: "plus")
                    .font(.subheadline.weight(.medium))
            }
            .padding(.top, 4)
        }
    }
}

struct CaptionListRow: View {
    @ObservedObject var model: EditorModel
    let segment: CaptionSegment
    let selected: Bool
    @State private var text = ""

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                model.pause()
                model.seek(to: segment.start)
                model.selectedCaptionID = segment.id
            } label: {
                Text(TransportControls.format(segment.start))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(selected ? .white : Theme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(selected ? Theme.accent : Theme.accent.opacity(0.15)))
            }
            .buttonStyle(PressableStyle())
            TextField("Texto", text: $text, axis: .vertical)
                .font(.subheadline)
                .lineLimit(1...3)
                .onSubmit { commit() }
                .onChange(of: text) { _, _ in commit() }
            Button {
                model.deleteCaption(segment.id)
            } label: {
                Image(systemName: "trash").font(.caption)
            }
            .foregroundStyle(Theme.danger.opacity(0.8))
            .padding(.top, 6)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? Theme.surface2 : Theme.surface))
        .onAppear { text = segment.text }
        .onChange(of: segment.text) { _, v in if v != text { text = v } }
    }

    private func commit() {
        let clean = text.replacingOccurrences(of: "\n", with: " ")
        if clean.trimmingCharacters(in: .whitespaces).isEmpty { return }
        if clean != segment.text { model.setCaptionText(clean, id: segment.id) }
    }
}

// MARK: - Bloco selecionado

/// Corrigir uma legenda: texto, tempo de cada palavra, início e fim, dividir, juntar e apagar.
struct CaptionSegmentPanel: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var clock: PlaybackClock
    @State private var text = ""
    @State private var pickedWord: UUID?

    var body: some View {
        if let seg = model.selectedCaption {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Texto da legenda", text: $text, axis: .vertical)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1...4)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface))
                    .onAppear { text = seg.text }
                    .onChange(of: seg.id) { _, _ in text = model.selectedCaption?.text ?? "" }
                    .onChange(of: text) { _, v in
                        let clean = v.replacingOccurrences(of: "\n", with: " ")
                        if !clean.trimmingCharacters(in: .whitespaces).isEmpty && clean != seg.text {
                            model.setCaptionText(clean, id: seg.id)
                        }
                    }

                Card(title: "Sincronia das palavras") {
                    Text("Toque numa palavra para ouvir a partir dela. Para corrigir, escolha a palavra, pare o vídeo no momento certo e toque em \"Começa aqui\".")
                        .font(.caption).foregroundStyle(Theme.secondary)
                    FlowLayout(spacing: 6) {
                        ForEach(seg.words) { w in
                            let isNow = clock.time >= w.start && clock.time < max(w.end, w.start + 0.05)
                            let picked = pickedWord == w.id
                            Button {
                                Theme.haptic()
                                pickedWord = w.id
                                model.pause()
                                model.seek(to: w.start)
                            } label: {
                                VStack(spacing: 2) {
                                    Text(w.text).font(.system(size: 14, weight: .semibold))
                                    Text(String(format: "%.2f", w.start)).font(.system(size: 9).monospacedDigit())
                                        .foregroundStyle(Theme.muted)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(picked ? Theme.accent : (isNow ? Theme.accent.opacity(0.3) : Theme.surface2)))
                            }
                            .buttonStyle(PressableStyle())
                            .foregroundStyle(.white)
                        }
                    }
                    Button {
                        if let w = pickedWord {
                            Theme.haptic(.medium)
                            model.setWordStartToPlayhead(segment: seg.id, word: w)
                        }
                    } label: {
                        Label("Começa aqui (no cursor)", systemImage: "arrow.right.to.line")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(pickedWord == nil)
                }

                Card(title: "Tempo na tela") {
                    timingRow("Início", value: seg.start,
                              minus: { model.setCaptionTiming(seg.id, start: seg.start - model.frameDuration) },
                              plus: { model.setCaptionTiming(seg.id, start: seg.start + model.frameDuration) },
                              here: { model.setCaptionTiming(seg.id, start: model.currentTime) })
                    timingRow("Fim", value: seg.end,
                              minus: { model.setCaptionTiming(seg.id, end: seg.end - model.frameDuration) },
                              plus: { model.setCaptionTiming(seg.id, end: seg.end + model.frameDuration) },
                              here: { model.setCaptionTiming(seg.id, end: model.currentTime) })
                }

                HStack(spacing: 8) {
                    action("Anterior", "chevron.left") { model.jumpToCaption(forward: false) }
                    action("Dividir", "scissors") { model.splitCaptionAtPlayhead() }
                    action("Juntar", "arrow.merge") { model.mergeCaptionWithNext() }
                    action("Próxima", "chevron.right") { model.jumpToCaption(forward: true) }
                }
                Button(role: .destructive) { model.deleteCaption(seg.id) } label: {
                    Label("Apagar esta legenda", systemImage: "trash").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(Theme.danger)
            }
        } else {
            Text("Toque numa legenda na timeline.")
                .font(.footnote).foregroundStyle(Theme.secondary)
        }
    }

    private func timingRow(_ title: String, value: Double, minus: @escaping () -> Void,
                           plus: @escaping () -> Void, here: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.subheadline).frame(width: 50, alignment: .leading)
            Text(TransportControls.format(value)).font(.subheadline.monospacedDigit())
            Spacer()
            Button(action: minus) { Image(systemName: "minus") }.buttonStyle(.bordered).controlSize(.small)
            Button(action: plus) { Image(systemName: "plus") }.buttonStyle(.bordered).controlSize(.small)
            Button("No cursor", action: here).buttonStyle(.bordered).controlSize(.small)
        }
    }

    private func action(_ title: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        Button {
            Theme.haptic()
            run()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold))
                Text(title).font(.caption2.weight(.medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface))
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(.white)
    }
}
