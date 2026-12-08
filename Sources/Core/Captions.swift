import Foundation

// MARK: - Modelo

/// Uma palavra falada, com o tempo em que ela é dita (segundos do vídeo).
struct CaptionWord: Codable, Equatable, Identifiable {
    var id = UUID()
    var text: String
    var start: Double
    var end: Double
}

/// Um bloco de legenda (o que aparece na tela de uma vez).
struct CaptionSegment: Codable, Equatable, Identifiable {
    var id = UUID()
    var words: [CaptionWord]
    var start: Double
    var end: Double

    var text: String { words.map(\.text).joined(separator: " ") }
}

/// Como dividir a fala em blocos (igual ao "Criar legendas" do Premiere, com regras de português).
struct CaptionSplitSettings: Codable, Equatable {
    /// Máximo de letras por linha (contando espaços). Uma palavra nunca é cortada: se não couber, vai inteira para o próximo bloco.
    var maxChars: Int = 12
    /// 1 ou 2 linhas por bloco.
    var maxLines: Int = 1
    /// Quebra depois de ponto, interrogação, exclamação, reticências.
    var breakOnSentence = true
    /// Quebra depois de vírgula, ponto e vírgula e dois-pontos.
    var breakOnComma = true
    /// Quebra quando a pessoa faz uma pausa maior que isto (segundos). 0 = desligado.
    var pauseBreak: Double = 0.7
    /// Conjunções ("e", "mas", "ou"...) começam o próximo bloco em vez de ficar soltas no fim.
    var conjunctionsStartNext = true
    /// Artigos e preposições ("de", "na", "o"...) também vão para o próximo bloco, junto da palavra seguinte.
    var keepShortWordsWithNext = false
    /// Tempo mínimo de cada bloco na tela.
    var minDuration: Double = 0.4
    /// Se a próxima fala começa logo, o bloco fica na tela até ela (evita piscar). Acima disto, some.
    var holdGap: Double = 1.0
    /// Quanto o bloco fica depois da última palavra quando não há fala logo em seguida.
    var tail: Double = 0.3
}

enum CaptionReveal: String, Codable, CaseIterable, Identifiable {
    /// Palavra por palavra, no tempo da fala.
    case word
    /// O bloco inteiro de uma vez.
    case line
    /// Letra por letra (digitando), no tempo da fala.
    case letter
    /// Só a palavra que está sendo dita.
    case single
    var id: String { rawValue }
    var label: String {
        switch self {
        case .word: return "Palavra a palavra"
        case .line: return "Frase inteira"
        case .letter: return "Letra a letra"
        case .single: return "Uma palavra só"
        }
    }
}

enum CaptionWordIn: String, Codable, CaseIterable, Identifiable {
    case cut, fade, rise, pop, slideUp, bounce, zoom, drop
    var id: String { rawValue }
    var label: String {
        switch self {
        case .cut: return "Seco"
        case .fade: return "Aparecer"
        case .rise: return "Surgir"
        case .pop: return "Pop"
        case .slideUp: return "Subir"
        case .bounce: return "Quicar"
        case .zoom: return "Zoom"
        case .drop: return "Cair"
        }
    }
}

enum CaptionHighlight: String, Codable, CaseIterable, Identifiable {
    case none, active, spoken
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: return "Nenhum"
        case .active: return "Palavra falada"
        case .spoken: return "Karaokê"
        }
    }
}

enum CaptionBlockIn: String, Codable, CaseIterable, Identifiable {
    case none, fade, slideUp, zoom
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: return "Nenhuma"
        case .fade: return "Aparecer"
        case .slideUp: return "Deslizar"
        case .zoom: return "Zoom"
        }
    }
}

/// Animação aplicada em todas as legendas do vídeo.
struct CaptionAnimation: Codable, Equatable {
    var preset: String = CaptionAnimPreset.rise.rawValue
    var reveal: CaptionReveal = .word
    var wordIn: CaptionWordIn = .rise
    /// Duração da entrada de cada palavra (segundos).
    var wordDuration: Double = 0.22
    var highlight: CaptionHighlight = .none
    /// Caixa colorida atrás da palavra destacada.
    var highlightBox = false
    /// A palavra destacada fica um pouco maior.
    var highlightScale: Float = 1.0
    var blockIn: CaptionBlockIn = .none
    var fadeOut = false
}

