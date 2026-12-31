import XCTest
@testable import PaletteKit

/// La corbeille est remplacée par un effacement dans un dossier temporaire.
final class UninstallerTests: XCTestCase {
    private var root: URL!
    private var app: AppIdentity!
    private var items: [Leftover] = []
    private var refusing: Set<String> = []
    private var finder: [URL] = []
    private var steps: [String] = []
    private var copied = false

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["Fusée.app", "réglages", "données"] { try Data().write(to: root.appendingPathComponent(name)) }
        app = AppIdentity(url: root.appendingPathComponent("Fusée.app"), id: "com.fusee.macos", title: "Fusée")
        items = ["réglages", "données"].map { Leftover(url: root.appendingPathComponent($0), place: "Réglages", sure: true, size: 1) }
        (refusing, finder, steps, copied) = ([], [], [], false)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func uninstaller(quits: Bool = true) -> Uninstaller {
        Uninstaller(quit: { _ in quits }, hasCopy: { [unowned self] _ in copied }, unload: { _ in },
                    trash: { [unowned self] url in
                        !refusing.contains(url.lastPathComponent) && (try? FileManager.default.removeItem(at: url)) != nil
                    },
                    detach: { [unowned self] app, _, _ in
                        steps.append(FileManager.default.fileExists(atPath: app.url.path) ? "avant" : "trop tard")
                        return { [unowned self] in steps.append("après") }
                    },
                    erase: { [unowned self] in steps.append($0.service); return $0.service != "gardée" },
                    trashWithFinder: { [unowned self] in finder += $0 })
    }

