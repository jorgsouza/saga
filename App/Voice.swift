import Foundation
import PhononTTS

/// Carrega o Phonon 40m-pt (vozes brasileiras) uma vez e gera um trecho por vez, fora da thread principal.
/// O modelo convertido para Core ML vem na pasta `Models` do app (veja o README).
final class Voice {
    static let shared = Voice()
    static let sampleRate = Int(Phonon.sampleRate)
    static let defaultVoice = "Manuela-Lu"
    static let voices = ["Manuela-Lu", "Isadora", "Débora", "Rafaela", "Clarice", "Flávia",
                         "Davi", "Igor", "Kauã", "Vitor", "Otávio", "Marcelo"]

    private let queue = DispatchQueue(label: "voz.phonon", qos: .userInitiated)
    private var tts: Phonon?

    func preload() { queue.async { _ = self.load() } }

    /// Só guarda o sucesso: se a carga falhar (memória apertada, por exemplo), o próximo pedido tenta de novo.
    /// A primeira carga depois de instalar compila o modelo para o aparelho (uns 10 s); as seguintes levam ~0,6 s.
    private func load() -> Result<Phonon, Error> {
        if let tts { return .success(tts) }
        let r = Result {
            try Self.wait {
                guard let bundled = Bundle.main.url(forResource: "Models", withExtension: nil) else {
                    throw PhononError(description: "pasta Models ausente no app")
                }
                let dir = try PhononModels.install(bundled: bundled)
                do {
                    return try await Phonon.load(models: dir, language: .portuguese)
                } catch {
                    log.error("Neural Engine falhou, usando o processador: \(String(describing: error), privacy: .public)")
                    return try await Phonon.load(models: dir, language: .portuguese, computeUnit: .cpu)
                }
            }
        }
        if case .success(let t) = r { tts = t }
        return r
    }

    /// Gera o áudio fora da thread principal. `isCancelled` evita gastar o modelo com um trecho que já foi largado;
    /// mesmo assim `completion` é sempre chamado, para quem pediu limpar o estado da tarefa.
    func samples(text: String, voice: String, isCancelled: @escaping () -> Bool,
                 completion: @escaping (Result<[Float], Error>) -> Void) {
        queue.async {
            if isCancelled() { return completion(.failure(CancellationError())) }
            completion(self.load().flatMap { tts in
                // a primeira carga compila o modelo (~10 s): o trecho pode ter sido largado nesse meio-tempo
                if isCancelled() { return .failure(CancellationError()) }
                return Result {
                    try Self.wait {
                        // nomes com acento podem vir em outra forma Unicode do bundle: compara normalizado
                        let key = voice.precomposedStringWithCanonicalMapping
                        guard let v = tts.voices.first(where: { $0.precomposedStringWithCanonicalMapping == key }) else {
                            throw PhononError(description: "voz desconhecida: \(voice)")
                        }
                        if v != tts.voice { try await tts.setVoice(v) }
                        let t0 = Date()
                        let out = try await tts.synthesize(text)
                        let secs = Double(out.count) / Phonon.sampleRate, took = Date().timeIntervalSince(t0)
                        log.info("voz: \(secs, format: .fixed(precision: 1), privacy: .public)s de áudio em \(took, format: .fixed(precision: 2), privacy: .public)s")
                        return out
                    }
                }
            })
        }
    }

    /// O mesmo, já em WAV (rota `/tts`, usada pela página quando não há o player nativo).
    func wav(text: String, voice: String, isCancelled: @escaping () -> Bool,
             completion: @escaping (Result<Data, Error>) -> Void) {
        samples(text: text, voice: voice, isCancelled: isCancelled) { completion($0.map(Self.wav)) }
    }

    /// WAV PCM 16 bits mono.
    static func wav(_ samples: [Float]) -> Data {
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

    /// Roda uma chamada async do Phonon e espera, dentro da fila serial da voz (nunca na main).
    private static func wait<T>(_ op: @escaping () async throws -> T) throws -> T {
        let box = WaitBox<T>(), done = DispatchSemaphore(value: 0)
        Task.detached {
            do { box.result = .success(try await op()) } catch { box.result = .failure(error) }
            done.signal()
        }
        done.wait()
        return try box.result!.get()
    }
}

private final class WaitBox<T>: @unchecked Sendable { var result: Result<T, Error>? }
