import AppKit
import XCTest
@testable import PaletteKit

final class MatcherTests: XCTestCase {
    private func score(_ query: String, _ title: String, _ keywords: [String] = []) -> Double? {
        Matcher.score(Matcher.fold(query), title: Matcher.fold(title), keywords: keywords.map(Matcher.fold))
    }

    func testAccentsAndCaseDoNotCount() {
        XCTAssertNotNil(score("ecran", "Économiseur d’Écran"))
        XCTAssertNil(score("zed", "Slack"))
    }

    func testTheStartOfTheNameWins() {
        XCTAssertGreaterThan(score("mes", "Messages")!, score("mes", "Programmes")!)
        XCTAssertGreaterThan(score("coeur", "coeur rouge")!, score("coeur", "bisou", ["coeur"])!)
    }

    func testEveryWordMustMatchAndInitialsWork() {
        XCTAssertNotNil(score("league leg", "League of Legends"))
        XCTAssertNil(score("league zed", "League of Legends"))
        XCTAssertNotNil(score("vsc", "Visual Studio Code"))
    }
}

final class ClipKindTests: XCTestCase {
    func testKinds() {
        XCTAssertEqual(ClipKind.of("https://exemple.fr/a?b=1"), .link)
        XCTAssertEqual(ClipKind.of("regarde https://exemple.fr"), .text)
        XCTAssertEqual(ClipKind.of("moi@exemple.fr"), .email)
        XCTAssertEqual(ClipKind.of("#ff8800"), .color)
        XCTAssertEqual(ClipKind.of("rgb(12, 34, 56)"), .color)
        XCTAssertEqual(ClipKind.of("#123 à corriger"), .text)
        XCTAssertEqual(ClipKind.of("foo(1, 2)"), .text)
    }

    func testShortHexIsTheLongOne() {
        XCTAssertEqual(ClipColor.parse("#f80"), ClipColor.parse("#ff8800"))
        XCTAssertNil(ClipColor.parse("#ggg"))
    }
}

final class ClipStoreTests: XCTestCase {
    private var folder: URL!
    private var store: ClipStore!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = try ClipStore(folder: folder)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func add(_ text: String, daysAgo: Double = 0) throws -> Int64 {
        try store.add(NewClip(kind: .of(text), text: text), now: Date(timeIntervalSinceNow: -daysAgo * 86_400))!.id
    }

    func testTheSameCopyMovesUpWithoutADuplicate() throws {
        let first = try add("un", daysAgo: 2)
        _ = try add("deux", daysAgo: 1)
        XCTAssertEqual(try add("un"), first)
        XCTAssertEqual(store.clips.map(\.text), ["un", "deux"])
    }

    func testItSurvivesARestart() throws {
        let id = try store.add(NewClip(kind: .text, text: "gras", rtf: Data([1, 2]), app: "com.apple.Notes"))!.id
        try store.setPinned(id, true)
        let reopened = try ClipStore(folder: folder)
        XCTAssertEqual(reopened.clips.first?.app, "com.apple.Notes")
        XCTAssertEqual(reopened.clips.first?.pinned, true)
        XCTAssertEqual(reopened.formatting(id).rtf, Data([1, 2]))
    }

    func testPurgeAndClearKeepThePinnedOnes() throws {
        let pinned = try add("favori", daysAgo: 200)
        try store.setPinned(pinned, true)
        _ = try add("vieux", daysAgo: 100)
        _ = try add("récent", daysAgo: 1)
        try store.purge(before: Date(timeIntervalSinceNow: -90 * 86_400))
        XCTAssertEqual(store.clips.map(\.text), ["récent", "favori"])
        try store.clear()
        XCTAssertEqual(store.clips.map(\.text), ["favori"])
    }

    func testDeletingAnImageRemovesItsFile() throws {
        let clip = try store.add(NewClip(kind: .image, png: Data([1, 2, 3]), pixelSize: CGSize(width: 1, height: 1)))!
        let url = store.imageURL(clip)!
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        try store.setOCR(clip.id, "Facture d’Électricité")
        XCTAssertTrue(store.clips[0].searchable.contains("electricite"))
        try store.delete(clip.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testOnlyTheUserCanReadTheFolder() throws {
        let mode = try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o700)
    }
}

final class PasteboardTests: XCTestCase {
    /// Un presse-papiers à part : celui de l'utilisateur n'est jamais touché par les tests.
    private let board = NSPasteboard(name: .init("local.palette.tests"))

    override func tearDown() { board.releaseGlobally() }

    func testAPasswordIsNeverRead() {
        board.clearContents()
        board.setString("s3cret", forType: .string)
        board.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        XCTAssertNil(PasteboardWatcher.read(board))
    }

    func testTextKeepsItsFormatting() {
        board.clearContents()
        board.setString("gras", forType: .string)
        board.setData(Data("<b>gras</b>".utf8), forType: .html)
        let clip = PasteboardWatcher.read(board)
        XCTAssertEqual(clip?.text, "gras")
        XCTAssertNotNil(clip?.html)
    }

    func testAFileFromTheFinder() {
        board.clearContents()
        board.writeObjects([URL(fileURLWithPath: "/etc/hosts") as NSURL])
        XCTAssertEqual(PasteboardWatcher.read(board)?.kind, .file)
    }
}

final class UsageTests: XCTestCase {
    func testRecentUseBeatsOldUse() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let usage = Usage(file: file)
        for _ in 0 ..< 3 { usage.record("app:vieux", now: Date(timeIntervalSinceNow: -60 * 86_400)) }
        usage.record("app:neuf")
        XCTAssertEqual(Usage(file: file).top("app:", limit: 5), ["neuf", "vieux"])
    }
}

final class CatalogTests: XCTestCase {
    func testLucideComponentNames() {
        XCTAssertEqual(LucideIcon.component("arrow-down-0-1"), "ArrowDown01")
        XCTAssertEqual(LucideIcon.component("trash-2"), "Trash2")
    }

    func testTheDataIsThereAndSearchable() {
        XCTAssertGreaterThan(Catalog.lucide.count, 2_000)
        XCTAssertGreaterThan(Catalog.emojis.count, 1_800)
        XCTAssertEqual(Catalog.searchEmojis("coeur rouge").first?.emoji, "❤️")
        XCTAssertTrue(Catalog.searchEmojis("fire").prefix(3).contains { $0.emoji == "🔥" })
        XCTAssertEqual(Catalog.searchLucide("trash").first?.name, "trash")
        XCTAssertEqual(Catalog.searchLucide("trash-2").first?.name, "trash", "un ancien nom")
        XCTAssertTrue(Catalog.searchLucide("delete").contains { $0.name == "trash" })
    }

    func testEveryIconDraws() {
        XCTAssertEqual(Catalog.lucide.filter { NSImage(data: Data($0.svg.utf8)) == nil }.map(\.name), [])
    }
}

final class GridTests: XCTestCase {
    /// Deux sections de 5 et 3 éléments, sur 4 colonnes : 4, 1, puis 3.
    private let rows = Grid.rows([5, 3], columns: 4)

    func testRowsRestartAtEachSection() {
        XCTAssertEqual(rows, [0 ..< 4, 4 ..< 5, 5 ..< 8])
    }

    func testVerticalMovesKeepTheColumnWhenTheyCan() {
        XCTAssertEqual(Grid.move(2, rows: rows, by: 1), 4)
        XCTAssertEqual(Grid.move(0, rows: rows, by: 2), 5)
        XCTAssertEqual(Grid.move(7, rows: rows, by: 1), 7)
        XCTAssertEqual(Grid.move(1, rows: rows, by: -1), 1)
    }
}
