import SwiftUI
import RealityKit
import ARKit
import ReplayKit
import Combine

final class ARController: NSObject, ObservableObject, UIGestureRecognizerDelegate, RPPreviewViewControllerDelegate {

    // MARK: - Opções

    static let fonts: [(String, String)] = [
        ("Padrão", "system"),
        ("Impact", "Impact"),
        ("Futura", "Futura-CondensedExtraBold"),
        ("Avenir", "Avenir-Black"),
        ("Georgia", "Georgia-Bold"),
        ("Didot", "Didot-Bold"),
        ("Marker", "MarkerFelt-Wide"),
        ("Máquina", "AmericanTypewriter-Bold"),
        ("Cursiva", "SnellRoundhand-Black")
    ]

    static func makeFont(_ index: Int, size: CGFloat) -> UIFont {
        let name = fonts[min(max(index, 0), fonts.count - 1)].1
        if name != "system", let f = UIFont(name: name, size: size) { return f }
        return UIFont.systemFont(ofSize: size, weight: .heavy)
    }

    // MARK: - Estado

    let arView: ARView
    private let worldAnchor = AnchorEntity(world: SIMD3<Float>(0, 0, 0))
    private var items: [TextItem] = []
    private var selected: TextItem?
    private var dragging: TextItem?
    private var syncing = false
    private var time: Float = 0
    private var updateSub: Cancellable?

    @Published var hasSelection = false
    @Published var isRecording = false
    @Published var toast: String?

    @Published var text = "SEU TEXTO" {
        didSet { if !syncing { edit { $0.text = self.text } } }
    }
    @Published var color = Color.white {
        didSet { if !syncing { edit { $0.color = UIColor(self.color) } } }
    }
    @Published var depth: Float = 0.02 {
        didSet { if !syncing { edit { $0.depth = self.depth } } }
    }
    @Published var fontIndex = 0 {
        didSet { if !syncing { edit { $0.fontIndex = self.fontIndex } } }
    }
    @Published var materialIndex = 0 {
        didSet { if !syncing { edit { $0.materialIndex = self.materialIndex } } }
    }
    @Published var animIndex = 0 {
        didSet { if !syncing { edit({ $0.animIndex = self.animIndex }, rebuild: false) } }
    }
    @Published var scaleValue: Float = 1 {
        didSet { if !syncing { edit({ $0.scale = self.scaleValue }, rebuild: false) } }
    }
    @Published var yawDegrees: Float = 0 {
        didSet { if !syncing { edit({ $0.yaw = self.yawDegrees * .pi / 180 }, rebuild: false) } }
    }

    // MARK: - Início

    override init() {
        arView = ARView(frame: .zero)
        super.init()

        arView.automaticallyConfigureSession = false
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        config.environmentTexturing = .automatic
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            // iPhones com LiDAR: malha do ambiente + oclusão (texto some atrás de objetos)
            config.sceneReconstruction = .mesh
            arView.environment.sceneUnderstanding.options.insert(.occlusion)
        }
        arView.session.run(config)
        arView.scene.addAnchor(worldAnchor)

        let coaching = ARCoachingOverlayView()
        coaching.session = arView.session
        coaching.goal = .anyPlane
        coaching.activatesAutomatically = true
        coaching.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        arView.addSubview(coaching)

        setupGestures()

