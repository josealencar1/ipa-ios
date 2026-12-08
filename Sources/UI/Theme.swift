import SwiftUI
import UIKit

/// Cores e componentes do app (mesmo estilo do ícone: quase preto, branco e azul do sistema).
enum Theme {
    static let bg = Color(red: 0.043, green: 0.043, blue: 0.055)          // #0B0B0E
    static let surface = Color(red: 0.082, green: 0.082, blue: 0.098)     // #151519
    static let surface2 = Color(red: 0.13, green: 0.13, blue: 0.15)
    static let line = Color.white.opacity(0.08)
    static let accent = Color(red: 0.039, green: 0.518, blue: 1.0)       // #0A84FF
    static let key = Color(red: 1.0, green: 0.84, blue: 0.04)            // #FFD60A (keyframes)
    static let danger = Color(red: 1.0, green: 0.36, blue: 0.33)
    static let secondary = Color.white.opacity(0.62)
    static let muted = Color.white.opacity(0.38)

    static func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}

/// Botão da barra de ferramentas: ícone grande + nome embaixo (nada de ícone sem legenda).
struct ToolButton: View {
    let icon: String
    let title: String
    var tint: Color = .white
    var highlighted = false
    let action: () -> Void

    var body: some View {
        Button {
            Theme.haptic()
            action()
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(highlighted ? Theme.accent : Theme.surface2)
                        .frame(width: 44, height: 40)
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(highlighted ? .white : tint)
                }
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(tint == .white ? Theme.secondary : tint)
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(minWidth: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Moldura dos painéis de ferramenta: título, explicação curta e botão Pronto.
struct ToolSheet<Content: View>: View {
    let title: String
    let icon: String
    var help: String? = nil
    let onDone: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Theme.accent.opacity(0.15)))
                Text(title).font(.headline)
                Spacer()
                Button("Pronto", action: onDone)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let help {
                        Text(help)
                            .font(.footnote)
                            .foregroundStyle(Theme.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    content
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
        .background(Theme.bg)
    }
}

/// Cartão de seção dentro dos painéis.
struct Card<Content: View>: View {
    var title: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                    .textCase(.uppercase)
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
    }
}

/// Dica curta com ícone.
struct HintLabel: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(Theme.accent)
            Text(text).foregroundStyle(Theme.secondary)
        }
        .font(.footnote)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Capsule().fill(Theme.surface2))
    }
}
