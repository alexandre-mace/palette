import XCTest
@testable import PaletteKit

/// Dans un dossier temporaire, avec une fausse corbeille : aucune vraie app n'est touchée.
final class TrashWatcherTests: XCTestCase {
    private let files = FileManager.default
    private var root: URL!

    override func setUpWithError() throws {
        root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for name in ["Applications/Outils", ".Trash", "ailleurs"] {
            try files.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
    }

    override func tearDown() { try? files.removeItem(at: root) }

    private func add(_ path: String, id: String) throws {
        let contents = root.appendingPathComponent(path + "/Contents")
        try files.createDirectory(at: contents, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
    }

    private func move(_ from: String, _ to: String) throws {
        try files.moveItem(at: root.appendingPathComponent(from), to: root.appendingPathComponent(to))
    }

    private func watch(_ onTrash: @escaping (AppIdentity) -> Void) -> TrashWatcher {
        let watcher = TrashWatcher()
        watcher.folders = [root.appendingPathComponent("Applications")]
        watcher.canRemove = { _, _ in true }
        (watcher.patience, watcher.calm) = (1, 1.5)
        watcher.onTrash = { app in DispatchQueue.main.async { onTrash(app) } }
        watcher.start()
        // Le temps que la surveillance retienne les apps.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
        return watcher
    }

    func testAnAppCopiedSlowlyIsReadAgain() throws {
        let reported = expectation(description: "app jetée")
        var found: AppIdentity?
        let watcher = watch { found = $0; reported.fulfill() }
        defer { watcher.stop() }
        try add("Applications/Lente.app", id: "com.essai.lente")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.3))
        try add("Applications/Lente.app/Contents/PlugIns/Partage.appex", id: "com.essai.lente.partage")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 3.2))
        try move("Applications/Lente.app", ".Trash/Lente.app")
        wait(for: [reported], timeout: 8)
        XCTAssertEqual(found?.nested, ["com.essai.lente.partage"])
    }

    func testNothingIsReportedOnceStopped() throws {
        try add("Applications/Jetée.app", id: "com.essai.jetee")
        var count = 0
        let watcher = watch { _ in count += 1 }
        watcher.patience = 1.5
        try move("Applications/Jetée.app", ".Trash/Jetée.app")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.3))
        watcher.stop()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 2))
        XCTAssertEqual(count, 0)
    }

    func testOnlyATrashedAppIsReported() throws {
        for name in ["Jetée", "MiseAJour", "Déplacée", "Effacée", "Rangée", "Double"] { try add("Applications/\(name).app", id: "com.essai.\(name)") }
        try add("Applications/Outils/Double 2.app", id: "com.essai.Double")
        var found: [AppIdentity] = []
        let reported = expectation(description: "app jetée")
        let watcher = watch { found.append($0); reported.fulfill() }
        defer { watcher.stop() }

        try move("Applications/Jetée.app", ".Trash/Jetée 12.30.app")
        try move("Applications/MiseAJour.app", ".Trash/MiseAJour.app")
        try add("Applications/MiseAJour.app", id: "com.essai.MiseAJour")
        try move("Applications/Déplacée.app", "ailleurs/Déplacée.app")
        try move("Applications/Rangée.app", "Applications/Outils/Rangée.app")
        try files.removeItem(at: root.appendingPathComponent("Applications/Effacée.app"))
        try move("Applications/Double.app", ".Trash/Double.app")

        wait(for: [reported], timeout: 8)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
        XCTAssertEqual(found.map(\.id), ["com.essai.Jetée"])
        XCTAssertEqual(found.first?.trashed?.lastPathComponent, "Jetée 12.30.app")
        XCTAssertEqual(found.first?.url.lastPathComponent, "Jetée.app")
    }
}
