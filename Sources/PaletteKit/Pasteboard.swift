// Le presse-papiers de macOS : ce qui y arrive va dans l'historique, ce qu'on choisit y retourne et se
// colle dans l'app d'où l'on vient.
import AppKit
import Vision

final class PasteboardWatcher {
    /// Les conventions de nspasteboard.org : les gestionnaires de mots de passe marquent ainsi leurs copies.
    static let secret: Set<String> = [
        "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
        "com.agilebits.onepassword", "de.petermaurer.TransientPasteboardType",
    ]
    private static let maxText = 1_000_000
    private static let maxFormatting = 2_000_000
    private static let maxImage = 40_000_000

    var onCopy: ((NewClip) -> Void)?
    var isExcluded: ((String) -> Bool)?
    private let board = NSPasteboard.general
    private var seen = NSPasteboard.general.changeCount
    private var timer: Timer?

    /// macOS n'annonce pas les copies : il faut regarder le compteur, ce qui ne lit pas le contenu.
    func start() {
        seen = board.changeCount
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.check() }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Vrai quand l'utilisateur a refusé à l'app la lecture du presse-papiers.
    static var denied: Bool {
        if #available(macOS 15.4, *) { return NSPasteboard.general.accessBehavior == .alwaysDeny }
        return false
    }

    /// Notre propre écriture n'est pas une copie.
    func ignoreCurrent() { seen = board.changeCount }

    private func check() {
        guard board.changeCount != seen else { return }
        seen = board.changeCount
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if let app, isExcluded?(app) == true { return }
        guard var clip = Self.read(board) else { return }
        clip.app = app
        onCopy?(clip)
    }

    static func read(_ board: NSPasteboard) -> NewClip? {
        let types = board.types ?? []
        guard !types.contains(where: { secret.contains($0.rawValue) }) else { return nil }
        let hasImage = types.contains(.png) || types.contains(.tiff)

        // Une capture d'écran arrive avec son fichier temporaire : c'est l'image qui compte. Le Finder,
        // lui, donne le fichier sans l'image.
        if !hasImage, let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            return NewClip(kind: .file, text: urls.map(\.path).joined(separator: "\n"))
        }
        // Un tableur donne le texte et son image : le texte sert plus.
        if let text = board.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !(hasImage && types.contains(.fileURL)) {
            guard text.utf8.count <= maxText else { return nil }
            let formatting = { (type: NSPasteboard.PasteboardType) in
                board.data(forType: type).flatMap { $0.count <= maxFormatting ? $0 : nil }
            }
            return NewClip(kind: .of(text), text: text, rtf: formatting(.rtf), html: formatting(.html))
        }
        guard hasImage, let data = board.data(forType: .png) ?? board.data(forType: .tiff),
              data.count <= maxImage * 4, let rep = NSBitmapImageRep(data: data),
              let png = board.data(forType: .png) ?? rep.representation(using: .png, properties: [:]),
              png.count <= maxImage else { return nil }
        return NewClip(kind: .image, png: png, pixelSize: CGSize(width: rep.pixelsWide, height: rep.pixelsHigh))
    }

    /// Le texte lisible dans une image, sur le Mac. Rappelle sur le fil principal.
    static func recognizeText(_ url: URL, completion: @escaping (String) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["fr-FR", "en-US"]
            try? VNImageRequestHandler(url: url).perform([request])
            let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            DispatchQueue.main.async { completion(text) }
        }
    }
}

enum Paster {
    /// Coller, c'est envoyer ⌘V à l'app du dessous : macOS le réserve aux apps autorisées à contrôler tout
    /// le Mac. Depuis macOS 27.3, `AXIsProcessTrusted` est vrai dès qu'une seule app est autorisée.
    static var allowed: Bool { CGPreflightPostEventAccess() || trusted(prompt: false) }

    /// Demande l'accès à macOS. Le refus est la réponse normale : l'utilisateur répond plus tard.
    static func askPermission() { _ = trusted(prompt: true) }

    private static func trusted(prompt: Bool) -> Bool {
        var options: [CFString: Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): prompt]
        if #available(macOS 27.3, *) {
            options[kAXTrustedCheckOptionTargetBundleIdentifier] = kAXTrustedCheckTargetAllApplications
        }
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    static func write(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }

    /// Faux quand il n'y a rien à coller : l'image a disparu du disque.
    static func write(_ clip: Clip, from store: ClipStore, plain: Bool) -> Bool {
        let board = NSPasteboard.general
        switch clip.kind {
        case .image:
            guard let url = store.imageURL(clip), let png = try? Data(contentsOf: url) else { return false }
            board.clearContents()
            board.setData(png, forType: .png)
            if let tiff = NSBitmapImageRep(data: png)?.tiffRepresentation { board.setData(tiff, forType: .tiff) }
        case .file where !plain:
            board.clearContents()
            board.writeObjects(clip.files.map { $0 as NSURL })
        default:
            write(clip.text)
            guard !plain else { return true }
            let (rtf, html) = store.formatting(clip.id)
            if let rtf { board.setData(rtf, forType: .rtf) }
            if let html { board.setData(html, forType: .html) }
        }
        return true
    }

    static func paste() {
        let source = CGEventSource(stateID: .privateState)
        // La touche V, au même endroit sur un clavier AZERTY et QWERTY.
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }
}
