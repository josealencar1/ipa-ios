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
                .frame(width: 84, alignment: .leading)
            Slider(value: Binding(get: { min(max(value, range.lowerBound), range.upperBound) },
                                  set: { value = $0 }),
                   in: range)
            Text(String(format: format, value))
                .font(.caption.monospacedDigit())
                .frame(width: 56, alignment: .trailing)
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

    static let swatches: [RGBA] = [
        RGBA(r: 1, g: 1, b: 1, a: 1), RGBA(r: 0.05, g: 0.05, b: 0.05, a: 1),
        RGBA(r: 1, g: 0.84, b: 0.2, a: 1), RGBA(r: 1, g: 0.45, b: 0.1, a: 1),
        RGBA(r: 0.95, g: 0.15, b: 0.2, a: 1), RGBA(r: 1, g: 0.3, b: 0.7, a: 1),
        RGBA(r: 0.2, g: 0.85, b: 1, a: 1), RGBA(r: 0.3, g: 1, b: 0.4, a: 1),
    ]
}

struct NoSelection: View {
    var body: some View {
        Text("Selecione uma camada na Timeline.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.top, 20)
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption.weight(.bold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
    }
}

// MARK: - Linha de propriedade animável (cronômetro, keyframe, valor no tempo atual)

struct PropRow: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var clock: PlaybackClock
    let layerID: UUID
    let desc: PropDescriptor
    @State private var linked = true

    var body: some View {
        if let layer = model.layer(layerID) {
            let t = model.snap(clock.time)
            let track = desc.track(in: layer)
            let keyHere = model.hasKey(layer, desc, at: t)
            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    Button { model.toggleStopwatch(layerID, desc.id) } label: {
                        Image(systemName: track.isAnimated ? "stopwatch.fill" : "stopwatch")
                            .foregroundStyle(track.isAnimated ? Color.accentColor : Color.secondary)
                    }
                    Text(desc.label).font(.subheadline.weight(.semibold))
                    if isScale {
                        Button { linked.toggle() } label: {
                            Image(systemName: linked ? "link" : "link.badge.plus")
                                .font(.caption)
                        }
                    }
                    Spacer()
                    if track.isAnimated {
                        Button { model.jumpToKey(forward: false, layerID: layerID, propID: desc.id) } label: {
                            Image(systemName: "chevron.left")
                        }
                        Button { model.toggleKey(layerID, desc.id) } label: {
                            Image(systemName: keyHere ? "diamond.fill" : "diamond")
                                .foregroundStyle(keyHere ? Color.yellow : Color.primary)
                        }
                        Button { model.jumpToKey(forward: true, layerID: layerID, propID: desc.id) } label: {
                            Image(systemName: "chevron.right")
                        }
                    }
                }
                .buttonStyle(.borderless)
                editor(layer: layer, t: t)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
        }
    }

    private var isScale: Bool { desc.id.hasSuffix("scale") }

    @ViewBuilder
    private func editor(layer: Layer, t: Double) -> some View {
        switch desc.access {
        case .float(let kp, let range, let fmt):
            ValueSlider(title: "", value: Binding(
                get: { layer[keyPath: kp].value(at: t) },
                set: { model.setValue(layerID, kp, $0, key: desc.id) }
            ), range: range, format: fmt)
        case .vec3(let kp, let range, let fmt):
            let v = layer[keyPath: kp].value(at: t)
            let axes = ["X", "Y", "Z"]
            ForEach(0..<3, id: \.self) { i in
                ValueSlider(title: axes[i], value: Binding(
                    get: { v[i] },
                    set: { nv in
                        var out = v
                        if isScale && linked {
                            let ratio = v[i] != 0 ? nv / v[i] : 1
                            out = v[i] != 0 ? v * ratio : SIMD3<Float>(repeating: nv)
                        } else {
                            out[i] = nv
                        }
                        model.setValue(layerID, kp, out, key: desc.id)
                    }
                ), range: range, format: fmt)
            }
        case .color(let kp):
            let c = layer[keyPath: kp].value(at: t)
            HStack(spacing: 8) {
                ForEach(0..<RGBA.swatches.count, id: \.self) { i in
                    Circle()
                        .fill(RGBA.swatches[i].color)
                        .frame(width: 24, height: 24)
                        .overlay(Circle().stroke(Color.white.opacity(0.5), lineWidth: 1))
                        .onTapGesture { model.setValue(layerID, kp, RGBA.swatches[i], key: desc.id + "-sw") }
                }
                ColorPicker("", selection: Binding(
                    get: { c.color },
                    set: { model.setValue(layerID, kp, RGBA($0), key: desc.id) }
                ), supportsOpacity: false)
                .labelsHidden()
            }
        }
    }
}

