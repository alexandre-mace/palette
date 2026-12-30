import XCTest
@testable import PaletteKit

/// Un faux dossier personnel et de fausses apps : rien du Mac n'est touché.
final class LeftoversTests: XCTestCase {
    private var root: URL!
    private var home: URL { root.appendingPathComponent("Users/moi") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func app(_ name: String, _ id: String) throws -> AppIdentity {
        let url = root.appendingPathComponent("Applications/\(name).app")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try (["CFBundleIdentifier": id, "CFBundleName": name] as NSDictionary).write(to: url.appendingPathComponent("Contents/Info.plist"))
        return try XCTUnwrap(AppIdentity(full: url))
    }

    private func add(_ paths: String...) throws {
        for path in paths {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
    }

    private func find(_ app: AppIdentity, others: [AppIdentity] = []) -> (sure: Set<String>, maybe: Set<String>) {
        let found = Leftovers(app: app, others: others, home: home, root: root).find()
        let names = { (sure: Bool) in Set(found.filter { $0.sure == sure }.map { String($0.url.path.dropFirst(self.root.path.count + 1)) }) }
        return (names(true), names(false))
    }

    func testFilesNamedAfterTheIdentifierAreSure() throws {
        try add("Users/moi/Library/Preferences/com.fusee.macos.plist",
                "Users/moi/Library/Application Support/.com.fusee.macos.backups",
                "Users/moi/Library/Group Containers/AB12CD34EF.com.fusee.macos.shared",
                "Users/moi/Library/HTTPStorages/com.fusee.macos.binarycookies",
                "Library/LaunchDaemons/com.fusee.macos.helper.plist",
                "Users/moi/Library/Preferences/com.fuseeautre.plist", "Users/moi/Library/Preferences/com.apple.finder.plist")
        let found = find(try app("Fusée", "com.fusee.macos"))
        XCTAssertEqual(found.sure.count, 5, "\(found.sure)")
        XCTAssertEqual(found.maybe, [])
    }

    func testLooserLinksAreOnlySuggested() throws {
        try add("Users/moi/Library/Application Support/com.fusee.shared", "Users/moi/Library/Caches/Fusée Indexer",
                "Users/moi/Library/Caches/SentryCrash/Fusée/a", "Users/moi/.config/fusee/a", "Users/moi/Library/Application Support/Fusée/a")
        let found = find(try app("Fusée", "com.fusee.macos"))
        XCTAssertEqual(found.sure, ["Users/moi/Library/Application Support/Fusée"])
        XCTAssertEqual(found.maybe.count, 4, "\(found.maybe)")
    }

    func testFilesOfAnotherInstalledAppAreLeftAlone() throws {
        try add("Users/moi/Library/Preferences/com.fusee.macos.pro.plist", "Users/moi/Library/Application Support/com.fusee.shared",
                "Users/moi/Library/Caches/Fusée Pro", "Users/moi/Library/Preferences/com.fusee.macos.plist")
        let pro = try app("Fusée Pro", "com.fusee.macos.pro")
        let found = find(try app("Fusée", "com.fusee.macos"), others: [pro])
        XCTAssertEqual(found.sure, ["Users/moi/Library/Preferences/com.fusee.macos.plist"])
        XCTAssertEqual(found.maybe, [])
        let foundPro = find(pro, others: [try app("Fusée", "com.fusee.macos")])
        XCTAssertEqual(foundPro.sure, ["Users/moi/Library/Preferences/com.fusee.macos.pro.plist", "Users/moi/Library/Caches/Fusée Pro"])
    }

    func testVendorFoldersAndLaunchAgents() throws {
        try add("Users/moi/Library/Application Support/Google/Chrome/a", "Users/moi/Library/Application Support/Google/Earth/a")
        let chrome = try app("Google Chrome", "com.google.Chrome")
        let agents = home.appendingPathComponent("Library/LaunchAgents")
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        try (["Label": "maj", "ProgramArguments": [chrome.url.path + "/Contents/MacOS/maj"]] as NSDictionary)
            .write(to: agents.appendingPathComponent("maj.plist"))
        XCTAssertEqual(find(chrome).sure, ["Users/moi/Library/Application Support/Google/Chrome", "Users/moi/Library/LaunchAgents/maj.plist"])
    }

    func testHomebrewForgetsTheApp() throws {
        let app = try app("Fusée", "com.fusee.macos")
        let version = root.appendingPathComponent("opt/homebrew/Caskroom/fusee/1.0")
        try FileManager.default.createDirectory(at: version, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: version.appendingPathComponent("Fusée.app"), withDestinationURL: app.url)
        try add("opt/homebrew/Caskroom/autre/1.0/Autre.app")
        XCTAssertEqual(find(app).sure, ["opt/homebrew/Caskroom/fusee"])
    }

    /// Montre, sans rien supprimer, ce qui serait proposé pour une vraie app :
    /// `PALETTE_LEFTOVERS=/Applications/X.app swift test --filter RealApp`.
    func testRealApp() throws {
        guard let paths = ProcessInfo.processInfo.environment["PALETTE_LEFTOVERS"] else { throw XCTSkip("PALETTE_LEFTOVERS absent") }
        let all = Launcher.appURLs().compactMap(AppIdentity.init(brief:))
        for path in paths.split(separator: ":") {
            let app = try XCTUnwrap(AppIdentity(full: URL(fileURLWithPath: String(path))))
            let start = Date()
            let found = Leftovers(app: app, others: all.filter { $0.url != app.url }).find()
            print("== \(app.title) \(app.id), \(found.count) éléments en \(Int(Date().timeIntervalSince(start) * 1_000)) ms")
            for item in found {
                print(item.sure ? "[x]" : "[ ]", item.place, item.url.path, item.size.map { $0.formatted(.byteCount(style: .file)) } ?? "?")
            }
        }
    }
}
