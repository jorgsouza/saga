import CESpeakNG
import Foundation

/// espeak-ng configurado como o `phonemizer` do Python faz para o Kokoro (pt-BR, IPA com ligadura).
/// O espeak-ng guarda estado global: há uma instância por processo e as chamadas são serializadas.
final class ESpeak {
    private static var shared: ESpeak?
    private static let lock = NSLock()
    private let lock = NSLock()

    /// `dataDirectory` é a pasta `espeak-ng-data` (com phontab, pt_dict…).
    static func instance(dataDirectory: URL) throws -> ESpeak {
        lock.lock(); defer { lock.unlock() }
        if let s = shared { return s }
        let s = try ESpeak(dataDirectory: dataDirectory)
        shared = s
        return s
    }

    private init(dataDirectory: URL) throws {
        // DONT_EXIT: sem ele, o espeak-ng chama exit(1) quando não acha os dados e derruba o app.
        let rate = espeak_Initialize(AUDIO_OUTPUT_SYNCHRONOUS, 0, dataDirectory.path, Int32(espeakINITIALIZE_DONT_EXIT))
        guard rate > 0 else { throw KokoroError.espeak("não consegui iniciar o espeak-ng em \(dataDirectory.path)") }
        // Mesmo arquivo de voz que o phonemizer escolhe para "pt-br" (lang/roa/pt-BR); o nome exato importa no iPhone,
        // que diferencia maiúsculas de minúsculas.
        guard espeak_SetVoiceByName("roa/pt-BR") == EE_OK else { throw KokoroError.espeak("voz pt-BR do espeak-ng não encontrada") }
    }

    /// Equivale a `EspeakWrapper.text_to_phonemes(text, tie=True)`: IPA com o caractere de ligadura U+0361,
    /// processando oração por oração até o fim do texto e juntando com espaço.
    func textToPhonemes(_ text: String) -> String {
        lock.lock(); defer { lock.unlock() }
        let mode = Int32(espeakPHONEMES_IPA | espeakPHONEMES_TIE | (0x0361 << 8))
        var parts: [String] = []
        text.withCString { cstr in
            var ptr: UnsafeRawPointer? = UnsafeRawPointer(cstr)
            while ptr != nil {
                guard let out = espeak_TextToPhonemes(&ptr, espeakCHARS_UTF8, mode) else { break }
                let s = String(cString: out)
                if !s.isEmpty { parts.append(s) }
            }
        }
        return parts.joined(separator: " ")
    }
}

public enum KokoroError: Error, CustomStringConvertible {
    case espeak(String)
    case onnx(String)
    case resource(String)

    public var description: String {
        switch self {
        case .espeak(let m): return "espeak-ng: \(m)"
        case .onnx(let m): return "ONNX Runtime: \(m)"
        case .resource(let m): return "arquivo: \(m)"
        }
    }
}