// MARK: - Propriedades (Transformar + Aparência + wiggle)

struct PropertiesPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        if let layer = model.selectedLayer {
            VStack(spacing: 8) {
                Text("Cronômetro ligado = mudar o valor grava keyframe no tempo atual (igual ao After Effects). Arraste no vídeo para mover, pinça para escalar, gire com 2 dedos.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                let descs = PropertyRegistry.descriptors(for: layer).filter { $0.group == "Transformar" || $0.group == "Aparência" }
                ForEach(descs) { d in
                    PropRow(model: model, clock: model.clock, layerID: layer.id, desc: d)
                }
                HStack {
                    Button("Centralizar") {
                        let p = layer.transform.position.value(at: model.keyTime)
                        model.setValue(layer.id, \Layer.transform.position, SIMD3<Float>(0, 0, p.z), key: "center")
                    }
                    Button("Zerar giro") {
                        model.setValue(layer.id, \Layer.transform.rotation, SIMD3<Float>(repeating: 0), key: "resetRot")
                    }
                    Button("Escala 100%") {
                        model.setValue(layer.id, \Layer.transform.scale, SIMD3<Float>(repeating: 100), key: "resetScale")
                    }
                }
                .buttonStyle(.bordered)
                .font(.caption)

                SectionTitle(text: "TREMER (wiggle)")
                ValueSlider(title: "Intensidade", value: model.binding(\.transform.wiggleAmount, default: 0, key: "wiggleA"), range: 0...0.5, format: "%.3f")
                ValueSlider(title: "Frequência", value: model.binding(\.transform.wiggleFrequency, default: 2, key: "wiggleF"), range: 0.1...12, format: "%.1f/s")
                Stepper("Semente \(layer.transform.wiggleSeed)", value: model.binding(\.transform.wiggleSeed, default: 1, key: "wiggleS"), in: 1...999)
                    .font(.caption)

                EffectsSection(model: model, layer: layer)
            }
        } else {
            NoSelection()
        }
    }
}

// MARK: - Efeitos (desfoque, sombra, brilho, desfoque de movimento)

struct EffectsSection: View {
    @ObservedObject var model: EditorModel
    let layer: Layer

