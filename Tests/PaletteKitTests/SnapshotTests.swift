import AppKit
import SwiftUI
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

        let model = PaletteModel(store: store, usage: usage)
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let panel = PalettePanel(model: model)
            panel.appearance = NSAppearance(named: appearance)
            panel.setFrameOrigin(NSPoint(x: -5_000, y: -5_000))
            panel.orderFrontRegardless()
            for (name, mode, query, moves) in [
                ("root", Mode.root, "", 0), ("root-recherche", .root, "me", 1), ("clipboard", .clipboard, "", 1), ("clipboard-image", .clipboard, "", 2),
                ("clipboard-couleur", .clipboard, "ff88", 0), ("clipboard-vide", .clipboard, "zzz", 0),
                ("emoji", .emoji, "", 1), ("emoji-recherche", .emoji, "coeur", 0), ("lucide", .lucide, "", 2), ("lucide-recherche", .lucide, "arrow", 0),
            ] {
                model.open(mode)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
                model.query = query
                for _ in 0 ..< moves { _ = model.handle(.down) }
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
                let view = panel.contentView!
                let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: image)
                try image.representation(using: .png, properties: [:])!
                    .write(to: URL(fileURLWithPath: out).appendingPathComponent("\(name)-\(appearance == .aqua ? "clair" : "sombre").png"))
            }
            panel.orderOut(nil)
        }
    }
}