/// Aparência de todas as legendas.
struct CaptionStyle: Codable, Equatable {
    var preset: String = CaptionStylePreset.classic.rawValue
    var fontName: String = "system-black"
    /// Tamanho da letra em px num vídeo de 1080 (no lado menor).
    var size: Float = 78
    var uppercase = false
    var textColor = RGBA.white
    var highlightColor = RGBA(r: 1, g: 0.84, b: 0.04, a: 1)
    var strokeColor = RGBA(r: 0, g: 0, b: 0, a: 1)
    /// Contorno em px (referência 1080). 0 = sem contorno.
    var strokeWidth: Float = 7
    var boxEnabled = false
    var boxColor = RGBA(r: 0, g: 0, b: 0, a: 0.7)
    var shadowEnabled = true
    var shadowColor = RGBA(r: 0, g: 0, b: 0, a: 0.6)
    var shadowBlur: Float = 10
    var shadowOffset: Float = 4
    /// Posição vertical do centro da legenda (0 = topo, 1 = base).
    var positionY: Float = 0.72
    /// Espaço entre letras (milésimos do em).
    var tracking: Float = 0
    var lineSpacing: Float = 1.05
}

struct CaptionTrack: Codable, Equatable {
    var enabled = true
    var language = "pt-BR"
    var segments: [CaptionSegment] = []
    var split = CaptionSplitSettings()
    var style = CaptionStyle()
    var animation = CaptionAnimation()

    var allWords: [CaptionWord] { segments.flatMap(\.words) }

    func segment(at t: Double) -> CaptionSegment? {
        guard enabled else { return nil }
        return segments.first { t >= $0.start - 0.0005 && t < $0.end }
    }

    func index(of id: UUID) -> Int? { segments.firstIndex { $0.id == id } }

    /// Refaz os blocos com as regras atuais, mantendo as palavras (e as correções já feitas nelas).
    mutating func resegment() {
        segments = CaptionSegmenter.segments(from: allWords, settings: split)
    }
}

// MARK: - Regras de português

enum PortugueseText {
    /// Conjunções: começam o próximo bloco.
    static let conjunctions: Set<String> = [
        "e", "mas", "ou", "porém", "porem", "pois", "porque", "que", "nem", "então", "entao", "se",
        "quando", "enquanto", "embora", "como", "contudo", "todavia",
    ]
    /// Artigos, preposições e contrações curtas: ficam com a palavra seguinte (opcional).
    static let shortWords: Set<String> = [
        "o", "a", "os", "as", "um", "uma", "uns", "umas", "de", "da", "do", "das", "dos", "em", "na", "no",
        "nas", "nos", "num", "numa", "por", "pra", "pro", "para", "pela", "pelo", "pelas", "pelos", "com",
        "ao", "aos", "à", "às", "sem", "sob", "meu", "minha", "seu", "sua", "teu", "tua", "lhe", "me", "te",
    ]

    static func bare(_ word: String) -> String {
        word.lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols))
    }

    static func endsSentence(_ word: String) -> Bool {
        guard let last = word.trimmingCharacters(in: CharacterSet(charactersIn: "\"”'’»)")).last else { return false }
        return ".!?…".contains(last)
    }

    static func endsClause(_ word: String) -> Bool {
        guard let last = word.trimmingCharacters(in: CharacterSet(charactersIn: "\"”'’»)")).last else { return false }
        return ",;:".contains(last)
    }

    /// Corrige o básico de pontuação: sem espaço antes de , . ! ? : ;  e maiúscula depois de fim de frase.
    static func tidy(_ words: [CaptionWord]) -> [CaptionWord] {
        var out: [CaptionWord] = []
        let attachChars = CharacterSet(charactersIn: ",.!?;:…)»”")
        for var w in words {
            w.text = w.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if w.text.isEmpty { continue }
            // pontuação solta: junta na palavra anterior
            if w.text.unicodeScalars.allSatisfy({ attachChars.contains($0) }), var prev = out.popLast() {
                prev.text += w.text
                prev.end = max(prev.end, w.end)
                out.append(prev)
                continue
            }
            out.append(w)
        }
        var capitalizeNext = true
        for i in out.indices {
            if capitalizeNext, let f = out[i].text.first, f.isLowercase {
                out[i].text = f.uppercased() + out[i].text.dropFirst()
            }
            capitalizeNext = endsSentence(out[i].text)
        }
        return out
    }
}

// MARK: - Divisão em blocos

enum CaptionSegmenter {
    /// Comprimento visível de um conjunto de palavras numa linha (com espaços).
    static func length(_ words: ArraySlice<CaptionWord>) -> Int {
        guard !words.isEmpty else { return 0 }
        return words.reduce(0) { $0 + $1.text.count } + words.count - 1
    }

