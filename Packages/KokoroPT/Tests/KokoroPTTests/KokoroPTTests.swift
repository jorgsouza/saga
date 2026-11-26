import KokoroPT
import XCTest

/// Roda no simulador do iPhone. Compara com o gabarito gerado pelo Kokoro em Python (tools/prepare_assets.py).
final class KokoroPTTests: XCTestCase {
    struct Case: Decodable {
        struct Chunk: Decodable { let graphemes: String; let phonemes: String; let ids: [Int64] }
        let text: String
        let chunks: [Chunk]
    }

    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()  // Tests/KokoroPTTests
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    /// Recursos copiados para um caminho com mais de 200 caracteres, como o do app no simulador:
    /// o espeak-ng original só aceita 160 e encerrava o app (compilado com N_PATH_HOME=1024).
    static let resources: URL = {
        let src = repo.appendingPathComponent("Resources")
        let deep = FileManager.default.temporaryDirectory
            .appendingPathComponent(String(repeating: "caminho-bem-longo-", count: 10), isDirectory: true)
        try? FileManager.default.removeItem(at: deep)
        try! FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        try! FileManager.default.copyItem(at: src.appendingPathComponent("espeak-ng-data"), to: deep.appendingPathComponent("espeak-ng-data"))
        try! FileManager.default.createSymbolicLink(at: deep.appendingPathComponent("kokoro"), withDestinationURL: src.appendingPathComponent("kokoro"))
        precondition(deep.appendingPathComponent("espeak-ng-data").path.count > 200)
        return deep
    }()
    static let tts: KokoroTTS = try! KokoroTTS(resources: resources)

    func testFonemasIguaisAoKokoroEmPython() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "ptbr", withExtension: "json", subdirectory: "Fixtures"))
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
        var failures = 0
        for c in cases {
            let got = Self.tts.phonemeChunks(c.text)
            let ok = got.map(\.text) == c.chunks.map(\.graphemes) && got.map(\.phonemes) == c.chunks.map(\.phonemes)
                && got.map(\.ids) == c.chunks.map(\.ids)
            if !ok {
                failures += 1
                XCTFail("""
                texto: \(c.text.debugDescription)
                esperado: \(c.chunks.map(\.phonemes))
                obtido:   \(got.map(\.phonemes))
                trechos esperados: \(c.chunks.map(\.graphemes))  obtidos: \(got.map(\.text))
                """)
            }
        }
        print("fonemas: \(cases.count - failures)/\(cases.count) casos iguais ao Python")
    }

    func testGeraAudioDaFrase() throws {
        let text = "Era quase meia-noite quando Helena fechou o caderno. Lá fora, a chuva de novembro batia devagar na janela."
        let t0 = Date()
        let audio = try Self.tts.synthesize(text, voice: "pf_dora")
        let seconds = Double(audio.count) / Double(KokoroTTS.sampleRate)
        let elapsed = Date().timeIntervalSince(t0)
        print(String(format: "áudio: %.2fs em %.2fs (%.1fx tempo real)", seconds, elapsed, seconds / elapsed))
        XCTAssertEqual(seconds, 6.55, accuracy: 0.35, "duração bem diferente da referência em Python (6,55 s)")
        let rms = sqrt(audio.reduce(0) { $0 + $1 * $1 } / Float(audio.count))
        XCTAssertGreaterThan(rms, 0.01, "áudio praticamente mudo")
        let out = Self.repo.appendingPathComponent("tools/out/swift_pf_dora.wav")
        try KokoroTTS.wav(audio).write(to: out)
    }

    func testVozDesconhecidaFalha() {
        XCTAssertThrowsError(try Self.tts.synthesize("Oi.", voice: "hacker"))
    }

    func testWavTemCabecalhoCerto() {
        let d = KokoroTTS.wav([0, 0.5, -0.5, 2])  // 2 fica limitado a 1
        XCTAssertEqual(d.count, 44 + 8)
        XCTAssertEqual(String(decoding: d.prefix(4), as: UTF8.self), "RIFF")
        let last = d.suffix(2).withUnsafeBytes { $0.loadUnaligned(as: Int16.self) }
        XCTAssertEqual(last, 32767)
    }
}
