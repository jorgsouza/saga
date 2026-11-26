import Foundation

/// Texto → fonemas do Kokoro para pt-BR. Port fiel de três peças do Python, para a pronúncia sair igual à do Mac:
/// - `KPipeline` (kokoro 0.9.4): divisão em linhas e em trechos de até 400 caracteres;
/// - `EspeakG2P` (misaki): trocas de parênteses/aspas e o mapa E2M;
/// - `EspeakBackend.phonemize` (phonemizer): pontuação preservada, limpeza da saída do espeak, flags de idioma.
/// Comprimentos contam pontos de código Unicode, como `len()` do Python (não grafemas do Swift).
enum G2P {
    // MARK: KPipeline — divisão do texto

    static let chunkSize = 400
    static let maxPhonemes = 510

    /// `re.split(r'\n+', text.strip())`, depois frases por `[.!?]+`, agrupadas em trechos de até 400 caracteres.
    static func chunks(_ text: String) -> [String] {
        var out: [String] = []
        for segment in split(text.pyStrip(), pattern: #"\n+"#) where !segment.pyStrip().isEmpty {
            let parts = splitKeepingSeparators(segment, pattern: #"[.!?]+"#)
            var chunks: [String] = []
            var current = ""
            var i = 0
            while i < parts.count {
                var sentence = parts[i]
                if i + 1 < parts.count { sentence += parts[i + 1] }
                if current.cpCount + sentence.cpCount <= chunkSize {
                    current += sentence
                } else {
                    if !current.isEmpty { chunks.append(current.pyStrip()) }
                    current = sentence
                }
                i += 2
            }
            if !current.isEmpty { chunks.append(current.pyStrip()) }
            if chunks.isEmpty {  // sem fronteira de frase: corta por caracteres
                let scalars = Array(segment.unicodeScalars)
                chunks = stride(from: 0, to: scalars.count, by: chunkSize).map {
                    String(String.UnicodeScalarView(scalars[$0..<min($0 + chunkSize, scalars.count)]))
                }
            }
            out += chunks.filter { !$0.pyStrip().isEmpty }
        }
        return out
    }

    // MARK: misaki EspeakG2P

    /// Pares de `e2m` na ordem de `sorted(dict.items())` do Python (por ponto de código da chave).
    static let e2m: [(String, String)] = [
        ("a^ɪ", "I"), ("a^ʊ", "W"), ("d^z", "ʣ"), ("d^ʒ", "ʤ"), ("e^ɪ", "A"), ("o^ʊ", "O"),
        ("s^s", "S"), ("t^s", "ʦ"), ("t^ʃ", "ʧ"), ("ɔ^ɪ", "Y"), ("ə^ʊ", "Q"),
    ]

    static func phonemes(_ text: String, espeak: (String) -> String) -> String {
        let t = text.lit("«", "\u{201C}").lit("»", "\u{201D}").lit("(", "«").lit(")", "»")
        var ps = phonemize(t, espeak: espeak)
        if ps.isEmpty { return "" }
        ps = ps.pyStrip()
        for (old, new) in e2m { ps = ps.lit(old, new) }
        return ps.lit("^", "").lit("-", "").lit("«", "(").lit("»", ")")
    }

    // MARK: phonemizer EspeakBackend.phonemize([text])[0]

    private static let marksRegex = try! NSRegularExpression(pattern: #"(\s*[;:,.!?¡¿—…"«»“”(){}\[\]]+\s*)+"#)
    private static let flagsRegex = try! NSRegularExpression(pattern: #"\(.+?\)"#)

    enum Position { case begin, end, inside, alone }
    struct Mark: Equatable { let mark: String; let position: Position }

    static func phonemize(_ text: String, espeak: (String) -> String) -> String {
        let (pieces, marks) = preserve(text)
        let phonemized = pieces.map { postprocessLine(espeak($0)) }
        return restore(phonemized, marks).first ?? ""
    }

    /// `Punctuation.preserve` para uma linha: tira a pontuação e guarda onde ela estava.
    static func preserve(_ line: String) -> ([String], [Mark]) {
        let ns = line as NSString
        let matches = marksRegex.matches(in: line, range: NSRange(location: 0, length: ns.length))
        if matches.isEmpty { return ([line], []) }
        if matches.count == 1, ns.substring(with: matches[0].range) == line { return ([], [Mark(mark: line, position: .alone)]) }

        var marks: [Mark] = []
        for (k, m) in matches.enumerated() {
            let s = ns.substring(with: m.range)
            var position = Position.inside
            if k == 0, line.hasPrefix(s) { position = .begin } else if k == matches.count - 1, line.hasSuffix(s) { position = .end }
            marks.append(Mark(mark: s, position: position))
        }
        var pieces: [String] = []
        var rest = line
        for mark in marks {  // `line.split(mark)`: antes da primeira ocorrência / o resto
            if let r = rest.range(of: mark.mark, options: .literal) {
                pieces.append(String(rest[..<r.lowerBound]))
                rest = String(rest[r.upperBound...])
            } else {
                pieces.append(rest)
                rest = ""
            }
        }
        pieces.append(rest)
        return (pieces.filter { !$0.isEmpty }, marks)
    }

    /// `EspeakBackend._postprocess_line` com tie='^', strip=False e separador de palavra ' '.
    static func postprocessLine(_ raw: String) -> String {
        var line = raw.pyStrip().lit("\n", " ").lit("  ", " ")
        line = line.re(#"_+"#, "_").re(#"_ "#, " ")
        if flagsRegex.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil {
            line = line.re(#"\(.+?\)"#, "")  // language_switch='remove-flags'
        }
        if line.isEmpty { return "" }
        var out = ""
        for word in line.components(separatedBy: " ") {
            out += word.pyStrip().lit("\u{0361}", "^") + " "
        }
        return out
    }

    /// `Punctuation.restore` com separador de palavra ' ' e strip=False. Todas as marcas vêm da linha 0,
    /// então reproduzimos também o comportamento do Python quando `pos` passa de 0.
    static func restore(_ phonemized: [String], _ allMarks: [Mark]) -> [String] {
        var text = phonemized
        var marks = allMarks
        var out: [String] = []
        var pos = 0
        while !text.isEmpty || !marks.isEmpty {
            if marks.isEmpty {
                for line in text { out.append(line.hasSuffix(" ") ? line : line + " ") }
                text = []
            } else if text.isEmpty {
                out.append(marks.map(\.mark).joined())
                marks = []
            } else if pos == 0 {
                let mark = marks.removeFirst()
                if text[0].hasSuffix(" ") { text[0].removeLast() }
                switch mark.position {
                case .begin:
                    text[0] = mark.mark + text[0]
                case .end:
                    out.append(text[0] + mark.mark + (mark.mark.hasSuffix(" ") ? "" : " "))
                    text.removeFirst()
                    pos += 1
                case .alone:
                    out.append(mark.mark + (mark.mark.hasSuffix(" ") ? "" : " "))
                    pos += 1
                case .inside:
                    if text.count == 1 {
                        text[0] += mark.mark
                    } else {
                        let first = text.removeFirst()
                        text[0] = first + mark.mark + text[0]
                    }
                }
            } else {
                out.append(text.removeFirst())
                pos += 1
            }
        }
        return out
    }

    // MARK: utilidades

    static func split(_ s: String, pattern: String) -> [String] {
        let re = try! NSRegularExpression(pattern: pattern)
        let ns = s as NSString
        var out: [String] = []
        var start = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out.append(ns.substring(with: NSRange(location: start, length: m.range.location - start)))
            start = m.range.location + m.range.length
        }
        out.append(ns.substring(from: start))
        return out
    }

    /// `re.split(r'(sep)', s)`: partes e separadores alternados.
    static func splitKeepingSeparators(_ s: String, pattern: String) -> [String] {
        let re = try! NSRegularExpression(pattern: pattern)
        let ns = s as NSString
        var out: [String] = []
        var start = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out.append(ns.substring(with: NSRange(location: start, length: m.range.location - start)))
            out.append(ns.substring(with: m.range))
            start = m.range.location + m.range.length
        }
        out.append(ns.substring(from: start))
        return out
    }
}

extension String {
    /// Quantidade de pontos de código, como `len()` do Python.
    var cpCount: Int { unicodeScalars.count }

    /// Substituição literal por pontos de código, como `str.replace` do Python.
    func lit(_ a: String, _ b: String) -> String { replacingOccurrences(of: a, with: b, options: .literal) }

    func re(_ pattern: String, _ template: String) -> String {
        replacingOccurrences(of: pattern, with: template, options: .regularExpression)
    }

    /// `str.strip()` do Python (espaços Unicode).
    func pyStrip() -> String {
        var scalars = Substring(self).unicodeScalars
        while let f = scalars.first, f.properties.isWhitespace { scalars.removeFirst() }
        while let l = scalars.last, l.properties.isWhitespace { scalars.removeLast() }
        return String(scalars)
    }
}
