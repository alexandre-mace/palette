import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import PaletteKit

final class SearchTests: XCTestCase {
    private var folder: URL!
    private var model: PaletteModel!
    private var answer: ([RootItem]) -> Void = { _ in }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        model = try newModel()
        model.findFiles = { [unowned self] _, _, _, then in answer = then }
        open()
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func newModel() throws -> PaletteModel {
        PaletteModel(store: try ClipStore(folder: folder), usage: Usage(file: folder.appendingPathComponent("usage.json")),
                     pins: Pins(file: folder.appendingPathComponent("pins.json")))
    }

    /// Le temps de lire la liste des apps.
    private func open() {
        model.open(.root)
        let end = Date(timeIntervalSinceNow: 5)
        model.query = "notes"
        while model.roots.count < 2, Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        model.query = ""
    }

    private func file(_ path: String, days: Double = 0) -> FileSearch.Found {
        .init(url: URL(fileURLWithPath: path), type: .pdf, date: Date(timeIntervalSinceNow: -days * 86_400))
    }

    private func titles(_ name: String) -> [String] { model.roots.first { $0.title == name }?.items.map(\.title) ?? [] }

    // MARK: - Calcul

    func testCalculations() {
        for (text, expected) in [
            ("2+2", "4"), ("12,5 * 3", "37,5"), ("1 200 + 3", "1203"), ("0.1+0.2", "0,3"), ("3x4", "12"), ("10 ÷ 4 =", "2,5"),
            ("2+3*4", "14"), ("(2+3)*4", "20"), ("-2^2", "-4"), ("2^-1", "0,5"), ("2^3^2", "512"), ("5 - -3", "8"),
            ("150 + 20%", "180"), ("150 - 20 %", "120"), ("20 % de 150", "30"), ("200*10%", "20"), ("1-1", "0"), ("1/8", "0,125"),
        ] {
            XCTAssertEqual(Calculator.evaluate(text).map { Calculator.format($0, grouped: false) }, expected, text)
        }
        XCTAssertEqual(Calculator.format(1_234_567.5, grouped: true).filter { !$0.isWhitespace }, "1234567,5")
        XCTAssertGreaterThan(Calculator.format(1_234_567.5, grouped: true).count, 9)
    }

    func testWhatIsNotACalculation() {
        for text in ["", "42", "-5", "20%", "2+", "*3", "(2+3", "2+3)", "1/0", "7-zip", "x", "c++", "1,2,3+1", "1..2+1", "facture 2026", "=", "()",
                     String(repeating: "(", count: 5_000) + "1+1", String(repeating: "-", count: 5_000) + "1+1"] {
            XCTAssertNil(Calculator.evaluate(text), String(text.prefix(20)))
        }
    }

    func testTheResultComesFirstAndIsPasted() {
        var pasted = false
        model.closeAndPaste = { pasted = true }
        model.query = "1000*2,5"
        XCTAssertEqual(model.roots.first?.title, "Calcul")
        guard case .result(let text)? = model.selectedRoot?.target else { return XCTFail("le calcul n'est pas choisi") }
        XCTAssertEqual(text, "2500")
        XCTAssertFalse(pasted)
    }

    // MARK: - Favoris

    func testAPinnedAppOpensTheListAndSurvivesARestart() throws {
        model.query = "notes"
        let app = try XCTUnwrap(model.selectedRoot)
        XCTAssertFalse(model.isPinned(app))
        _ = model.handle(.pin)
        model.query = ""
        XCTAssertEqual(model.roots.first?.title, "Favoris")
        XCTAssertEqual(model.selectedRoot?.id, app.id)

        model = try newModel()
        model.findFiles = { _, _, _, _ in }
        open()
        XCTAssertEqual(titles("Favoris"), [app.title])
        _ = model.handle(.pin)
        XCTAssertEqual(model.roots.first?.title, "Commandes")
    }

    func testAPinnedAppIsNotListedTwice() throws {
        model.query = "notes"
        let app = try XCTUnwrap(model.selectedRoot)
        Usage(file: folder.appendingPathComponent("usage.json")).record(app.id)
        model = try newModel()
        model.findFiles = { _, _, _, _ in }
        open()
        XCTAssertEqual(titles("Souvent utilisés"), [app.title])
        model.query = "notes"
        _ = model.handle(.pin)
        model.query = ""
        XCTAssertEqual(titles("Souvent utilisés"), [])
    }

