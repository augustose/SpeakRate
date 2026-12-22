import Cocoa
import SwiftUI
import Translation
import NaturalLanguage

/// A target language offered in the "Translate To" menu.
struct TargetLanguage {
    let code: String   // BCP-47 / ISO code understood by Locale.Language
    let label: String
}

let targetLanguages: [TargetLanguage] = [
    TargetLanguage(code: "es", label: "Español"),
    TargetLanguage(code: "en", label: "English"),
    TargetLanguage(code: "fr", label: "Français"),
    TargetLanguage(code: "pt", label: "Português"),
    TargetLanguage(code: "it", label: "Italiano"),
    TargetLanguage(code: "de", label: "Deutsch"),
]

/// Observable bridge between AppKit code and SwiftUI's `translationTask`,
/// which is the only way to obtain a TranslationSession (and to let macOS
/// show its one-time language download prompt).
final class TranslationHost: ObservableObject {
    @Published var configuration: TranslationSession.Configuration?
    var pendingText: String = ""
    var completion: ((String?) -> Void)?
}

struct TranslationHostView: View {
    @ObservedObject var host: TranslationHost

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .translationTask(host.configuration) { session in
                let text = host.pendingText
                let done = host.completion
                host.completion = nil
                do {
                    let response = try await session.translate(text)
                    await MainActor.run { done?(response.targetText) }
                } catch {
                    await MainActor.run { done?(nil) }
                }
            }
    }
}

/// Translates text on-device with Apple's Translation framework.
final class Translator {
    static let shared = Translator()

    private let host = TranslationHost()
    private var window: NSWindow?

    var targetCode: String {
        get { UserDefaults.standard.string(forKey: "targetLanguage") ?? "es" }
        set { UserDefaults.standard.set(newValue, forKey: "targetLanguage") }
    }

    var targetLabel: String {
        targetLanguages.first { $0.code == targetCode }?.label ?? targetCode
    }

    /// Hosts the SwiftUI view in a tiny transparent window so macOS can
    /// attach its download prompt to it when a language pack is missing.
    private func ensureWindow() {
        guard window == nil else { return }
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
            styleMask: [.borderless], backing: .buffered, defer: false)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.alphaValue = 0.01
        win.ignoresMouseEvents = true
        win.level = .floating
        win.collectionBehavior = [.canJoinAllSpaces, .stationary]
        win.contentView = NSHostingView(rootView: TranslationHostView(host: host))
        win.orderFrontRegardless()
        window = win
    }

    /// Calls `completion` on the main thread with the translated text,
    /// the original text if it is already in the target language,
    /// or nil on failure.
    func translate(_ text: String, completion: @escaping (String?) -> Void) {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let detected = recognizer.dominantLanguage?.rawValue ?? "en"
        let sourceBase = detected.split(separator: "-").first.map(String.init) ?? detected
        if sourceBase == targetCode {
            completion(text)
            return
        }

        ensureWindow()
        host.pendingText = text
        host.completion = completion
        let source = Locale.Language(identifier: detected)
        let target = Locale.Language(identifier: targetCode)
        if var current = host.configuration,
           current.source == source, current.target == target {
            current.invalidate()
            host.configuration = current
        } else {
            host.configuration = TranslationSession.Configuration(source: source, target: target)
        }
    }
}
