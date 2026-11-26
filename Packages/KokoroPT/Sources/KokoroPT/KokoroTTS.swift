import Foundation

/// Voz Kokoro em pt-BR, toda no aparelho.
///
///     let tts = try KokoroTTS(resources: Bundle.main.resourceURL!)
///     let wav = try tts.wav("Olá, mundo.", voice: "pf_dora")
///
/// `resources` deve conter `espeak-ng-data/` e `kokoro/{model_fp16.onnx, vocab.json, <voz>.bin}`.
public final class KokoroTTS {
    public static let sampleRate = 24_000
    public static let voices = ["pf_dora": "Dora", "pm_alex": "Alex", "pm_santa": "Santa"]

    private let espeak: ESpeak
    private let session: ORTSession
    private let vocab: [Unicode.Scalar: Int64]
    private let voicesDir: URL
    private var styles: [String: [Float]] = [:]
    private let lock = NSLock()  // o modelo atende um pedido por vez

    public init(resources: URL) throws {
        let kokoro = resources.appendingPathComponent("kokoro")
        espeak = try ESpeak.instance(dataDirectory: resources.appendingPathComponent("espeak-ng-data"))
        let model = kokoro.appendingPathComponent("model_fp16.onnx")
        guard FileManager.default.fileExists(atPath: model.path) else { throw KokoroError.resource("modelo ausente em \(model.path)") }
        session = try ORTSession(modelPath: model.path)
        let raw = try JSONDecoder().decode([String: Int64].self, from: Data(contentsOf: kokoro.appendingPathComponent("vocab.json")))
        var v: [Unicode.Scalar: Int64] = [:]
        for (k, id) in raw { if let s = k.unicodeScalars.first, k.unicodeScalars.count == 1 { v[s] = id } }
        vocab = v
        voicesDir = kokoro
    }

    /// Fonemas de cada trecho, exatamente como o Kokoro em Python os gera (exposto para os testes).
    public func phonemeChunks(_ text: String) -> [(text: String, phonemes: String, ids: [Int64])] {
        G2P.chunks(text).compactMap { chunk in
            var ps = G2P.phonemes(chunk, espeak: espeak.textToPhonemes)
            if ps.isEmpty { return nil }
            if ps.cpCount > G2P.maxPhonemes { ps = String(String.UnicodeScalarView(ps.unicodeScalars.prefix(G2P.maxPhonemes))) }
            return (chunk, ps, ps.unicodeScalars.compactMap { vocab[$0] })
        }
    }

    /// Amostras de áudio (24 kHz, mono, float) do texto inteiro.
    public func synthesize(_ text: String, voice: String = "pf_dora", speed: Float = 1) throws -> [Float] {
        lock.lock(); defer { lock.unlock() }
        let pack = try style(voice)
        var audio: [Float] = []
        for chunk in phonemeChunks(text) {
            // Mesmo vetor de estilo que o Python escolhe: linha len(fonemas) - 1 do pacote da voz.
            let row = chunk.phonemes.cpCount - 1
            let s = Array(pack[(row * 256)..<(row * 256 + 256)])
            audio += try session.run(ids: [0] + chunk.ids + [0], style: s, speed: speed)
        }
        return audio
    }

    public func wav(_ text: String, voice: String = "pf_dora", speed: Float = 1) throws -> Data {
        Self.wav(try synthesize(text, voice: voice, speed: speed))
    }

    private func style(_ voice: String) throws -> [Float] {
        if let s = styles[voice] { return s }
        guard Self.voices[voice] != nil else { throw KokoroError.resource("voz desconhecida: \(voice)") }
        let data = try Data(contentsOf: voicesDir.appendingPathComponent("\(voice).bin"))
        let floats = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        guard floats.count == 510 * 256 else { throw KokoroError.resource("\(voice).bin com tamanho inesperado") }
        styles[voice] = floats
        return floats
    }

    /// WAV PCM 16 bits mono.
    public static func wav(_ samples: [Float], sampleRate: Int = sampleRate) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); d.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        d.reserveCapacity(d.count + Int(bytes))
        for x in samples { u16(UInt16(bitPattern: Int16(max(-1, min(1, x)) * 32767))) }
        return d
    }
}
