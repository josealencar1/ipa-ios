import SwiftUI
import RealityKit

struct ARViewContainer: UIViewRepresentable {
    let controller: ARController
    func makeUIView(context: Context) -> ARView { controller.arView }
    func updateUIView(_ uiView: ARView, context: Context) {}
}

struct ContentView: View {
    @StateObject private var c = ARController()

    private let swatches: [Color] = [.white, .yellow, .orange, .red, .pink, .cyan, .green, .black]

    var body: some View {
        ZStack {
            ARViewContainer(controller: c)
                .ignoresSafeArea()

            if !c.isRecording {
                VStack(spacing: 10) {
                    topBar
                    Spacer()
                    if let t = c.toast {
                        Text(t)
                            .font(.footnote.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.black.opacity(0.7), in: Capsule())
                            .padding(.horizontal)
                    }
                    if c.hasSelection { editor } else { hint }
                }
            }
        }
    }

    private var topBar: some View {
        HStack {
            Button { c.addText() } label: {
                Label("Texto", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)

            Spacer()

            Button { c.toggleRecording() } label: {
                Label("Gravar", systemImage: "record.circle")
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
        }
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private var hint: some View {
        Text("Aponte pra uma parede, toque em + Texto. Toque num texto pra editar.")
            .font(.footnote)
            .multilineTextAlignment(.center)
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal)
            .padding(.bottom, 8)
    }

    private var editor: some View {
        VStack(spacing: 10) {
            TextField("Digite o texto", text: $c.text, axis: .vertical)
                .lineLimit(1...3)
                .textFieldStyle(.roundedBorder)

            HStack {
                Menu {
                    ForEach(0..<ARController.fonts.count, id: \.self) { i in
                        Button(ARController.fonts[i].0) { c.fontIndex = i }
                    }
                } label: {
                    Label(ARController.fonts[c.fontIndex].0, systemImage: "textformat")
                }
                Spacer()
                ForEach(0..<swatches.count, id: \.self) { i in
                    Circle()
                        .fill(swatches[i])
                        .frame(width: 24, height: 24)
                        .overlay(Circle().stroke(.white.opacity(0.6), lineWidth: 1))
                        .onTapGesture { c.color = swatches[i] }
                }
                ColorPicker("", selection: $c.color)
                    .labelsHidden()
            }

            Picker("Material", selection: $c.materialIndex) {
                Text("Fosco").tag(0)
                Text("Metal").tag(1)
                Text("Brilho").tag(2)
            }
            .pickerStyle(.segmented)

            Picker("Animação", selection: $c.animIndex) {
                Text("Parado").tag(0)
                Text("Flutuar").tag(1)
                Text("Girar").tag(2)
            }
            .pickerStyle(.segmented)

            sliderRow("Tamanho", $c.scaleValue, 0.2...6)
            sliderRow("Profundidade", $c.depth, 0.002...0.1)
            sliderRow("Giro", $c.yawDegrees, -180...180)

            HStack {
                Button("Surgir") { c.playPop() }
                Button("Duplicar") { c.duplicateSelected() }
                Button("Apagar", role: .destructive) { c.deleteSelected() }
                Spacer()
                Button("OK") { c.deselect() }
                    .buttonStyle(.borderedProminent)
            }
            .buttonStyle(.bordered)
            .font(.subheadline)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }

    private func sliderRow(_ title: String, _ value: Binding<Float>, _ range: ClosedRange<Float>) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .frame(width: 90, alignment: .leading)
            Slider(value: value, in: range)
        }
    }
}
