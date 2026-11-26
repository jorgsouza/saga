import Foundation
import KokoroPT

/// Carrega o Kokoro uma vez, fora da thread principal, e gera um trecho por vez.
final class Voice {
    static let shared = Voice()
    private let queue = DispatchQueue(label: "voz.kokoro", qos: .userInitiated)
    private var tts: KokoroTTS?

    func preload() { queue.async { _ = self.load() } }

    /// Só guarda o sucesso: se a carga falhar (memória apertada, por exemplo), o próximo pedido tenta de novo.
    private func load() -> Result<KokoroTTS, Error> {
        if let tts { return .success(tts) }
        let r = Result { try KokoroTTS(resources: Bundle.main.resourceURL!) }
        if case .success(let t) = r { tts = t }
        return r
    }

    /// Gera o WAV fora da thread principal. `isCancelled` evita gastar o modelo com um trecho que a página já largou;
    /// mesmo assim `completion` é sempre chamado, para quem pediu limpar o estado da tarefa.
    func wav(text: String, voice: String, isCancelled: @escaping () -> Bool,
             completion: @escaping (Result<Data, Error>) -> Void) {
        queue.async {
            if isCancelled() { return completion(.failure(CancellationError())) }
            completion(self.load().flatMap { tts in Result { try tts.wav(text, voice: voice) } })
        }
    }
}
