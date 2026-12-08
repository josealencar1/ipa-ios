import SwiftUI

/// Tutorial curto: aparece na primeira vez que abre o editor e no botão Ajuda.
struct OnboardingView: View {
    let onFinish: () -> Void
    @State private var page = 0

    private struct Step {
        let icon: String
        let title: String
        let text: String
    }

    private let steps: [Step] = [
        Step(icon: "cube.transparent",
             title: "Texto 3D no seu vídeo",
             text: "Coloque títulos com profundidade, brilho e sombra que parecem estar dentro da cena."),
        Step(icon: "textformat",
             title: "Adicione um texto",
             text: "Toque em Texto na barra de baixo. Escreva, escolha a fonte e pronto: ele aparece no vídeo."),
        Step(icon: "hand.draw",
             title: "Posicione com os dedos",
             text: "Arraste o texto no vídeo para mover. Pinça muda o tamanho e dois dedos giram."),
        Step(icon: "slider.horizontal.below.rectangle",
             title: "Ande no tempo",
             text: "Deslize a timeline. A linha branca no meio é o momento que você está vendo. Arraste as pontas brancas da barra para escolher quando o texto aparece e some."),
        Step(icon: "diamond",
             title: "Anime com um toque",
             text: "Toque em Marcar, avance no tempo e mova o texto: o app cria o movimento entre os dois pontos. Ou use Animar para animações prontas."),
        Step(icon: "captions.bubble",
             title: "Legendas automáticas",
             text: "Em Legendas, o app ouve a fala (no próprio iPhone) e cria as legendas palavra por palavra. Escolha quantas letras por linha, toque numa animação pronta e corrija qualquer legenda tocando nela na timeline."),
        Step(icon: "scope",
             title: "Preso na cena",
             text: "Em Rastrear, o texto acompanha o movimento da câmera. Em Pessoas, ele passa por trás de quem entra na frente."),
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                if page < steps.count - 1 {
                    Button("Pular", action: onFinish)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.secondary)
                }
            }
            .frame(height: 44)
            .padding(.horizontal, 20)

            TabView(selection: $page) {
                ForEach(steps.indices, id: \.self) { i in
                    stepView(steps[i]).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            HStack(spacing: 7) {
                ForEach(steps.indices, id: \.self) { i in
                    Capsule()
                        .fill(i == page ? Theme.accent : Theme.muted.opacity(0.5))
                        .frame(width: i == page ? 22 : 7, height: 7)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: page)
            .padding(.bottom, 24)

            Button {
                Theme.haptic()
                if page < steps.count - 1 {
                    withAnimation { page += 1 }
                } else {
                    onFinish()
                }
            } label: {
                Text(page < steps.count - 1 ? "Próximo" : "Começar")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.accent))
                    .foregroundStyle(.white)
            }
            .buttonStyle(PressableStyle())
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
        .background(Theme.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    private func stepView(_ s: Step) -> some View {
        VStack(spacing: 28) {
            Spacer()
            ZStack {
                Circle()
                    .fill(Theme.accent.opacity(0.12))
                    .frame(width: 180, height: 180)
                Circle()
                    .strokeBorder(Theme.accent.opacity(0.35), lineWidth: 1)
                    .frame(width: 140, height: 140)
                Image(systemName: s.icon)
                    .font(.system(size: 64, weight: .semibold))
                    .foregroundStyle(.white)
            }
            VStack(spacing: 12) {
                Text(s.title)
                    .font(.system(size: 28, weight: .bold))
                    .multilineTextAlignment(.center)
                Text(s.text)
                    .font(.body)
                    .foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 32)
            Spacer()
            Spacer()
        }
    }
}
