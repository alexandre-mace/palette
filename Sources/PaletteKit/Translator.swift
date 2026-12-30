// La traduction, faite sur le Mac par macOS : rien ne part sur Internet.
import AppKit
import NaturalLanguage
import Translation

struct Translated: Equatable {
    enum State: Equatable { case waiting, done(String), failed(String) }

    let text: String
    let from: String
    let to: String
    var state = State.waiting
}

enum Translator {
    struct Failure: Error { let message: String }

    /// Le français va vers l'anglais, toute autre langue vers le français.
    static func direction(of text: String) -> (from: String, to: String) {
        let text = String(text.prefix(1_000)), recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        // Un mot seul ne suffit pas à reconnaître une troisième langue : « shelf » passerait pour de l'islandais.
        if text.count >= 12, let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first,
           confidence > 0.8, language != .french, language != .english {
            return (language.rawValue, "fr")
        }
        recognizer.reset()
        recognizer.languageConstraints = [.french, .english]
        recognizer.processString(text)
        return recognizer.dominantLanguage == .french ? ("fr", "en") : ("en", "fr")
    }

    static func name(_ language: String) -> String {
        let name = Locale(identifier: "fr_FR").localizedString(forIdentifier: language) ?? language
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    static func translate(_ text: String, from: String, to: String) async throws -> String {
        guard #available(macOS 26.0, *) else { throw Failure(message: "La traduction demande macOS 26") }
        let source = Locale.Language(identifier: from), target = Locale.Language(identifier: to)
        let session: TranslationSession, status: LanguageAvailability.Status
        if #available(macOS 26.4, *) {
            status = await LanguageAvailability(preferredStrategy: .highFidelity).status(from: source, to: target)
            session = TranslationSession(installedSource: source, target: target, preferredStrategy: .highFidelity)
        } else {
            status = await LanguageAvailability().status(from: source, to: target)
            session = TranslationSession(installedSource: source, target: target)
        }
        switch status {
        case .installed: return try await session.translate(text).targetText
        case .supported:
            throw Failure(message: "\(name(from)) vers \(name(to).lowercased()) : langue à télécharger dans "
                + "Réglages Système, Langue et région, « Langues pour la traduction… »")
        default: throw Failure(message: "macOS ne traduit pas cette langue : \(name(from).lowercased())")
        }
    }

    /// La même phrase dans Google Traduction, seulement quand on le demande.
    static func googleURL(_ item: Translated) -> URL? {
        var parts = URLComponents(string: "https://translate.google.com/")
        parts?.queryItems = [.init(name: "sl", value: item.from), .init(name: "tl", value: item.to),
                             .init(name: "op", value: "translate"), .init(name: "text", value: item.text)]
        // Un plus laissé tel quel se lirait comme une espace.
        let query = parts?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        parts?.percentEncodedQuery = query
        return parts?.url
    }

    /// Le texte sélectionné dans l'app du dessous. Certaines apps ne le donnent pas : le champ s'ouvre alors vide.
    static func selectedText() -> String? {
        guard Paster.allowed, let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.25)
        var focused: CFTypeRef?, text: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        AXUIElementSetMessagingTimeout(focused as! AXUIElement, 0.25)
        guard AXUIElementCopyAttributeValue(focused as! AXUIElement, kAXSelectedTextAttribute as CFString, &text) == .success
        else { return nil }
        return (text as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
