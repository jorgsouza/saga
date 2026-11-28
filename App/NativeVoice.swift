import AVFoundation
import WebKit

/// Toca a leitura no player nativo (AVAudioEngine) em vez do `<audio>` da página.
/// Cada trecho vira um buffer agendado logo atrás do anterior: sem o estalo de trocar de arquivo,
/// sem depender do WebKit para tocar e com a tela bloqueada.
///
/// Página → app (`webkit.messageHandlers.voice`): {cmd: speak|add|pause|resume|stop|rate|voice, lines:[{id,text}], voice, rate}
/// App → página (`window.nativeVoiceEvent`): {type: state, state, reason} | {type: line, id} | {type: toast, text}
final class NativeVoice: NSObject, WKScriptMessageHandler {
    weak var web: WKWebView?
    static let ahead = 2  // trechos prontos além do que está tocando

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let pitch = AVAudioUnitTimePitch()  // velocidade sem mudar o tom
    private let format = AVAudioFormat(standardFormatWithSampleRate: Double(Voice.sampleRate), channels: 1)!

    // Estado: só tocado na main.
    private var lines: [(id: String, text: String)] = []
    private var nextToGenerate = 0
    private var scheduled: [String] = []  // ids agendados em ordem; o primeiro é o que toca agora
    private var generating = false
    private var gen = 0                    // muda a cada speak/stop: resultados antigos são ignorados
    private var state = "idle"
    private var voice = Voice.defaultVoice
    private var fails = 0

