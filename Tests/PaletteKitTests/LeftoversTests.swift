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

    private func app(_ name: String, _ id: String, bundleName: String? = nil, nested: String? = nil) throws -> AppIdentity {
        let url = root.appendingPathComponent("Applications/\(name).app")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try (["CFBundleIdentifier": id, "CFBundleName": bundleName ?? name] as NSDictionary).write(to: url.appendingPathComponent("Contents/Info.plist"))
        if let nested {
            let inner = url.appendingPathComponent("Contents/Helpers/a.app/Contents")
            try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
            try (["CFBundleIdentifier": nested] as NSDictionary).write(to: inner.appendingPathComponent("Info.plist"))
        }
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
        let found = Leftovers(app: app, others: others, home: home, root: root,
                              temporary: [root.appendingPathComponent("var/C")]).find()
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

    func testASecondCopyKeepsTheSharedData() throws {
        try add("Users/moi/Library/Preferences/com.fusee.macos.plist", "Users/moi/Library/Application Support/Fusée/a")
        let copy = try app("Fusée 2", "com.fusee.macos", bundleName: "Fusée")
        let found = find(copy, others: [try app("Fusée", "com.fusee.macos")])
        XCTAssertEqual(found.sure, [])
        XCTAssertEqual(found.maybe, [])
    }

    func testASecondCopyKeepsTheVendorFolder() throws {
        try add("Users/moi/Library/Application Support/Google/Chrome/a", "Users/moi/Library/Application Support/Acme/Studio/a")
        let copy = find(try app("Google Chrome 2", "com.google.Chrome"), others: [try app("Google Chrome", "com.google.Chrome")])
        XCTAssertEqual(copy.sure.union(copy.maybe), [])
        let beta = find(try app("Studio bêta", "com.acme.beta", bundleName: "Studio"), others: [try app("Atelier", "com.acme.studio")])
        XCTAssertEqual(beta.sure.union(beta.maybe), [])
    }

    func testHomebrewKeepsTheCopyItInstalled() throws {
        let kept = try app("Fusée", "com.fusee.macos")
        let version = root.appendingPathComponent("opt/homebrew/Caskroom/fusee/1.0")
        try FileManager.default.createDirectory(at: version, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: version.appendingPathComponent("Fusée.app"), withDestinationURL: kept.url)
        let copy = AppIdentity(url: home.appendingPathComponent("Applications/Fusée.app"), id: kept.id, title: "Fusée", names: kept.names)
        XCTAssertEqual(find(copy, others: [kept]).sure, [])
    }

    func testTemporaryAndCrashFoldersAreFound() throws {
        try add("var/C/com.fusee.macos/a", "var/C/com.apple.WebKit.GPU+com.fusee.macos/a", "var/C/com.apple.WebKit.GPU+com.autre.app/a",
                "Users/moi/Library/Caches/SentryCrash/Fusée Accessibility/a", "Users/moi/Library/Caches/SentryCrash/Fusée Pro/a")
        let fusee = try app("Fusée", "com.fusee.macos")
        let found = find(fusee, others: [try app("Fusée Pro", "com.autre.fusee")])
        XCTAssertEqual(found.sure, ["var/C/com.fusee.macos", "var/C/com.apple.WebKit.GPU+com.fusee.macos"])
        XCTAssertEqual(found.maybe, ["Users/moi/Library/Caches/SentryCrash/Fusée Accessibility"])
    }

    func testKeysOfTheAppOnly() throws {
        let all = ["com.fusee.macos", "Fusée", "Fusée Safe Storage", "Fusée Pro Safe Storage", "com.autre.app", "ma-fusée",
                   "https://exemple.fr/fusée", "coffre/com.fusee.macos"]
            .map { KeychainKey(service: $0, account: "a") }
        let fusee = try app("Fusée", "com.fusee.macos"), pro = try app("Fusée Pro", "com.autre.fusee")
        let keys = { (others: [AppIdentity]) in Leftovers(app: fusee, others: others).keys(among: all).map(\.service) }
        XCTAssertEqual(keys([pro]), ["com.fusee.macos", "Fusée", "Fusée Safe Storage"])
        // Une seconde copie s'en sert encore.
        XCTAssertEqual(keys([AppIdentity(url: root, id: fusee.id, title: "Fusée", names: fusee.names)]), [])
    }

    func testBackgroundJobsOfTheAppOnly() throws {
        let fusee = try app("Fusée", "com.fusee.macos"), pro = try app("Fusée Pro", "com.fusee.macos.pro")
        let search = Leftovers(app: fusee, others: [pro], home: home, root: root, temporary: [])
        let labels = ["com.fusee.macos.updater", "com.fusee.macos.helper", "com.fusee.macos.pro", "fusée", "com.autre.app"]
        XCTAssertEqual(search.jobs(among: labels), ["com.fusee.macos.updater", "com.fusee.macos.helper"])
        let plist = root.appendingPathComponent("a.plist")
        try PropertyListSerialization.data(fromPropertyList: ["Label": "com.fusee.macos.helper"], format: .xml, options: 0).write(to: plist)
        XCTAssertEqual(search.jobs(among: labels, kept: [plist]), ["com.fusee.macos.updater"])
    }

    func testSharedGroupsAndServicesAreNotChecked() throws {
        try add("Users/moi/Library/Group Containers/UBF8T346G9.Office/a", "Users/moi/Library/Preferences/com.acme.updater.plist")
        var word = try app("Word", "com.microsoft.Word")
        word.groups = ["UBF8T346G9.Office"]
        XCTAssertEqual(find(word).sure, [])
        XCTAssertEqual(find(word).maybe, ["Users/moi/Library/Group Containers/UBF8T346G9.Office"])
        let one = try app("Un", "com.acme.un", nested: "com.acme.updater")
        XCTAssertEqual(find(one).sure, ["Users/moi/Library/Preferences/com.acme.updater.plist"])
        XCTAssertEqual(find(one, others: [try app("Deux", "com.acme.deux")]).maybe, ["Users/moi/Library/Preferences/com.acme.updater.plist"])
    }

    func testNeighbouringProductsAndMakersAreNotChecked() throws {
        try add("Users/moi/Library/Preferences/com.google.chrome.for.testing.plist", "Users/moi/Library/Preferences/com.google.Chrome.helper.plist",
                "Users/moi/Library/Application Support/Suite/Deux/a", "Users/moi/Library/Application Support/Electron/a")
        let chrome = find(try app("Google Chrome", "com.google.Chrome"))
        XCTAssertEqual(chrome.sure, ["Users/moi/Library/Preferences/com.google.Chrome.helper.plist"])
        XCTAssertEqual(chrome.maybe, ["Users/moi/Library/Preferences/com.google.chrome.for.testing.plist"])
        let suite = find(try app("Suite", "com.suite.un"), others: [try app("Deux", "com.suite.deux")])
        XCTAssertEqual(suite.sure, [])
        XCTAssertEqual(find(try app("Truc", "com.truc.app", bundleName: "Electron")).sure, [])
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
        // `swift test` perd parfois la sortie standard.
        let say = { (parts: String...) in FileHandle.standardError.write(Data((parts.joined(separator: " ") + "\n").utf8)) }
        let all = Launcher.appURLs().map(AppIdentity.init(neighbour:))
        for path in paths.split(separator: ":") {
            let app = try XCTUnwrap(AppIdentity(full: URL(fileURLWithPath: String(path))))
            let start = Date()
            let search = Leftovers(app: app, others: all.filter { $0.url != app.url })
            let found = search.find() + [Leftovers.row(for: search.keys(), of: app)].compactMap { $0 }
            say("== \(app.title) \(app.id), \(found.count) éléments en \(Int(Date().timeIntervalSince(start) * 1_000)) ms")
            for item in found {
                say(item.sure ? "[x]" : "[ ]", item.place, item.detail, item.size.map { $0.formatted(.byteCount(style: .file)) } ?? "?")
            }
        }
    }
}
