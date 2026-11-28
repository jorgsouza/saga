import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// A Estante (a mesma página do Mac) num WKWebView, servida pelo `LocalScheme`.
struct ReaderView: UIViewRepresentable {
    func makeCoordinator() -> ReaderBridge { ReaderBridge() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(context.coordinator.scheme, forURLScheme: LocalScheme.scheme)
        config.userContentController.add(context.coordinator, name: "pickEpub")
        config.userContentController.add(context.coordinator.voice, name: "voice")
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .default()  // livros e posição de leitura ficam salvos no app
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .systemBackground
        web.scrollView.contentInsetAdjustmentBehavior = .never
        #if DEBUG
        web.isInspectable = true  // permite inspecionar pelo Safari do Mac
        #endif
        context.coordinator.web = web
        context.coordinator.voice.web = web
        web.load(URLRequest(url: LocalScheme.home))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}
}

/// "Adicionar EPUB" com o seletor de documentos do iOS: no WKWebView o `<input type=file>` não abre.
/// O arquivo escolhido fica disponível em `readtome://app/picked/<id>` e a página o busca de lá.
final class ReaderBridge: NSObject, WKScriptMessageHandler, UIDocumentPickerDelegate {
    let scheme = LocalScheme()
    let voice = NativeVoice()
    weak var web: WKWebView?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        log.info("mensagem da página: \(message.name, privacy: .public)")
        guard message.name == "pickEpub", let presenter = web?.window?.rootViewController else {
            log.error("sem janela para mostrar o seletor")
            return
        }
        let types = [UTType("org.idpf.epub-container"), UTType(filenameExtension: "epub")].compactMap { $0 }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types.isEmpty ? [.data] : types, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = self
        var top = presenter
        while let next = top.presentedViewController { top = next }
        top.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        // asCopy: os arquivos já são cópias no tmp do app; o LocalScheme apaga cada um depois de entregar.
        let list = urls.map { ["name": $0.lastPathComponent, "url": "/picked/\(scheme.register($0))"] }
        guard let json = try? JSONSerialization.data(withJSONObject: list), let arg = String(data: json, encoding: .utf8) else { return }
        web?.evaluateJavaScript("window.receiveNativeFiles && window.receiveNativeFiles(\(arg))")
    }
}