    /// Divide as palavras em blocos. Regra principal: cada linha tem no máximo `maxChars` letras;
    /// palavra que não cabe vai inteira para o próximo bloco. Pontuação e pausas também quebram.
    static func segments(from input: [CaptionWord], settings s: CaptionSplitSettings) -> [CaptionSegment] {
        let words = input.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !words.isEmpty else { return [] }
        let maxChars = max(s.maxChars, 1)

        func fits(_ slice: ArraySlice<CaptionWord>) -> Bool {
            if s.maxLines >= 2 { return twoLineSplit(slice, maxChars: maxChars) != nil }
            return length(slice) <= maxChars
        }

        var groups: [[CaptionWord]] = []
        var cur: [CaptionWord] = []
        var i = 0
        while i < words.count {
            let w = words[i]
            if cur.isEmpty {
                cur.append(w)
                i += 1
            } else {
                let candidate = (cur + [w])[...]
                let pause = s.pauseBreak > 0 && w.start - (cur.last?.end ?? w.start) > s.pauseBreak
                if !pause && fits(candidate) {
                    cur.append(w)
                    i += 1
                } else {
                    groups.append(cur)
                    cur = []
                    continue
                }
            }
            // quebra por pontuação depois desta palavra
            if let last = cur.last {
                if (s.breakOnSentence && PortugueseText.endsSentence(last.text))
                    || (s.breakOnComma && PortugueseText.endsClause(last.text)) {
                    groups.append(cur)
                    cur = []
                }
            }
        }
        if !cur.isEmpty { groups.append(cur) }

        // Palavras de ligação no fim do bloco vão para o começo do próximo (se lá couber).
        if s.conjunctionsStartNext || s.keepShortWordsWithNext {
            var changed = true
            var guardCount = 0
            while changed && guardCount < 4 {
                changed = false
                guardCount += 1
                for g in 0..<max(groups.count - 1, 0) {
                    guard groups[g].count > 1, let last = groups[g].last else { continue }
                    if PortugueseText.endsSentence(last.text) || PortugueseText.endsClause(last.text) { continue }
                    let b = PortugueseText.bare(last.text)
                    let weak = (s.conjunctionsStartNext && PortugueseText.conjunctions.contains(b))
                        || (s.keepShortWordsWithNext && PortugueseText.shortWords.contains(b))
                    guard weak else { continue }
                    let next = groups[g + 1]
                    if let first = next.first, s.pauseBreak > 0, first.start - last.end > s.pauseBreak { continue }
                    let moved = [last] + next
                    if fits(moved[...]) {
                        groups[g].removeLast()
                        groups[g + 1] = moved
                        changed = true
                    }
                }
            }
        }

        return timed(groups.filter { !$0.isEmpty }, settings: s)
    }

    /// Define início e fim de cada bloco: começa na primeira palavra; fica até a próxima fala se ela vier logo.
    static func timed(_ groups: [[CaptionWord]], settings s: CaptionSplitSettings) -> [CaptionSegment] {
        var out: [CaptionSegment] = []
        for (k, g) in groups.enumerated() {
            let start = g.first!.start
            var end = max(g.last!.end, start + 0.05)
            let nextStart = k + 1 < groups.count ? groups[k + 1].first!.start : nil
            if let ns = nextStart, ns - end <= s.holdGap {
                end = ns
            } else {
                end += s.tail
                if let ns = nextStart { end = min(end, ns) }
            }
            if end - start < s.minDuration {
                end = start + s.minDuration
                if let ns = nextStart { end = min(end, max(ns, start + 0.05)) }
            }
            out.append(CaptionSegment(words: g, start: start, end: end))
        }
        return out
    }

    /// Divide um bloco em duas linhas equilibradas (cada uma com até maxChars). nil = não cabe.
    static func twoLineSplit(_ words: ArraySlice<CaptionWord>, maxChars: Int) -> Int? {
        let arr = Array(words)
        if length(arr[...]) <= maxChars { return arr.count }
        var best: (Int, Int)?
        for k in 1..<max(arr.count, 1) {
            let a = length(arr[0..<k]), b = length(arr[k...])
            if a <= maxChars && b <= maxChars {
                let score = abs(a - b) + (b < a ? 0 : 1) // prefere a de cima um pouco maior (pirâmide invertida)
                if best == nil || score < best!.1 { best = (k, score) }
            }
        }
        return best?.0
    }

    /// Linhas de um bloco para desenhar.
    static func lines(of segment: CaptionSegment, maxChars: Int, maxLines: Int) -> [[CaptionWord]] {
        if maxLines >= 2, segment.words.count > 1, let k = twoLineSplit(segment.words[...], maxChars: maxChars),
           k < segment.words.count {
            return [Array(segment.words[0..<k]), Array(segment.words[k...])]
        }
        return [segment.words]
    }
}

