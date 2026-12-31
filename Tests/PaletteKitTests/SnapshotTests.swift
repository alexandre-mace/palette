import AppKit
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import PaletteKit

/// Dessine chaque écran dans un PNG, avec un historique inventé : `PALETTE_SNAPSHOTS=<dossier> swift test --filter Snapshot`.
final class SnapshotTests: XCTestCase {
    func testScreens() throws {
        guard let out = ProcessInfo.processInfo.environment["PALETTE_SNAPSHOTS"] else { throw XCTSkip("PALETTE_SNAPSHOTS absent") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try ClipStore(folder: folder)
        let usage = Usage(file: folder.appendingPathComponent("usage.json"))
        let samples: [(String, Double)] = [
            ("Bonjour,\n\nVoici le compte rendu de la réunion.", 30), ("moi@exemple.fr", 26), ("rgb(12, 120, 220)", 25),
            ("npm run build && npm test", 3), ("https://lucide.dev/icons/arrow-right", 2), ("#ff8800", 1), ("const total = items.reduce((a, b) => a + b, 0)", 0),
        ]
        for (text, hours) in samples {
            try store.add(NewClip(kind: .of(text), text: text, app: "com.apple.Notes"), now: Date(timeIntervalSinceNow: -hours * 3_600))
        }
        let icon = NSBitmapImageRep(data: NSWorkspace.shared.icon(forFile: "/System/Applications/Notes.app").tiffRepresentation!)!
        try store.add(NewClip(kind: .image, png: icon.representation(using: .png, properties: [:]), pixelSize: CGSize(width: 512, height: 512), app: "com.apple.Notes"))
        try store.add(NewClip(kind: .file, text: "/Applications\n/System"))
        try store.setPinned(store.clips.last!.id, true)
        for key in ["app:/System/Applications/Messages.app", "app:/System/Applications/Mail.app", "setting:com.apple.settings.Storage", "emoji:👍", "emoji:🔥", "lucide:arrow-right"] {
            usage.record(key)
        }

        let pins = Pins(file: folder.appendingPathComponent("pins.json"))
        ["app:/System/Applications/Notes.app", "setting:com.apple.settings.Storage"].forEach(pins.toggle)
        let model = PaletteModel(store: store, usage: usage, pins: pins)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        model.findFiles = { query, _, _, then in
            guard query != "zz" else { return then([]) }
            then([("Documents/Mémoire de fin d'études, version relue et corrigée avant impression.pdf", UTType.pdf), ("Documents/Clients/2026/Trimestre 4/Menus", .folder),
                  ("Library/Mobile Documents/com~apple~CloudDocs/Photos/mer.jpg", .jpeg)]
                .map { FileSearch.item(.init(url: URL(fileURLWithPath: home + "/" + $0.0), type: $0.1, date: Date())) })
        }
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let panel = PalettePanel(model: model)
            panel.appearance = NSAppearance(named: appearance)
            panel.setFrameOrigin(NSPoint(x: -5_000, y: -5_000))
            panel.orderFrontRegardless()
            model.measure = { $0(Speed(json: Data(#"{"dl_throughput": 263307104, "ul_throughput": 8765440, "base_rtt": 17.1}"#.utf8))) }
            model.translate = { _, _, _ in "J'ai relu la page : il reste deux liens cassés, et le titre dépasse sur mobile." }
            for (name, mode, query, moves) in [
                ("traduire", Mode.translate, "I proofread the page: two links are still broken, and the title overflows on mobile.", 0), ("traduire-vide", .translate, "", 0), ("debit", .speed, "", 0),
                ("desinstaller", .uninstall, "di", 0), ("desinstaller-detail", .uninstall, "", 3), ("desinstaller-jetee", .uninstall, "", 0), ("root", .root, "", 0), ("root-recherche", .root, "me", 1), ("root-fichier", .root, "mém", 1), ("root-calcul", .root, "1250 x 3 + 20%", 0), ("root-rien", .root, "zz", 0), ("clipboard", .clipboard, "", 1), ("clipboard-image", .clipboard, "", 2),
                ("clipboard-couleur", .clipboard, "ff88", 0), ("clipboard-vide", .clipboard, "zzz", 0),
                ("emoji", .emoji, "", 1), ("emoji-recherche", .emoji, "coeur", 0), ("lucide", .lucide, "", 2), ("lucide-recherche", .lucide, "arrow", 0),
            ] {
                model.open(mode)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
                model.query = query
                if name == "desinstaller-detail" {
                    let library = NSHomeDirectory() + "/Library/"
                    model.present(AppIdentity(url: URL(fileURLWithPath: "/System/Applications/Chess.app"), id: "com.fusee.macos", title: "Fusée"), size: 210_000_000, items: [
                        Leftover(url: URL(fileURLWithPath: library + "Application Support/com.fusee.macos"), place: "Données", sure: true, size: 509_000_000),
                        Leftover(url: URL(fileURLWithPath: library + "Caches/com.fusee.macos"), place: "Caches", sure: true, size: 70_000_000),
                        Leftover(url: URL(fileURLWithPath: library + "Group Containers/AB12CD34EF.com.fusee.macos.shared"), place: "Données partagées", sure: true),
                        Leftover(url: URL(fileURLWithPath: "/Library/LaunchDaemons/com.fusee.macos.helper.plist"), place: "Démarrage", sure: true, size: 4_000),
                        Leftover(url: URL(fileURLWithPath: NSHomeDirectory() + "/.config/fusee"), place: "Réglages", sure: false, size: 156_000_000),
                        Leftover(url: URL(fileURLWithPath: "/Applications/Fusée.app"), place: "Trousseau", sure: false,
                                 keys: [KeychainKey(service: "Fusée", account: "a"), KeychainKey(service: "com.fusee.macos", account: "b")]),
                    ])
                }
                if name == "desinstaller-jetee" {
                    let library = NSHomeDirectory() + "/Library/"
                    var app = AppIdentity(url: URL(fileURLWithPath: "/Applications/Fusée.app"), id: "com.fusee.macos", title: "Fusée")
                    app.trashed = URL(fileURLWithPath: "/System/Applications/Chess.app")
                    let items = [("Application Support/com.fusee.macos", "Données", 509_000_000), ("Caches/com.fusee.macos", "Caches", 70_000_000), ("Preferences/com.fusee.macos.plist", "Réglages", 4_000)]
                        .map { Leftover(url: URL(fileURLWithPath: library + $0.0), place: $0.1, sure: true, size: Int64($0.2)) }
                    model.offer(Removal(app: app, items: items, checked: Set(items.map(\.id)), state: .ready))
                }
                if mode == .translate { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5)) }
                for _ in 0 ..< moves { _ = model.handle(.down) }
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
                let view = panel.contentView!
                let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: image)
                try image.representation(using: .png, properties: [:])!
                    .write(to: URL(fileURLWithPath: out).appendingPathComponent("\(name)-\(appearance == .aqua ? "clair" : "sombre").png"))
            }
            panel.orderOut(nil)
            let small: [(String, AnyView, NSSize)] = [
                ("couleur", AnyView(ToastView(text: "#FF8800 copié", color: .orange).padding(20)), NSSize(width: 260, height: 90)),
                ("clavier", AnyView(KeyboardLockView(lock: KeyboardLock())), NSSize(width: 900, height: 560)),
            ]
            for (name, view, size) in small {
                let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -5_000, y: -5_000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: appearance)
                window.contentView = NSHostingView(rootView: view)
                window.orderFrontRegardless()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
                let content = window.contentView!, image = content.bitmapImageRepForCachingDisplay(in: content.bounds)!
                content.cacheDisplay(in: content.bounds, to: image)
                try image.representation(using: .png, properties: [:])!
                    .write(to: URL(fileURLWithPath: out).appendingPathComponent("\(name)-\(appearance == .aqua ? "clair" : "sombre").png"))
                window.orderOut(nil)
            }
        }
    }
}
