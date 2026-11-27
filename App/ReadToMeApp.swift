import AVFoundation
import SwiftUI

@main
struct ReadToMeApp: App {
    init() {
        // Toca mesmo com a chave de silêncio ligada e continua com a tela bloqueada.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        Voice.shared.preload()
    }

    var body: some Scene {
        WindowGroup {
            ReaderView().ignoresSafeArea()  // a página cuida das bordas (env(safe-area-inset-*)); a abertura cobre a tela toda
        }
    }
}