// MARK: - Montar palavras a partir de pedaços com tempo (resultado do reconhecimento de fala)

enum CaptionWordBuilder {
    /// Pedaços de texto com tempo (ex.: runs do reconhecedor) -> palavras. Um pedaço pode ter várias palavras
    /// (o tempo é dividido pelo número de letras) e uma palavra pode vir em vários pedaços (tempos unidos).
    static func words(from pieces: [(text: String, start: Double, end: Double)]) -> [CaptionWord] {
        var out: [CaptionWord] = []
        var pending: CaptionWord?
        for p in pieces {
            let text = p.text
            if text.isEmpty { continue }
            let startsWithSpace = text.first?.isWhitespace ?? false
            let tokens = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            if startsWithSpace, let w = pending { out.append(w); pending = nil }
            if tokens.isEmpty {
                if let w = pending { out.append(w); pending = nil }
                continue
            }
            let total = max(tokens.reduce(0) { $0 + $1.count }, 1)
            var t = p.start
            let span = max(p.end - p.start, 0)
            for (k, tok) in tokens.enumerated() {
                let d = span * Double(tok.count) / Double(total)
                let piece = CaptionWord(text: tok, start: t, end: t + d)
                t += d
                if k == 0, var w = pending {
                    w.text += piece.text
                    w.end = max(w.end, piece.end)
                    pending = w
                } else {
                    if let w = pending { out.append(w) }
                    pending = piece
                }
            }
            if text.last?.isWhitespace ?? false, let w = pending { out.append(w); pending = nil }
        }
        if let w = pending { out.append(w) }
        return PortugueseText.tidy(out)
    }

    /// Texto digitado -> palavras espalhadas no intervalo (proporcional ao número de letras).
    static func spread(_ text: String, from start: Double, to end: Double) -> [CaptionWord] {
        let tokens = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !tokens.isEmpty, end > start else { return [] }
        let weights = tokens.map { Double($0.count) + 1.5 + (PortugueseText.endsSentence($0) ? 3 : PortugueseText.endsClause($0) ? 1.5 : 0) }
        let total = weights.reduce(0, +)
        var t = start
        var out: [CaptionWord] = []
        for (tok, wgt) in zip(tokens, weights) {
            let d = (end - start) * wgt / total
            let pausePart = PortugueseText.endsSentence(tok) ? 0.25 : PortugueseText.endsClause(tok) ? 0.12 : 0
            out.append(CaptionWord(text: tok, start: t, end: t + d * (1 - pausePart)))
            t += d
        }
        return out
    }
}

// MARK: - Edição de blocos

extension CaptionTrack {
    /// Troca o texto de um bloco. Se o número de palavras for igual, mantém o tempo de cada uma;
    /// senão, redistribui no tempo das palavras originais.
    mutating func setText(_ text: String, segment id: UUID) {
        guard let i = index(of: id) else { return }
        let seg = segments[i]
        let tokens = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if tokens.isEmpty {
            segments.remove(at: i)
            return
        }
        if tokens.count == seg.words.count {
            for k in tokens.indices { segments[i].words[k].text = tokens[k] }
        } else {
            let s0 = seg.words.first?.start ?? seg.start
            let s1 = max(seg.words.last?.end ?? seg.end, s0 + 0.1)
            segments[i].words = CaptionWordBuilder.spread(tokens.joined(separator: " "), from: s0, to: s1)
        }
    }

    /// Divide o bloco no tempo t (palavras que começam antes de t ficam no primeiro).
    @discardableResult
    mutating func split(segment id: UUID, at t: Double) -> Bool {
        guard let i = index(of: id) else { return false }
        let seg = segments[i]
        guard seg.words.count > 1 else { return false }
        var k = seg.words.firstIndex { $0.start >= t } ?? seg.words.count
        if k == 0 || k == seg.words.count { k = seg.words.count / 2 }
        let a = Array(seg.words[0..<k]), b = Array(seg.words[k...])
        let cut = b.first!.start
        let first = CaptionSegment(words: a, start: seg.start, end: cut)
        let second = CaptionSegment(words: b, start: cut, end: max(seg.end, cut + 0.05))
        segments.replaceSubrange(i...i, with: [first, second])
        return true
    }