    func testACommandIsNotPinned() {
        _ = model.handle(.pin)
        XCTAssertEqual(model.roots.first?.title, "Commandes")
    }

    // MARK: - Fichiers

    func testFilesArriveWithoutMovingTheSelection() {
        model.query = "notes"
        let first = model.selectedRoot?.id
        _ = model.handle(.up)
        for _ in 0 ..< 40 { _ = model.handle(.down) }
        XCTAssertEqual(model.selectedRoot?.id, "finder")
        answer([FileSearch.item(file("/a/notes.pdf"))])
        XCTAssertEqual(titles("Fichiers et dossiers"), ["notes.pdf"])
        XCTAssertEqual(model.selectedRoot?.id, "finder")
        XCTAssertNotEqual(first, "finder")
        model.query = "notez"
        XCTAssertEqual(titles("Fichiers et dossiers"), [], "un fichier qui ne répond plus s'en va tout de suite")
        XCTAssertEqual(model.roots.last?.title, "Ailleurs")
    }

    func testOneLetterDoesNotSearchFiles() {
        var asked = 0
        model.findFiles = { _, _, _, _ in asked += 1 }
        model.query = "n"
        XCTAssertEqual(asked, 0)
        model.query = "no"
        XCTAssertEqual(asked, 1)
    }

    func testTheBestFilesComeFirst() {
        let found = [file("/a/Budget ancien.pdf", days: 900), file("/a/Budget.pdf", days: 900), file("/a/Budget récent.pdf", days: 1), file("/a/Mon budget.pdf", days: 900)]
        XCTAssertEqual(FileSearch.best(found, query: "budget").map(\.title), ["Budget récent.pdf", "Budget.pdf", "Budget ancien.pdf", "Mon budget.pdf"])
        XCTAssertEqual(FileSearch.best(found, query: "budget", limit: 1).count, 1)
    }

    func testPlacesAndHiddenFolders() {
        XCTAssertEqual(FileSearch.place("/Users/a/Documents/Factures", home: "/Users/a"), "Documents/Factures")
        XCTAssertEqual(FileSearch.place("/Users/a", home: "/Users/a"), "Dossier personnel")
        XCTAssertEqual(FileSearch.place("/Users/a/Library/Mobile Documents/com~apple~CloudDocs/Photos", home: "/Users/a"), "iCloud Drive/Photos")
        XCTAssertEqual(FileSearch.usual("/System/Volumes/Data/Users/a/x.pdf"), "/Users/a/x.pdf")
        XCTAssertFalse(FileSearch.isShown("/Users/a/dev/x/node_modules/y/readme.md"))
        XCTAssertFalse(FileSearch.isShown("/Users/a/.config/x"))
        XCTAssertTrue(FileSearch.isShown("/Users/a/Documents/x.pdf"))
    }

    func testAnyTextGivesAQueryTheIndexAccepts() {
        for text in ["l'eau", "a\"b", "50*", "a\\", "a?b", "(a", "ça & là", "[x]", "a == b"] {
            let query = FileSearch.predicate(text).flatMap { MDQueryCreate(nil, $0 as CFString, nil, nil) }
            XCTAssertNotNil(query, text)
        }
        XCTAssertNil(FileSearch.predicate("  "))
    }

    /// Le vrai index : `PALETTE_REAL=1 swift test --filter SearchTests`. N'affiche que des nombres.
    func testTheRealIndexAnswers() throws {
        guard ProcessInfo.processInfo.environment["PALETTE_REAL"] != nil else { throw XCTSkip("PALETTE_REAL absent") }
        for word in ["facture", "budget", "cv", "photo", "readme", "pre", "d'", "co"] {
            let start = Date(), found = FileSearch.search(word)
            print(word, found.count, "fichiers en", Int(Date().timeIntervalSince(start) * 1_000), "ms")
            XCTAssertLessThan(Date().timeIntervalSince(start), 3)
            XCTAssertTrue(found.allSatisfy { $0.url.path.hasPrefix(NSHomeDirectory() + "/") }, "un chemin hors du dossier personnel")
        }
    }
}