    var body: some View {
        let fx = layer.effects
        VStack(spacing: 8) {
            SectionTitle(text: "EFEITOS")
            Text("Tamanhos em px de um vídeo 1080p (o export em 4K fica igual). Com o cronômetro ligado, os efeitos também viram keyframes na Timeline.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Button("Neon") {
                    model.updateSelected("fxNeon") { l in
                        l.text.material = .neon
                        l.effects.glow.enabled = true
                        l.effects.glow.useLayerColor = true
                        l.effects.glow.radius.setValue(36, at: model.keyTime)
                        l.effects.glow.intensity.setValue(160, at: model.keyTime)
                    }
                }
                Button("Sombra suave") {
                    model.updateSelected("fxSoftShadow") { l in
                        l.effects.shadow.enabled = true
                        l.effects.shadow.softness.setValue(24, at: model.keyTime)
                        l.effects.shadow.distance.setValue(18, at: model.keyTime)
                        l.effects.shadow.opacity.setValue(55, at: model.keyTime)
                    }
                }
                Button("Sem efeitos") {
                    model.updateSelected("fxClear") { $0.effects = LayerEffects() }
                }
            }
            .buttonStyle(.bordered)
            .font(.caption)

            Toggle("Desfoque", isOn: model.binding(\.effects.blur.enabled, default: false, key: "fxBlurOn"))
            Toggle("Sombra projetada", isOn: model.binding(\.effects.shadow.enabled, default: false, key: "fxShadowOn"))
            Toggle("Brilho (glow)", isOn: model.binding(\.effects.glow.enabled, default: false, key: "fxGlowOn"))
            if fx.glow.enabled {
                Toggle("Brilho com as cores do texto", isOn: model.binding(\.effects.glow.useLayerColor, default: true, key: "fxGlowColorMode"))
                    .font(.caption)
            }
            Toggle("Desfoque de movimento", isOn: model.binding(\.effects.motionBlur.enabled, default: false, key: "fxMotionOn"))
            if fx.motionBlur.enabled {
                ValueSlider(title: "Obturador", value: model.binding(\.effects.motionBlur.shutterAngle, default: 180, key: "fxShutter"),
                            range: 0...720, format: "%.0f°")
                Stepper("Amostras por quadro: \(fx.motionBlur.samples)",
                        value: model.binding(\.effects.motionBlur.samples, default: 8, key: "fxSamples"), in: 2...32)
                    .font(.caption)
                Text("Desfoca o que se move: animação do texto e também a câmera rastreada. Mais amostras = mais suave e mais lento.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if fx.needsOffscreen {
                Text("Camadas com efeito são desenhadas por cima das camadas sem efeito.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            let descs = PropertyRegistry.descriptors(for: layer).filter { $0.group == "Efeitos" }
            ForEach(descs) { d in
                PropRow(model: model, clock: model.clock, layerID: layer.id, desc: d)
            }
        }
        .font(.callout)
    }
}

// MARK: - Texto (forma das letras, material, tempo na tela)

struct TextPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        if let layer = model.selectedLayer {
            VStack(spacing: 10) {
                TextField("Nome da camada", text: model.binding(\.name, default: "", key: "name"))
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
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
                ValueSlider(title: "Entre letras", value: model.binding(\.text.tracking, default: 0, key: "tracking"), range: -200...800, format: "%.0f")
                ValueSlider(title: "Entre linhas", value: model.binding(\.text.lineSpacing, default: 1, key: "lineSpacing"), range: 0.5...3)

                SectionTitle(text: "MATERIAL")
                Picker("Material", selection: model.binding(\.text.material, default: .matte, key: "material")) {
                    ForEach(SurfaceMaterial.allCases) { m in Text(m.label).tag(m) }
                }
                .pickerStyle(.segmented)

                TimingSection(model: model)
            }
        } else {
            NoSelection()
        }
    }
}

struct TimingSection: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        let duration = Float(max(model.duration, 0.01))
        VStack(spacing: 6) {
            SectionTitle(text: "TEMPO NA TELA (entrada / saída)")
            ValueSlider(title: "Entra em", value: Binding(
                get: { Float(model.selectedLayer?.startTime ?? 0) },
                set: { v in if let l = model.selectedLayer { model.trimIn(l, to: Double(v)) } }
            ), range: 0...duration, format: "%.2fs")
            ValueSlider(title: "Sai em", value: Binding(
                get: { Float(model.selectedLayer?.outPoint(duration: model.duration) ?? Double(duration)) },
                set: { v in if let l = model.selectedLayer { model.trimOut(l, to: Double(v)) } }
            ), range: 0...duration, format: "%.2fs")
            HStack {
                Button("Entrada no cursor") { model.setInPointToPlayhead() }
                Button("Saída no cursor") { model.setOutPointToPlayhead() }
            }
            .buttonStyle(.bordered)
            .font(.caption)
        }
    }
}

// MARK: - Animar (presets de entrada/saída/ênfase + animadores de texto)

struct AnimatePanel: View {
    @ObservedObject var model: EditorModel
    @State private var presetDuration: Float = 0.8