    /// Junta o bloco com o seguinte.
    @discardableResult
    mutating func mergeWithNext(segment id: UUID) -> Bool {
        guard let i = index(of: id), i + 1 < segments.count else { return false }
        let a = segments[i], b = segments[i + 1]
        segments[i] = CaptionSegment(id: a.id, words: a.words + b.words, start: a.start, end: max(a.end, b.end))
        segments.remove(at: i + 1)
        return true
    }

    mutating func delete(segment id: UUID) {
        segments.removeAll { $0.id == id }
    }

    /// Muda início/fim de um bloco sem passar dos vizinhos. As palavras se ajustam para caber.
    mutating func setTiming(segment id: UUID, start: Double? = nil, end: Double? = nil, videoDuration: Double) {
        guard let i = index(of: id) else { return }
        var seg = segments[i]
        let lo = i > 0 ? segments[i - 1].end : 0
        let hi = i + 1 < segments.count ? segments[i + 1].start : max(videoDuration, seg.end)
        if let s = start { seg.start = min(max(s, lo), seg.end - 0.1) }
        if let e = end { seg.end = max(min(e, hi), seg.start + 0.1) }
        // palavras: mantêm a ordem e ficam dentro do bloco
        for k in seg.words.indices {
            seg.words[k].start = min(max(seg.words[k].start, seg.start), seg.end)
            seg.words[k].end = min(max(seg.words[k].end, seg.words[k].start), seg.end)
        }
        segments[i] = seg
    }

    /// Move o bloco inteiro (com as palavras) no tempo, sem passar dos vizinhos.
    mutating func shift(segment id: UUID, by delta: Double, videoDuration: Double) {
        guard let i = index(of: id) else { return }
        var seg = segments[i]
        let lo = i > 0 ? segments[i - 1].end : 0
        let hi = i + 1 < segments.count ? segments[i + 1].start : max(videoDuration, seg.end + delta)
        let len = seg.end - seg.start
        let newStart = min(max(seg.start + delta, lo), max(hi - len, lo))
        let d = newStart - seg.start
        seg.start += d
        seg.end += d
        for k in seg.words.indices {
            seg.words[k].start += d
            seg.words[k].end += d
        }
        segments[i] = seg
    }

    /// A palavra passa a começar no tempo t (corrige sincronia). Vizinhas se ajustam.
    mutating func setWordStart(segment id: UUID, word wid: UUID, to t: Double) {
        guard let i = index(of: id), let k = segments[i].words.firstIndex(where: { $0.id == wid }) else { return }
        var seg = segments[i]
        let lo = k > 0 ? seg.words[k - 1].start + 0.02 : seg.start
        let hi = k + 1 < seg.words.count ? seg.words[k + 1].start - 0.02 : seg.end - 0.02
        let s = min(max(t, lo), max(hi, lo))
        seg.words[k].start = s
        seg.words[k].end = max(seg.words[k].end, s + 0.02)
        if k + 1 < seg.words.count { seg.words[k].end = min(seg.words[k].end, seg.words[k + 1].start) }
        if k > 0 { seg.words[k - 1].end = min(seg.words[k - 1].end, s) }
        if k == 0 && s < seg.start { seg.start = s }
        segments[i] = seg
    }

    /// Adiciona um bloco novo no tempo t (texto digitado).
    @discardableResult
    mutating func insert(text: String, at t: Double, videoDuration: Double) -> UUID? {
        let next = segments.first { $0.start > t }?.start ?? max(videoDuration, t + 1.5)
        let prevEnd = segments.last { $0.start <= t }?.end ?? 0
        let start = max(t, prevEnd)
        let end = min(start + 1.5, next)
        guard end - start >= 0.1 else { return nil }
        let words = CaptionWordBuilder.spread(text, from: start, to: end)
        guard !words.isEmpty else { return nil }
        let seg = CaptionSegment(words: words, start: start, end: end)
        let pos = segments.firstIndex { $0.start > start } ?? segments.count
        segments.insert(seg, at: pos)
        return seg.id
    }
}

// MARK: - SRT

enum CaptionSRT {
    static func timestamp(_ t: Double) -> String {
        let ms = Int((max(t, 0) * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, ms % 1000)
    }

    static func make(_ track: CaptionTrack) -> String {
        var out = ""
        for (n, seg) in track.segments.enumerated() {
            let lines = CaptionSegmenter.lines(of: seg, maxChars: track.split.maxChars, maxLines: track.split.maxLines)
            let text = lines.map { line -> String in
                let s = line.map(\.text).joined(separator: " ")
                return track.style.uppercase ? s.uppercased() : s
            }.joined(separator: "\n")
            out += "\(n + 1)\n\(timestamp(seg.start)) --> \(timestamp(seg.end))\n\(text)\n\n"
        }
        return out
    }
}