    private var left: Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []) }

    func testEverythingGoes() {
        let result = uninstaller().run(app, items: items)
        XCTAssertEqual(result.trashed.count, 3)
        XCTAssertEqual(result.refused, [])
        XCTAssertNil(result.stopped)
        XCTAssertEqual(left, [])
        XCTAssertEqual(finder, [])
    }

    func testAnAppThatStaysOpenKeepsEverything() {
        XCTAssertNotNil(uninstaller(quits: false).run(app, items: items).stopped)
        XCTAssertEqual(left.count, 3)
    }

    func testARefusedAppKeepsItsFiles() {
        refusing = ["Fusée.app"]
        XCTAssertNotNil(uninstaller().run(app, items: items).stopped)
        XCTAssertEqual(left.count, 3)
        XCTAssertEqual(finder.map(\.lastPathComponent), ["Fusée.app"])
    }

    func testAProtectedFolderIsReportedWithoutTheFinder() throws {
        let container = root.appendingPathComponent("Group Containers/AB12CD34EF.com.fusee.macos")
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        refusing = [container.lastPathComponent]
        let result = uninstaller().run(app, items: [Leftover(url: container, place: "Données partagées", sure: true)])
        XCTAssertEqual(finder, [])
        XCTAssertEqual(result.refused, [container])
    }

    func testARefusedFileGoesThroughTheFinderAndIsReported() {
        refusing = ["données"]
        let result = uninstaller().run(app, items: items)
        XCTAssertEqual(finder.map(\.lastPathComponent), ["données"])
        XCTAssertEqual(result.refused.map(\.lastPathComponent), ["données"])
        XCTAssertNil(result.stopped)
    }

    func testKeysGoLastAndOnlyWithTheApp() {
        let keys = ["Fusée", "gardée"].map { KeychainKey(service: $0, account: "a") }
        let row = Leftovers.row(for: keys, of: app)!
        let result = uninstaller().run(app, items: items + [row])
        XCTAssertEqual(steps, ["avant", "après", "Fusée", "gardée"])
        XCTAssertEqual([result.trashed.count, result.erased, result.keysLeft], [3, 1, 1])
    }

    func testARefusedAppKeepsItsKeysAndStartup() {
        refusing = ["Fusée.app"]
        _ = uninstaller().run(app, items: [Leftovers.row(for: [KeychainKey(service: "Fusée", account: "a")], of: app)!])
        XCTAssertEqual(steps, ["avant"])
    }

    func testATemporaryFolderKeptByMacOSIsNotReported() {
        refusing = ["données"]
        let result = uninstaller().run(app, items: [Leftover(url: items[1].url, place: Leftover.temporary, sure: true)])
        XCTAssertEqual(finder, [])
        XCTAssertEqual(result.refused, [])
    }

    func testAnAppAlreadyInTheTrashOnlyLosesItsFiles() throws {
        let bin = root.appendingPathComponent(".Trash")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        app.trashed = bin.appendingPathComponent("Fusée.app")
        // Remise en place avant la validation : rien ne bouge.
        XCTAssertNotNil(uninstaller().run(app, items: items).stopped)
        XCTAssertEqual(left.count, 4)
        try FileManager.default.moveItem(at: app.url, to: app.trashed!)
        // Une autre version installée entre-temps se sert des mêmes fichiers.
        copied = true
        XCTAssertNotNil(uninstaller().run(app, items: items).stopped)
        XCTAssertEqual(steps, [])
        copied = false
        XCTAssertNil(uninstaller().run(app, items: items).stopped)
        XCTAssertEqual(left, [".Trash"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.trashed!.path))
    }

    func testAnOfferIgnoresAKeyMeantForTheFinder() throws {
        let model = PaletteModel(store: try ClipStore(folder: root.appendingPathComponent("base")),
                                 usage: Usage(file: root.appendingPathComponent("usage.json")), pins: Pins(file: root.appendingPathComponent("pins.json")))
        model.uninstaller = uninstaller()
        var closed = false
        model.close = { closed = true }
        app.trashed = root.appendingPathComponent(".Trash/Fusée.app")
        model.offer(Removal(app: app, items: items, checked: Set(items.map(\.id)), state: .ready))
        XCTAssertTrue(model.handle(.delete))
        XCTAssertEqual(model.removal?.state, .ready)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.6))
        _ = model.handle(.escape)
        XCTAssertTrue(closed)
        XCTAssertEqual(left.count, 4)
    }

    func testAnAppRunningFromItsOwnDataIsQuitToo() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let discord = AppIdentity(url: URL(fileURLWithPath: "/Applications/Discord.app"), id: "com.hnc.Discord", title: "Discord")
        let running = { (path: String, id: String) in Uninstaller.isRunning(URL(fileURLWithPath: path), id: id, as: discord) }
        XCTAssertTrue(running("/Applications/Discord.app", "com.hnc.Discord"))
        XCTAssertTrue(running(home + "/Library/Application Support/discord/app-0.0.429/Discord.app", "com.hnc.Discord"))
        XCTAssertFalse(running(home + "/Downloads/Discord.app", "com.hnc.Discord"))
        XCTAssertFalse(running(home + "/Library/Application Support/autre/Autre.app", "com.autre.app"))
    }

    func testAppleAppsAreNotOffered() {
        let url = URL(fileURLWithPath: "/Applications/Safari.app")
        XCTAssertFalse(Uninstaller.canRemove(url, id: "com.apple.Safari"))
        XCTAssertFalse(Uninstaller.canRemove(URL(fileURLWithPath: "/System/Applications/X.app"), id: "com.x.y"))
        XCTAssertTrue(Uninstaller.canRemove(url, id: "com.x.y"))
    }

    func testAnotherScreenNeverRemovesAnApp() throws {
        let store = try ClipStore(folder: root.appendingPathComponent("base"))
        try store.add(NewClip(kind: .text, text: "copie"))
        let model = PaletteModel(store: store, usage: Usage(file: root.appendingPathComponent("usage.json")), pins: Pins(file: root.appendingPathComponent("pins.json")))
        model.uninstaller = Uninstaller(quit: { _ in XCTFail("rien à désinstaller"); return false })
        model.open(.clipboard)
        // La recherche se termine après le départ de l'écran.
        model.present(app, size: 1, items: items)
        XCTAssertNil(model.removal)
        _ = model.handle(.delete)
        XCTAssertEqual(store.clips.count, 0)
        XCTAssertEqual(left.count, 4)
    }

    func testARefusedLinkNeverSendsItsTarget() throws {
        let link = root.appendingPathComponent("lien")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: items[0].url)
        refusing = ["lien"]
        let result = uninstaller().run(app, items: [Leftover(url: link, place: "Données", sure: true)])
        XCTAssertEqual(finder, [])
        XCTAssertEqual(result.refused, [link])
        XCTAssertTrue(left.contains("réglages"))
    }

    func testUncheckedFilesStay() throws {
        let model = PaletteModel(store: try ClipStore(folder: root.appendingPathComponent("base")),
                                 usage: Usage(file: root.appendingPathComponent("usage.json")), pins: Pins(file: root.appendingPathComponent("pins.json")))
        model.uninstaller = uninstaller()
        let shown = expectation(description: "résultat montré")
        model.reopen = { shown.fulfill() }
        model.open(.uninstall)
        items[1] = Leftover(url: items[1].url, place: "Données", sure: false, size: 1)
        model.present(app, size: 1, items: items)
        // ↩ sur l'app ne fait rien : seule ⌘⌫ retire.
        _ = model.handle(.enter)
        XCTAssertEqual(model.removal?.chosen.map(\.url), [items[0].url])
        XCTAssertEqual(left.count, 4)
        _ = model.handle(.delete)
        wait(for: [shown], timeout: 5)
        XCTAssertEqual(left, ["données", "base"])
        XCTAssertEqual(model.removal?.state, .done("Fusée est à la corbeille, avec 1 de ses fichiers et dossiers. Gardés : 1."))
    }
}
