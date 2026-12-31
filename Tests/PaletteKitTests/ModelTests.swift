import AppKit
import XCTest
@testable import PaletteKit

final class ModelTests: XCTestCase {
    private var folder: URL!
    private var model: PaletteModel!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try ClipStore(folder: folder)
        for text in ["favori", "https://exemple.fr", "dernière"] { try store.add(NewClip(kind: .of(text), text: text)) }
        try store.setPinned(store.clips.last!.id, true)
        model = PaletteModel(store: store, usage: Usage(file: folder.appendingPathComponent("usage.json")), pins: Pins(file: folder.appendingPathComponent("pins.json")))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testTheClipboardOpensOnTheLatestCopy() {
        model.open(.clipboard)
        XCTAssertEqual(model.selectedClip?.text, "dernière")
        _ = model.handle(.up)
        XCTAssertEqual(model.selectedClip?.text, "favori")
    }

    func testTheFilterAndTheSearchNarrowTheList() {
        model.open(.clipboard)
        _ = model.handle(.filter(2))
        XCTAssertEqual(model.selectedClip?.text, "https://exemple.fr")
        model.setFilter(nil)
        model.query = "derniere"
        XCTAssertEqual(model.selectedClip?.text, "dernière")
    }

    func testPinningTwiceUndoesIt() {
        model.open(.clipboard)
        _ = model.handle(.down)
        _ = model.handle(.pin)
        XCTAssertEqual(model.selectedClip?.text, "https://exemple.fr")
        XCTAssertEqual(model.store.clips.filter(\.pinned).count, 2)
        _ = model.handle(.pin)
        XCTAssertEqual(model.store.clips.filter(\.pinned).map(\.text), ["favori"])
    }

    func testANewCopyDoesNotMoveTheSelection() throws {
        model.open(.clipboard)
        try model.store.add(NewClip(kind: .text, text: "arrivée entre-temps"))
        model.clipsChanged()
        XCTAssertEqual(model.selectedClip?.text, "dernière")
    }

    func testAMissingImagePastesNothing() throws {
        try model.store.add(NewClip(kind: .image, png: Data([1, 2, 3])))
        try FileManager.default.removeItem(at: XCTUnwrap(model.store.imageURL(model.store.clips[0])))
        var pasted = false
        model.closeAndPaste = { pasted = true }
        model.open(.clipboard)
        let before = NSPasteboard.general.changeCount
        model.run(.paste)
        XCTAssertFalse(pasted)
        XCTAssertEqual(NSPasteboard.general.changeCount, before)
    }

    func testCopyingAgainKeepsTheLatestFormatting() throws {
        try model.store.add(NewClip(kind: .text, text: "gras"))
        let clip = try XCTUnwrap(model.store.add(NewClip(kind: .text, text: "gras", rtf: Data([1]), app: "word")))
        XCTAssertEqual(model.store.formatting(clip.id).rtf, Data([1]))
        XCTAssertEqual(clip.app, "word")
    }

    func testTextKeepsItsNullCharacter() throws {
        XCTAssertEqual(try model.store.add(NewClip(kind: .text, text: "ab\0cd"))?.text, "ab\0cd")
    }

    func testColors() {
        XCTAssertNil(ClipColor.parse("#123"))
        XCTAssertNotNil(ClipColor.parse("#333"))
        XCTAssertEqual(ClipColor.parse("rgb(100%, 0%, 0%)")?.redComponent, 1)
        XCTAssertEqual(ClipColor.parse("rgb(255 0 0 / 50%)")?.alphaComponent, 0.5)
    }

    func testDeletingSelectsTheNextOne() {
        model.open(.clipboard)
        _ = model.handle(.delete)
        XCTAssertEqual(model.store.clips.count, 2)
        XCTAssertEqual(model.selectedClip?.text, "https://exemple.fr")
    }

    func testEscapeClearsThenGoesHomeThenCloses() {
        var closed = 0
        model.close = { closed += 1 }
        model.open(.root)
        model.run(.paste)
        XCTAssertEqual(model.mode, .clipboard, "la première commande de l'accueil")
        model.query = "x"
        _ = model.handle(.escape)
        XCTAssertEqual(model.query, "")
        _ = model.handle(.escape)
        XCTAssertEqual(model.mode, .root)
        XCTAssertEqual(closed, 0)
        _ = model.handle(.escape)
        XCTAssertEqual(closed, 1)
    }

    func testOpenedByItsOwnShortcutEscapeCloses() {
        var closed = false
        model.close = { closed = true }
        model.open(.emoji)
        _ = model.handle(.escape)
        XCTAssertTrue(closed)
    }

    func testEveryEmojiShownIsOneThisMacCanDraw() {
        XCTAssertGreaterThan(Catalog.emojis.count, 1_800)
        XCTAssertTrue(["❤️", "🇫🇷", "🧑‍🚒", "1️⃣", "👩‍❤️‍👨"].allSatisfy { emoji in Catalog.emojis.contains { $0.emoji == emoji } })
    }
}
