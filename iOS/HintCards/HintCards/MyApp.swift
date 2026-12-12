// Hint Cards for iPhone/iPad. Replace the contents of the HintCardsApp.swift that Xcode created with this file.
import SwiftUI
import UIKit
import HintCardsCore
import HintVoice

@main
struct HintCardsApp: App {
    @StateObject private var store = CardStore(folder: CardStore.restoredFolder(),
                                               deviceName: UIDevice.current.name)
    @Environment(\.scenePhase) private var phase

    init() {
        // cards without a recording from the Mac are read with Supertonic on the device
        CardAudio.neuralVoice = { text, lang in await SupertonicVoice.audio(text: text, lang: lang) }
        // audio set up once at start, in the background (not on every play)
        CardAudio.prepareSession()
        // Settings → Sound: download / cancel / delete the device voice (never downloaded unasked)
        CardsRootView.voiceSettings = AnyView(VoiceDownloadRow())
        // installed from Xcode with a free Apple ID: the app stops opening after 7 days — warn 2 days before
        if let end = SigningExpiry.date, end.timeIntervalSinceNow < 2 * 86_400 {
            let f = DateFormatter()
            f.dateStyle = .medium
            f.timeStyle = .short
            CardsRootView.notice = L("cards.signing_expires", f.string(from: end))
        }
    }

    var body: some Scene {
        WindowGroup {
            CardsRootView(store: store, allowsFolderChoice: true)
                .onChange(of: phase) { _, now in
                    // pick up cards added on the Mac while the app was in the background
                    if now == .active { store.reload() }
                    // leaving the app: write the last answers and give the sound back
                    if now == .background { store.flushSaves(); CardAudio.shared.endSession() }
                }
        }
    }
}


/// The device voice: an explicit download with size, progress, Wi-Fi check, cancel and delete.
struct VoiceDownloadRow: View {
    @ObservedObject private var download = SupertonicDownload.shared

    var body: some View {
        switch download.state {
        case .notDownloaded:
            Button(L("voice.download", SupertonicDownload.sizeText)) { download.start(allowCellular: false) }
            Text(L("voice.download_note")).font(.caption).foregroundStyle(.secondary)
        case .downloading(let p):
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: p) {
                    Text(L("voice.downloading", Int(p * 100)))
                }
                Button(L("common.cancel"), role: .cancel) { download.cancel() }
            }
        case .ready:
            Label(L("voice.ready"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            Button(L("voice.delete", SupertonicDownload.sizeText), role: .destructive) { download.delete() }
        case .noWiFi:
            Text(L("voice.no_wifi")).font(.callout).foregroundStyle(.orange)
            Button(L("voice.download_cellular", SupertonicDownload.sizeText)) { download.start(allowCellular: true) }
            Button(L("voice.try_wifi_again")) { download.start(allowCellular: false) }
        case .noSpace(let needed):
            Text(L("voice.no_space", needed)).font(.callout).foregroundStyle(.orange)
            Button(L("voice.try_again")) { download.start(allowCellular: false) }
        case .failed(let message):
            Text(L("voice.download_failed", message)).font(.callout).foregroundStyle(.orange)
            Button(L("voice.try_again")) { download.start(allowCellular: false) }
        }
    }
}


/// End of the signing profile Xcode put into the app (embedded.mobileprovision); nil in App Store builds.
enum SigningExpiry {
    static var date: Date? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .isoLatin1),
              let start = text.range(of: "<?xml"), let end = text.range(of: "</plist>"),
              start.lowerBound < end.upperBound,
              let plist = try? PropertyListSerialization.propertyList(
                  from: Data(text[start.lowerBound..<end.upperBound].utf8), format: nil) as? [String: Any]
        else { return nil }
        return plist["ExpirationDate"] as? Date
    }
}