    var body: some View {
        if let layer = model.selectedLayer {
            VStack(spacing: 8) {
                SectionTitle(text: "PRESETS (viram keyframes editáveis na Timeline)")
                ValueSlider(title: "Duração", value: $presetDuration, range: 0.1...4, format: "%.1fs")
                presetGrid(.entrance, title: "Entrada (começa na entrada da camada)")
                presetGrid(.exit, title: "Saída (termina na saída da camada)")
                presetGrid(.emphasis, title: "Ênfase (começa no cursor)")

                SectionTitle(text: "ANIMADORES DE TEXTO")
                Menu {
                    ForEach(AnimatorTemplate.allCases) { t in
                        Button(t.label) { model.addAnimator(t) }
                    }
                } label: {
                    Label("Adicionar animador", systemImage: "plus.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                ForEach(layer.animators) { a in
                    AnimatorCard(model: model, layer: layer, animator: a)
                }
            }
        } else {
            NoSelection()
        }
    }

    private func presetGrid(_ kind: PresetKind, title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 6)], spacing: 6) {
                ForEach(AnimationPreset.allCases.filter { $0.kind == kind }) { p in
                    Button {
                        model.applyPreset(p, duration: Double(presetDuration))
                    } label: {
                        Label(p.label, systemImage: p.icon)
                            .font(.caption)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }
}

struct AnimatorCard: View {
    @ObservedObject var model: EditorModel
    let layer: Layer
    let animator: TextAnimator
    @State private var open = true

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button { open.toggle() } label: {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                }
                TextField("Nome", text: Binding(
                    get: { animator.name },
                    set: { v in model.updateAnimator(animator.id, key: "name") { $0.name = v } }
                ))
                .font(.subheadline.weight(.semibold))
                Toggle("", isOn: Binding(
                    get: { animator.enabled },
                    set: { v in model.updateAnimator(animator.id, key: nil) { $0.enabled = v } }
                ))
                .labelsHidden()
                Button(role: .destructive) { model.removeAnimator(animator.id) } label: { Image(systemName: "trash") }
            }
            .buttonStyle(.borderless)

            if open {
                HStack {
                    Picker("Baseado em", selection: Binding(
                        get: { animator.unit },
                        set: { v in model.updateAnimator(animator.id, key: nil) { $0.unit = v } }
                    )) {
                        ForEach(AnimatorUnit.allCases) { u in Text(u.label).tag(u) }
                    }
                    .pickerStyle(.segmented)
                }
                HStack {
                    Text("Forma").font(.caption)
                    Picker("Forma", selection: Binding(
                        get: { animator.shape },
                        set: { v in model.updateAnimator(animator.id, key: nil) { $0.shape = v } }
                    )) {
                        ForEach(SelectorShape.allCases) { s in Text(s.label).tag(s) }
                    }
                    Spacer()
                }
                ValueSlider(title: "Suavidade", value: Binding(
                    get: { animator.smoothness },
                    set: { v in model.updateAnimator(animator.id, key: "smooth") { $0.smoothness = v } }
                ), range: 0...100, format: "%.0f%%")
                HStack {
                    Toggle("Ordem aleatória", isOn: Binding(
                        get: { animator.randomize },
                        set: { v in model.updateAnimator(animator.id, key: nil) { $0.randomize = v } }
                    ))
                    .font(.caption)
                    if animator.randomize {
                        Stepper("\(animator.seed)", value: Binding(
                            get: { animator.seed },
                            set: { v in model.updateAnimator(animator.id, key: "seed") { $0.seed = v } }
                        ), in: 1...999)
                        .font(.caption)
                        .frame(width: 130)
                    }
                }
                Toggle("Mudar cor", isOn: Binding(
                    get: { animator.useFillColor },
                    set: { v in model.updateAnimator(animator.id, key: nil) { $0.useFillColor = v } }
                ))
                .font(.caption)

                let prefix = animator.id.uuidString
                let descs = PropertyRegistry.descriptors(for: layer).filter { $0.id.hasPrefix(prefix) }
                ForEach(descs) { d in
                    PropRow(model: model, clock: model.clock, layerID: layer.id, desc: d)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.15)))
    }
}
