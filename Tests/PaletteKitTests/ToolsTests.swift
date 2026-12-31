import AppKit
import XCTest
@preconcurrency @testable import PaletteKit

final class ToolsTests: XCTestCase {
    private var folder: URL!
    private var model: PaletteModel!
    private var asked: [String] = []

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        model = PaletteModel(store: try ClipStore(folder: folder), usage: Usage(file: folder.appendingPathComponent("usage.json")), pins: Pins(file: folder.appendingPathComponent("pins.json")))
        model.translate = { text, from, to in
            await MainActor.run { self.asked.append("\(from)>\(to)") }
            return "[\(text)]"
        }
    }

    override func tearDown() { model = nil; try? FileManager.default.removeItem(at: folder) }

    private func wait(_ seconds: Double = 0.5) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

    func testTheDirectionFollowsTheText() {
        for text in ["chien", "Où est la gare ?", "ok merci", "Tu peux me renvoyer le devis ?"] {
            XCTAssertEqual(Translator.direction(of: text).to, "en", text)
        }
        for text in ["shelf", "dog house", "Let me know if you want me to revert.", "Können Sie mir bitte helfen?"] {
            XCTAssertEqual(Translator.direction(of: text).to, "fr", text)
        }
        XCTAssertEqual(Translator.direction(of: "Können Sie mir bitte helfen?").from, "de")
    }

    func testOnlyTheLastTextIsTranslated() {
        model.open(.translate)
        model.query = "chi"
        model.query = "chien"
        XCTAssertEqual(model.translated?.state, .waiting)
        model.query = "chien "
        wait()
        XCTAssertEqual(model.translated?.state, .done("[chien]"))
        XCTAssertEqual(asked, ["fr>en"])
        _ = model.handle(.filter(1))
        wait()
        XCTAssertEqual(model.translated?.from, "en")
        XCTAssertEqual(asked, ["fr>en", "en>fr"])
        model.query = ""
        XCTAssertNil(model.translated)
    }

    func testTheSelectedTextIsTranslatedAtOnce() {
        var selected = false
        model.selectedText = { "shelf" }
        model.selectQuery = { selected = true }
        model.open(.clipboard)
        XCTAssertEqual(model.query, "")
        model.open(.translate)
        XCTAssertEqual(model.query, "shelf")
        XCTAssertTrue(selected)
        wait()
        XCTAssertEqual(model.translated?.state, .done("[shelf]"))
    }

    func testTheReasonOfAFailureIsShown() {
        model.translate = { _, _, _ in throw Translator.Failure(message: "langue absente") }
        model.open(.translate)
        model.query = "chien"
        wait()
        XCTAssertEqual(model.translated?.state, .failed("langue absente"))
        model.translate = { _, _, _ in "dog" }
        model.selectedText = { "chien" }
        model.open(.translate)
        wait()
        XCTAssertEqual(model.translated?.state, .done("dog"))
    }

    func testGoogleReceivesTheWholeText() {
        let url = Translator.googleURL(Translated(text: "a & b + c\né", from: "fr", to: "en"))
        XCTAssertEqual(url?.host, "translate.google.com")
        XCTAssertEqual(URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems?.last?.value, "a & b + c\né")
        XCTAssertFalse(url!.absoluteString.contains("+"), "un plus se lirait comme une espace")
    }

    func testAClosedWindowStopsTheSpeedTest() {
        var answer: ((Speed?) -> Void)?, cancelled = 0
        model.measure = { answer = $0 }
        model.cancelMeasure = { cancelled += 1 }
        model.open(.speed)
        XCTAssertEqual(model.speed, .running)
        answer?(nil)
        XCTAssertEqual(model.speed, .failed)
        cancelled = 0
        model.closed()
        XCTAssertEqual(cancelled, 1)
    }

    func testTheSpeedIsReadInMegabits() throws {
        let speed = try XCTUnwrap(Speed(json: Data(#"{"dl_throughput": 263307104, "ul_throughput": 8765440, "base_rtt": 17.1}"#.utf8)))
        XCTAssertEqual(speed.text, "Descendant 263 Mbit/s, montant 8,8 Mbit/s, latence 17 ms")
        XCTAssertNil(Speed(json: Data(#"{"error_code": -1009}"#.utf8)))
        XCTAssertNil(Speed(json: Data()))
    }

    func testAColourIsWrittenForTheWeb() {
        XCTAssertEqual(ColorPicker.hex(NSColor(srgbRed: 1, green: 136 / 255, blue: 0, alpha: 1)), "#FF8800")
        // Un rouge d'écran, plus vif que ce que le Web sait écrire.
        XCTAssertEqual(ColorPicker.hex(NSColor(displayP3Red: 1, green: 0, blue: 0, alpha: 1)), "#FF0000")
    }

    /// Sans `start()` : les tests ne bloquent jamais le vrai clavier.
    func testTheKeyboardComesBackByItself() {
        let lock = KeyboardLock(), now = Date()
        lock.arm(now: now)
        lock.tick(now: now.addingTimeInterval(30))
        XCTAssertEqual(lock.left, 90)
        // Le Mac a dormi une heure entre deux secondes du minuteur.
        lock.tick(now: now.addingTimeInterval(3_600))
        XCTAssertEqual(lock.end, .distantPast)
        for (center, name) in [(NSWorkspace.shared.notificationCenter, NSWorkspace.willSleepNotification),
                               (NotificationCenter.default, NSApplication.didChangeScreenParametersNotification)] {
            lock.arm()
            XCTAssertNotEqual(lock.end, .distantPast)
            center.post(name: name, object: nil)
            wait(0.05)
            XCTAssertEqual(lock.end, .distantPast)
        }
    }

    func testToolsAreFoundAndRun() {
        var ran: [Tool] = [], closed = false
        model.runTool = { ran.append($0) }
        model.close = { closed = true }
        model.open(.root)
        for query in ["couleur", "clean keyboard"] {
            model.query = query
            _ = model.handle(.enter)
        }
        XCTAssertEqual(ran, [.color, .keyboard])
        XCTAssertTrue(closed)
    }

    /// Avec les vrais outils de macOS : `PALETTE_REAL=1 swift test --filter RealTools`.
    func testRealTools() async throws {
        guard ProcessInfo.processInfo.environment["PALETTE_REAL"] != nil else { throw XCTSkip("PALETTE_REAL absent") }
        print("::", try await Translator.translate("Le titre dépasse sur mobile.", from: "fr", to: "en"))
        do { print("::", try await Translator.translate("Können Sie mir helfen?", from: "de", to: "fr")) }
        catch let error as Translator.Failure { print("::", error.message) }
        let test = SpeedTest()
        let speed = await withCheckedContinuation { done in test.run { done.resume(returning: $0) } }
        print("::", speed?.text ?? "débit illisible")
    }
}
