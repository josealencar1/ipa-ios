import Foundation

/// Animações prontas: um toque aplica em todas as legendas do vídeo.
enum CaptionAnimPreset: String, CaseIterable, Identifiable {
    case rise, pop, highlight, karaoke, box, hormozi, typewriter, slideUp, single, bounce, zoom, drop, classic, slideBlock

    var id: String { rawValue }

    var label: String {
        switch self {
        case .rise: return "Surgir"
        case .pop: return "Pop"
        case .highlight: return "Destaque"
        case .karaoke: return "Karaokê"
        case .box: return "Caixa na palavra"
        case .hormozi: return "Pop + destaque"
        case .typewriter: return "Digitando"
        case .slideUp: return "Subir"
        case .single: return "Uma por vez"
        case .bounce: return "Quicar"
        case .zoom: return "Zoom"
        case .drop: return "Cair"
        case .classic: return "Clássica"
        case .slideBlock: return "Deslizar frase"
        }
    }

    var icon: String {
        switch self {
        case .rise: return "wand.and.rays"
        case .pop: return "burst"
        case .highlight: return "highlighter"
        case .karaoke: return "music.mic"
        case .box: return "rectangle.inset.filled"
        case .hormozi: return "flame"
        case .typewriter: return "keyboard"
        case .slideUp: return "arrow.up"
        case .single: return "1.square"
        case .bounce: return "arrow.down.to.line"
        case .zoom: return "plus.magnifyingglass"
        case .drop: return "arrow.down"
        case .classic: return "captions.bubble"
        case .slideBlock: return "arrow.up.square"
        }
    }

    var detail: String {
        switch self {
        case .rise: return "Cada palavra surge suave, subindo um pouco"
        case .pop: return "Cada palavra entra com rebote"
        case .highlight: return "Frase inteira, palavra falada colorida"
        case .karaoke: return "Vai pintando conforme fala"
        case .box: return "Caixa colorida atrás da palavra falada"
        case .hormozi: return "Palavras pulam e a falada fica colorida e maior"
        case .typewriter: return "Letra por letra no ritmo da fala"
        case .slideUp: return "Palavras sobem de baixo"
        case .single: return "Só a palavra falada, grande"
        case .bounce: return "Palavras caem quicando"
        case .zoom: return "Palavras vêm de perto"
        case .drop: return "Palavras caem de cima"
        case .classic: return "Frase inteira, sem animação (Premiere)"
        case .slideBlock: return "A frase desliza para cima"
        }
    }

    var animation: CaptionAnimation {
        var a = CaptionAnimation()
        a.preset = rawValue
        a.highlight = .none
        a.highlightBox = false
        a.highlightScale = 1
        a.blockIn = .none
        a.fadeOut = false
        a.wordDuration = 0.22
        switch self {
        case .rise: a.reveal = .word; a.wordIn = .rise; a.wordDuration = 0.28
        case .pop: a.reveal = .word; a.wordIn = .pop; a.wordDuration = 0.25
        case .highlight: a.reveal = .line; a.wordIn = .cut; a.highlight = .active; a.highlightScale = 1.06; a.blockIn = .fade
        case .karaoke: a.reveal = .line; a.wordIn = .cut; a.highlight = .spoken; a.blockIn = .fade
        case .box: a.reveal = .line; a.wordIn = .cut; a.highlight = .active; a.highlightBox = true; a.blockIn = .fade
        case .hormozi: a.reveal = .word; a.wordIn = .pop; a.highlight = .active; a.highlightScale = 1.12; a.wordDuration = 0.2
        case .typewriter: a.reveal = .letter; a.wordIn = .cut
        case .slideUp: a.reveal = .word; a.wordIn = .slideUp; a.wordDuration = 0.25
        case .single: a.reveal = .single; a.wordIn = .pop; a.wordDuration = 0.18
        case .bounce: a.reveal = .word; a.wordIn = .bounce; a.wordDuration = 0.4
        case .zoom: a.reveal = .word; a.wordIn = .zoom; a.wordDuration = 0.22
        case .drop: a.reveal = .word; a.wordIn = .drop; a.wordDuration = 0.25
        case .classic: a.reveal = .line; a.wordIn = .cut
        case .slideBlock: a.reveal = .line; a.wordIn = .cut; a.blockIn = .slideUp; a.fadeOut = true
        }
        return a
    }
}

/// Visuais prontos de legenda.
enum CaptionStylePreset: String, CaseIterable, Identifiable {
    case classic, yellow, boxed, bold, neon, minimal, green, serif

    var id: String { rawValue }

    var label: String {
        switch self {
        case .classic: return "Clássica"
        case .yellow: return "Amarela"
        case .boxed: return "Caixa preta"
        case .bold: return "MAIÚSCULA"
        case .neon: return "Neon azul"
        case .minimal: return "Minimalista"
        case .green: return "Verde viral"
        case .serif: return "Elegante"
        }
    }

    var style: CaptionStyle {
        var s = CaptionStyle()
        s.preset = rawValue
        switch self {
        case .classic:
            break
        case .yellow:
            s.textColor = RGBA(r: 1, g: 0.86, b: 0.1, a: 1)
            s.highlightColor = .white
        case .boxed:
            s.fontName = "system-heavy"
            s.strokeWidth = 0
            s.boxEnabled = true
            s.boxColor = RGBA(r: 0, g: 0, b: 0, a: 0.72)
            s.shadowEnabled = false
            s.size = 66
            s.highlightColor = RGBA(r: 1, g: 0.84, b: 0.04, a: 1)
        case .bold:
            s.fontName = "HelveticaNeue-CondensedBlack"
            s.uppercase = true
            s.size = 92
            s.strokeWidth = 9
            s.highlightColor = RGBA(r: 1, g: 0.84, b: 0.04, a: 1)
        case .neon:
            s.fontName = "system-rounded"
            s.strokeWidth = 0
            s.highlightColor = RGBA(r: 0.04, g: 0.52, b: 1, a: 1)
            s.shadowColor = RGBA(r: 0.04, g: 0.52, b: 1, a: 0.9)
            s.shadowBlur = 22
            s.shadowOffset = 0
        case .minimal:
            s.fontName = "system-heavy"
            s.size = 60
            s.strokeWidth = 0
            s.shadowColor = RGBA(r: 0, g: 0, b: 0, a: 0.55)
            s.shadowBlur = 14
            s.shadowOffset = 2
            s.highlightColor = RGBA(r: 0.04, g: 0.52, b: 1, a: 1)
        case .green:
            s.fontName = "AvenirNext-Heavy"
            s.uppercase = true
            s.size = 84
            s.strokeWidth = 8
            s.highlightColor = RGBA(r: 0.2, g: 1, b: 0.25, a: 1)
        case .serif:
            s.fontName = "Georgia-Bold"
            s.size = 70
            s.strokeWidth = 0
            s.shadowBlur = 12
            s.highlightColor = RGBA(r: 1, g: 0.78, b: 0.45, a: 1)
        }
        return s
    }
}
