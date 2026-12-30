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

    func testOnlyATrashedAppIsReported() throws {
        for name in ["Jetée", "MiseAJour", "Déplacée", "Effacée", "Rangée", "Double"] { try add("Applications/\(name).app", id: "com.essai.\(name)") }
        try add("Applications/Outils/Double 2.app", id: "com.essai.Double")
        let watcher = TrashWatcher()
        watcher.folders = [root.appendingPathComponent("Applications")]
        watcher.canRemove = { _, _ in true }
        watcher.patience = 1
        var found: [AppIdentity] = []
        let reported = expectation(description: "app jetée")
        watcher.onTrash = { app in DispatchQueue.main.async { found.append(app); reported.fulfill() } }
        watcher.start()
        defer { watcher.stop() }
        // Le temps que la surveillance retienne les apps.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))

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