        updateSub = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            self?.tick(Float(event.deltaTime))
        }
    }

    // MARK: - Ações da interface

    func addText() {
        let center = CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
        guard let m = placementMatrix(at: center) else {
            show("Não achei superfície. Aponte pra uma parede ou chão e mexa o celular devagar.", seconds: 3)
            return
        }
        let item = TextItem()
        item.text = "SEU TEXTO"
        item.color = UIColor(color)
        item.depth = depth
        item.fontIndex = fontIndex
        item.materialIndex = materialIndex
        item.animIndex = animIndex
        worldAnchor.addChild(item.pivot)
        item.pivot.setTransformMatrix(m, relativeTo: nil)
        items.append(item)
        refresh(item)
        select(item)
        pop(item)
    }

    func playPop() {
        if let s = selected { pop(s) }
    }

    func duplicateSelected() {
        guard let s = selected else { return }
        let item = TextItem()
        item.text = s.text
        item.color = s.color
        item.depth = s.depth
        item.fontIndex = s.fontIndex
        item.materialIndex = s.materialIndex
        item.animIndex = s.animIndex
        item.yaw = s.yaw
        item.scale = s.scale
        worldAnchor.addChild(item.pivot)
        item.pivot.setTransformMatrix(s.pivot.transformMatrix(relativeTo: nil), relativeTo: nil)
        let offset = s.textSize.y * s.scale + 0.03
        item.pivot.setPosition(SIMD3<Float>(0, -offset, 0), relativeTo: s.pivot)
        items.append(item)
        refresh(item)
        select(item)
        pop(item)
    }

    func deleteSelected() {
        guard let s = selected else { return }
        s.pivot.removeFromParent()
        items.removeAll { $0 === s }
        select(nil)
    }

    func deselect() { select(nil) }

    func toggleRecording() {
        if isRecording { stopRecording(); return }
        let rec = RPScreenRecorder.shared()
        guard rec.isAvailable else {
            show("Gravação de tela indisponível neste aparelho.")
            return
        }
        select(nil)
        show("Gravando em 3s. Pra parar: toque 2x com 2 dedos na tela.", seconds: 3)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.toast = nil
            rec.startRecording { error in
                DispatchQueue.main.async {
                    if let error = error {
                        self?.show("Não consegui gravar: \(error.localizedDescription)", seconds: 4)
                    } else {
                        self?.isRecording = true
                    }
                }
            }
        }
    }

    private func stopRecording() {
        RPScreenRecorder.shared().stopRecording { [weak self] preview, error in
            DispatchQueue.main.async {
                self?.isRecording = false
                guard let self = self, let preview = preview else { return }
                preview.previewControllerDelegate = self
                preview.modalPresentationStyle = .fullScreen
                Self.topViewController()?.present(preview, animated: true)
            }
        }
    }

    func previewControllerDidFinish(_ previewController: RPPreviewViewController) {
        previewController.dismiss(animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var vc = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
        while let presented = vc?.presentedViewController { vc = presented }
        return vc
    }

    func show(_ message: String, seconds: Double = 2.5) {
        toast = message
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            if self?.toast == message { self?.toast = nil }
        }
    }

    // MARK: - Seleção e edição

    private func select(_ item: TextItem?) {
        selected?.frame.isEnabled = false
        selected = item
        item?.frame.isEnabled = true
        syncing = true
        if let item = item {
            text = item.text
            color = Color(item.color)
            depth = item.depth
            fontIndex = item.fontIndex
            materialIndex = item.materialIndex
            animIndex = item.animIndex
            scaleValue = item.scale
            yawDegrees = item.yaw * 180 / .pi
        }
        syncing = false
        hasSelection = item != nil
    }

    private func edit(_ change: (TextItem) -> Void, rebuild: Bool = true) {
        guard let item = selected else { return }
        change(item)
        if rebuild { refresh(item) } else { applyTransforms(item) }
    }

    private func applyTransforms(_ item: TextItem) {
        item.root.orientation = simd_quatf(angle: item.yaw, axis: SIMD3<Float>(0, 0, 1))
        item.root.scale = SIMD3<Float>(repeating: item.scale)
    }

    /// Recria a malha 3D do texto com as configurações atuais.
    private func refresh(_ item: TextItem) {
        let font = Self.makeFont(item.fontIndex, size: 0.1)
        let content = item.text.isEmpty ? "•" : item.text
        let mesh = MeshResource.generateText(
            content,
            extrusionDepth: item.depth,
            font: font,
            containerFrame: .zero,
            alignment: .center,
            lineBreakMode: .byWordWrapping
        )
        item.model.model = ModelComponent(mesh: mesh, materials: [material(for: item)])
        let b = mesh.bounds
        item.textSize = b.extents
        // centraliza o texto e encosta a parte de trás na parede
        item.model.position = SIMD3<Float>(-b.center.x, -b.center.y, -b.min.z + 0.003)
        item.model.generateCollisionShapes(recursive: false)
        applyTransforms(item)
        updateFrame(item)
    }

    private func material(for item: TextItem) -> RealityKit.Material {
        let c = item.color
        switch item.materialIndex {
        case 1: return SimpleMaterial(color: c, roughness: 0.15, isMetallic: true)
        case 2: return UnlitMaterial(color: c)
        default: return SimpleMaterial(color: c, roughness: 0.6, isMetallic: false)
        }
    }

    /// Moldura branca que aparece em volta do texto selecionado.
    private func updateFrame(_ item: TextItem) {
        item.frame.children.removeAll()
        let pad: Float = 0.02
        let t: Float = 0.003
        let w = item.textSize.x + pad * 2
        let h = item.textSize.y + pad * 2
        let z = item.depth / 2 + 0.003
        let mat = UnlitMaterial(color: .white)
        func bar(_ size: SIMD3<Float>, _ pos: SIMD3<Float>) {
            let e = ModelEntity(mesh: .generateBox(size: size), materials: [mat])
            e.position = pos
            item.frame.addChild(e)
        }
        bar(SIMD3<Float>(w, t, t), SIMD3<Float>(0, h / 2, z))
        bar(SIMD3<Float>(w, t, t), SIMD3<Float>(0, -h / 2, z))
        bar(SIMD3<Float>(t, h, t), SIMD3<Float>(-w / 2, 0, z))
        bar(SIMD3<Float>(t, h, t), SIMD3<Float>(w / 2, 0, z))
    }

    private func pop(_ item: TextItem) {
        item.root.scale = SIMD3<Float>(repeating: 0.001)
        var t = item.root.transform
        t.scale = SIMD3<Float>(repeating: item.scale)
        item.root.move(to: t, relativeTo: item.root.parent, duration: 0.6, timingFunction: .easeOut)
    }

    private func tick(_ dt: Float) {
        time += dt
        for it in items {
            var t = Transform()
            switch it.animIndex {
            case 1: // flutuar
                t.translation = SIMD3<Float>(0, 0.015 * sin(time * 2.2), 0)
            case 2: // girar
                t.rotation = simd_quatf(angle: time * 1.4, axis: SIMD3<Float>(0, 1, 0))
            default:
                break
            }
            it.animNode.transform = t
        }
    }

    // MARK: - Posicionamento no mundo real

    private func placementMatrix(at point: CGPoint) -> simd_float4x4? {
        let exact = arView.raycast(from: point, allowing: .existingPlaneGeometry, alignment: .any).first
        let hit = exact ?? arView.raycast(from: point, allowing: .estimatedPlane, alignment: .any).first
        guard let result = hit else { return nil }
        return orientedMatrix(from: result.worldTransform)
    }

    private func v3(_ c: SIMD4<Float>) -> SIMD3<Float> { SIMD3<Float>(c.x, c.y, c.z) }
    private func v4(_ v: SIMD3<Float>, _ w: Float) -> SIMD4<Float> { SIMD4<Float>(v.x, v.y, v.z, w) }

    /// Monta uma orientação em que o texto fica de frente pra você:
    /// +Z = normal da superfície, +Y = "pra cima" (parede) ou "pra frente" (chão).
    private func orientedMatrix(from t: simd_float4x4) -> simd_float4x4 {
        let pos = v3(t.columns.3)
        var n = simd_normalize(v3(t.columns.1))
        let camMatrix = arView.cameraTransform.matrix
        let camPos = v3(camMatrix.columns.3)
        if simd_dot(n, camPos - pos) < 0 { n = -n }

        var up: SIMD3<Float>
        if abs(n.y) < 0.7 {
            up = SIMD3<Float>(0, 1, 0)                 // parede: texto em pé
        } else {
            up = -v3(camMatrix.columns.2)              // chão/teto: topo do texto aponta pra frente
        }
        var y = up - n * simd_dot(up, n)
        if simd_length(y) < 0.001 {
            let camUp = v3(camMatrix.columns.1)
            y = camUp - n * simd_dot(camUp, n)
        }
        y = simd_normalize(y)
        let x = simd_normalize(simd_cross(y, n))
        return simd_float4x4(columns: (v4(x, 0), v4(y, 0), v4(n, 0), v4(pos, 1)))
    }

    // MARK: - Gestos

    private func setupGestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        let rotate = UIRotationGestureRecognizer(target: self, action: #selector(handleRotate(_:)))
        let stop = UITapGestureRecognizer(target: self, action: #selector(handleStopTap(_:)))
        stop.numberOfTouchesRequired = 2
        stop.numberOfTapsRequired = 2
        for g in [tap, pan, pinch, rotate, stop] as [UIGestureRecognizer] {
            g.delegate = self
            arView.addGestureRecognizer(g)
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    private func item(for entity: Entity) -> TextItem? {
        var current: Entity? = entity
        while let c = current {
            if let found = items.first(where: { $0.model === c }) { return found }
            current = c.parent
        }
        return nil
    }

    @objc private func handleTap(_ g: UITapGestureRecognizer) {
        guard !isRecording else { return }
        let p = g.location(in: arView)
        if let e = arView.entity(at: p), let it = item(for: e) {
            select(it)
        } else {
            select(nil)
        }
    }

    @objc private func handlePan(_ g: UIPanGestureRecognizer) {
        guard !isRecording else { return }
        let p = g.location(in: arView)
        switch g.state {
        case .began:
            if let e = arView.entity(at: p), let it = item(for: e) {
                select(it)
                dragging = it
            } else {
                dragging = nil
            }
        case .changed:
            guard let it = dragging, let m = placementMatrix(at: p) else { return }
            it.pivot.setTransformMatrix(m, relativeTo: nil)
        default:
            dragging = nil
        }
    }

    @objc private func handlePinch(_ g: UIPinchGestureRecognizer) {
        guard let it = selected, g.state == .changed else { return }
        it.scale = min(max(it.scale * Float(g.scale), 0.2), 6)
        g.scale = 1
        applyTransforms(it)
        syncing = true
        scaleValue = it.scale
        syncing = false
    }

    @objc private func handleRotate(_ g: UIRotationGestureRecognizer) {
        guard let it = selected, g.state == .changed else { return }
        it.yaw -= Float(g.rotation)
        g.rotation = 0
        applyTransforms(it)
        var deg = it.yaw * 180 / .pi
        deg = (deg + 180).truncatingRemainder(dividingBy: 360)
        if deg < 0 { deg += 360 }
        deg -= 180
        syncing = true
        yawDegrees = deg
        syncing = false
    }

    @objc private func handleStopTap(_ g: UITapGestureRecognizer) {
        if isRecording { stopRecording() }
    }
}