    override init() {
        super.init()
        engine.attach(node)
        engine.attach(pitch)
        engine.connect(node, to: pitch, format: format)
        engine.connect(pitch, to: engine.mainMixerNode, format: format)
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted(_:)),
                                               name: AVAudioSession.interruptionNotification, object: nil)
        // Fone tirado ou trocado: o sistema para o engine; pausa e a pessoa continua com o botão.
        NotificationCenter.default.addObserver(self, selector: #selector(routeChanged),
                                               name: .AVAudioEngineConfigurationChange, object: engine)
    }

    // MARK: página → app

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let cmd = body["cmd"] as? String else { return }
        if let v = body["voice"] as? String, Voice.voices.contains(v) { voice = v }
        if let r = body["rate"] as? Double { pitch.rate = Float(min(max(r, 0.5), 2)) }
        switch cmd {
        case "speak": speak(parse(body["lines"]))
        case "add": add(parse(body["lines"]))
        case "pause": pause()
        case "resume": resume()
        case "stop": stop(); release(); emitState("idle", "stopped")
        default: break  // rate e voice já aplicados acima
        }
    }

    /// Valida o que vem da página (trust boundary): id e texto como string, texto com tamanho limitado.
    private func parse(_ raw: Any?) -> [(id: String, text: String)] {
        ((raw as? [[String: Any]]) ?? []).compactMap { l in
            guard let id = l["id"] as? String, let text = l["text"] as? String,
                  !text.isEmpty, text.count <= LocalScheme.maxChars else { return nil }
            return (id, text)
        }
    }

    private func speak(_ new: [(id: String, text: String)]) {
        stop()
        lines = new
        guard startEngine() else { return }
        node.play()
        emitState("starting")
        pump()
    }

    private func add(_ more: [(id: String, text: String)]) {
        lines += more
        if state == "idle" {
            guard startEngine() else { return }
            node.play()
            emitState("starting")
        }
        pump()
    }

    private func pause() {
        guard state != "idle" else { return }
        node.pause()
        emitState("paused")
    }

    private func resume() {
        guard state == "paused", startEngine() else { return }
        node.play()
        emitState(scheduled.isEmpty ? "starting" : "speaking")
    }

    private func stop() {
        gen += 1
        node.stop()  // chama os completion handlers pendentes; o gen novo faz com que sejam ignorados
        lines = []; nextToGenerate = 0; scheduled = []; fails = 0
    }

    /// Leitura acabou: devolve o áudio para outros apps e para o engine (bateria).
    private func release() {
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func startEngine() -> Bool {
        if engine.isRunning { return true }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try engine.start()
            return true
        } catch {
            log.error("player nativo não iniciou: \(String(describing: error), privacy: .public)")
            stop()
            emitState("idle", "upstream_error")
            return false
        }
    }

    // MARK: geração e fila

    /// Gera o próximo trecho se houver espaço na fila. Um por vez: o modelo atende um pedido por vez.
    private func pump() {
        guard !generating, nextToGenerate < lines.count, scheduled.count <= Self.ahead else { return finishIfDone() }
        generating = true
        let g = gen, line = lines[nextToGenerate]
        Voice.shared.samples(text: line.text, voice: voice, isCancelled: { [weak self] in
            DispatchQueue.main.sync { self?.gen != g }
        }) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.generating = false
                guard g == self.gen else { return self.pump() }  // largado por stop/speak: atende a leitura nova
                self.nextToGenerate += 1
                switch result {
                case .success(let samples):
                    self.fails = 0
                    self.schedule(line.id, samples, g)
                case .failure(let error):
                    log.error("trecho \(line.id, privacy: .public) falhou: \(String(describing: error), privacy: .public)")
                    self.fails += 1
                    if self.fails >= 3 { self.stop(); return self.emitState("idle", "upstream_error") }
                    self.emit(["type": "toast", "text": "Um trecho não pôde ser lido e foi pulado."])
                }
                self.pump()
            }
        }
    }

    private func schedule(_ id: String, _ raw: [Float], _ g: Int) {
        guard !raw.isEmpty else { return }  // trecho sem fala (só símbolos): segue para o próximo
        var s = raw
        let fade = min(240, s.count / 2)  // 10 ms de entrada e saída: corta o "tec" nas emendas
        for k in 0..<fade {
            let f = Float(k) / Float(fade)
            s[k] *= f
            s[s.count - 1 - k] *= f
        }
        s += [Float](repeating: 0, count: Voice.sampleRate * 15 / 100)  // respiro de 150 ms entre parágrafos
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(s.count)) else { return }
        buf.frameLength = buf.frameCapacity
        s.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: s.count) }

        let first = scheduled.isEmpty
        scheduled.append(id)
        node.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async { self?.played(g) }
        }
        if first { started(id) }
    }

    private func started(_ id: String) {
        emit(["type": "line", "id": id])
        if state != "paused" { emitState("speaking") }
    }

    private func played(_ g: Int) {
        guard g == gen, !scheduled.isEmpty else { return }
        scheduled.removeFirst()
        if let id = scheduled.first { started(id) }
        pump()
        if scheduled.isEmpty && state == "speaking" { emitState("starting") }  // esperando o modelo
    }

    private func finishIfDone() {
        if !generating, scheduled.isEmpty, nextToGenerate >= lines.count, state != "idle" {
            release()
            emitState("idle", "completed")
        }
    }

    // MARK: sistema

    /// Ligação ou alarme: pausa, e a pessoa continua com o botão.
    @objc private func interrupted(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
        DispatchQueue.main.async { if self.state == "speaking" || self.state == "starting" { self.pause() } }
    }

    @objc private func routeChanged() {
        // também dispara ao ligar o engine; só pausa se o sistema de fato parou o áudio
        DispatchQueue.main.async {
            if !self.engine.isRunning, self.state == "speaking" || self.state == "starting" { self.pause() }
        }
    }

    // MARK: app → página

    private func emitState(_ s: String, _ reason: String? = nil) {
        state = s
        var e: [String: Any] = ["type": "state", "state": s]
        if let reason { e["reason"] = reason }
        emit(e)
    }

    private func emit(_ event: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: event),
              let json = String(data: data, encoding: .utf8) else { return }
        web?.evaluateJavaScript("window.nativeVoiceEvent && window.nativeVoiceEvent(\(json))")
    }
}
