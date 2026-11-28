import Foundation
import OSLog
import WebKit

let log = Logger(subsystem: "br.dev.jorgesouza.readtome", category: "voz")

/// "Servidor" interno em `readtome://app/`, com as mesmas rotas do server.py do Mac:
/// `/` (a Estante), `GET /tts/health` e `POST /tts` {text, voice} → audio/wav.
/// A voz é o Phonon (App/Voice.swift).
final class LocalScheme: NSObject, WKURLSchemeHandler {
    static let scheme = "readtome"
    static let home = URL(string: "\(scheme)://app/")!
    static let maxChars = 2000

    private var cancelled = Set<ObjectIdentifier>()  // tarefas que o WebView largou; só tocada na main
    private var picked: [String: URL] = [:]           // EPUBs escolhidos no seletor nativo, entregues uma vez

    /// Guarda um arquivo escolhido e devolve o id para a página buscar em `/picked/<id>`.
    func register(_ file: URL) -> String {
        let id = UUID().uuidString
        picked[id] = file
        return id
    }
    private let skeleton = #"<!doctype html><html><head><meta charset="utf-8">"#
        + #"<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"></head><body>"#

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let path = task.request.url?.path ?? "/"
        log.info("\(task.request.httpMethod ?? "?", privacy: .public) \(path, privacy: .public) body=\(task.request.httpBody?.count ?? -1, privacy: .public)")
        switch (task.request.httpMethod ?? "GET", path) {
        case ("GET", "/"), ("GET", "/index.html"):
            guard let url = Bundle.main.url(forResource: "estante-falante", withExtension: "html"),
                  let page = try? String(contentsOf: url, encoding: .utf8) else { return fail(task, 500, "página ausente") }
            // A biblioteca de EPUB vai junto no app: funciona sem internet.
            var html = page.replacingOccurrences(of: "https://cdnjs.cloudflare.com/ajax/libs/jszip/3.10.1/jszip.min.js", with: "/jszip.min.js")
            // CSP com nonce: só o <script> da própria página roda. Script que um EPUB tente injetar
            // (onerror, javascript:, <script>) fica bloqueado mesmo que escape da limpeza, e nada sai para a internet.
            let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "")
            html = html.replacingOccurrences(of: "<script>", with: "<script nonce=\"\(nonce)\">")
            let csp = "default-src 'self' readtome:; script-src 'self' readtome: 'nonce-\(nonce)'; "
                + "style-src 'self' 'unsafe-inline'; font-src data:; "
                + "img-src 'self' readtome: blob: data:; media-src 'self' readtome: blob:; connect-src 'self' readtome:; "
                + "frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'"
            respond(task, 200, Data((skeleton + html + "</body></html>").utf8), "text/html; charset=utf-8",
                    extra: ["Content-Security-Policy": csp])
        case ("GET", "/jszip.min.js"):
            guard let url = Bundle.main.url(forResource: "jszip.min", withExtension: "js"),
                  let js = try? Data(contentsOf: url) else { return fail(task, 404, "jszip ausente") }
            respond(task, 200, js, "text/javascript; charset=utf-8")
        case ("GET", "/saga-abertura.webp"):
            guard let url = Bundle.main.url(forResource: "saga-abertura", withExtension: "webp"),
                  let img = try? Data(contentsOf: url) else { return fail(task, 404, "abertura ausente") }
            respond(task, 200, img, "image/webp")
        case ("GET", "/tts/health"):
            // montado à mão: dicionário não guarda ordem, e o menu da página segue a ordem das chaves
            let q = { (s: String) in String(decoding: (try? JSONEncoder().encode(s)) ?? Data("\"\"".utf8), as: UTF8.self) }
            let voices = Voice.voices.map { "\(q($0)):\(q($0))" }.joined(separator: ",")
            let body = "{\"ok\":true,\"voices\":{\(voices)},\"default\":\(q(Voice.defaultVoice))}"
            respond(task, 200, Data(body.utf8), "application/json")
        case ("POST", "/tts"):
            synthesize(task)
        case ("GET", _) where path.hasPrefix("/picked/"):
            let id = String(path.dropFirst("/picked/".count))
            guard let file = picked.removeValue(forKey: id), let data = try? Data(contentsOf: file) else {
                return fail(task, 404, "arquivo não encontrado")
            }
            try? FileManager.default.removeItem(at: file)
            respond(task, 200, data, "application/epub+zip")
        default:
            fail(task, 404, "não encontrado")
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        cancelled.insert(ObjectIdentifier(task))
    }

    private func synthesize(_ task: WKURLSchemeTask) {
        guard let body = task.request.httpBody,
              let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let text = (json["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return fail(task, 400, "texto vazio ou JSON inválido")
        }
        guard text.count <= Self.maxChars else { return fail(task, 400, "texto acima de \(Self.maxChars) caracteres") }
        let voice = (json["voice"] as? String).flatMap { Voice.voices.contains($0) ? $0 : nil } ?? Voice.defaultVoice
        let id = ObjectIdentifier(task)
        Voice.shared.wav(text: text, voice: voice, isCancelled: { [weak self] in
            DispatchQueue.main.sync { self?.cancelled.contains(id) ?? true }
        }) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success(let wav): self.respond(task, 200, wav, "audio/wav")
                case .failure(let error): self.fail(task, 500, "falha ao gerar voz: \(error)")
                }
            }
        }
    }

    private func fail(_ task: WKURLSchemeTask, _ code: Int, _ message: String) {
        respond(task, code, Data(message.utf8), "text/plain; charset=utf-8")
    }

    /// Responde só se o WebView ainda quer a tarefa (responder depois do `stop` derruba o app).
    private func respond(_ task: WKURLSchemeTask, _ code: Int, _ data: Data, _ type: String, extra: [String: String] = [:]) {
        let id = ObjectIdentifier(task)
        if cancelled.remove(id) != nil { return }
        let headers = ["Content-Type": type, "Content-Length": String(data.count), "Cache-Control": "no-store"]
            .merging(extra) { a, _ in a }
        guard let url = task.request.url,
              let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
        log.info("resposta \(code, privacy: .public) \(url.path, privacy: .public) \(data.count, privacy: .public) bytes")
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }
}
