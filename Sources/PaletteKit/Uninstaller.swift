// La désinstallation : quitter l'app, arrêter ses agents, puis tout mettre à la corbeille. Rien n'est
// effacé pour de bon, et les fichiers ne partent que si l'app est partie.
import AppKit

struct Removal {
    enum State: Equatable { case searching, ready, working, stopped(String), done(String) }

    let app: AppIdentity
    var appSize: Int64?
    var items: [Leftover] = []
    var checked: Set<String> = []
    var state = State.searching

    var chosen: [Leftover] { items.filter { checked.contains($0.id) } }
    var bytes: Int64 { (appSize ?? 0) + chosen.reduce(0) { $0 + ($1.size ?? 0) } }
}

struct Uninstaller {
    struct Result {
        var trashed: [URL] = []
        var refused: [URL] = []
        /// Ce qui a tout arrêté avant la moindre suppression.
        var stopped: String?
    }

    var quit: (AppIdentity) -> Bool = Self.quitApp
    var unload: (URL) -> Void = Self.unloadAgent
    var trash: (URL) -> Bool = { (try? FileManager.default.trashItem(at: $0, resultingItemURL: nil)) != nil }
    /// Le Finder demande le mot de passe pour ce qui appartient au système.
    var trashWithFinder: ([URL]) -> Void = Self.askFinder

    /// Les apps qu'on peut retirer : ni celles de macOS, ni celle qui nous héberge.
    static func canRemove(_ url: URL, id: String) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return (url.path.hasPrefix("/Applications/") || url.path.hasPrefix(home + "/Applications/"))
            // « local. » : nos outils partagent leurs réglages avec Tray.
            && !id.lowercased().hasPrefix("com.apple.") && !id.hasPrefix("local.") && url.standardizedFileURL != Bundle.main.bundleURL.standardizedFileURL
    }

    /// Hors du fil principal : le Finder peut attendre un mot de passe.
    func run(_ app: AppIdentity, items: [Leftover]) -> Result {
        guard quit(app) else {
            return Result(stopped: "\(app.title) ne s'est pas fermée. Quitte-la, puis recommence.")
        }
        var result = Result()
        if !trash(app.url), !Self.isLink(app.url) { trashWithFinder([app.url]) }
        guard !Self.exists(app.url) else {
            return Result(refused: [app.url], stopped: "macOS a refusé de retirer \(app.title). Ses fichiers n'ont pas été touchés.")
        }
        result.trashed.append(app.url)
        for item in items where item.place == "Démarrage" { unload(item.url) }
        let left = items.map(\.url).filter { Self.exists($0) && !trash($0) }
        // Le Finder suivrait un lien, et jetterait ce qu'il désigne. Un dossier protégé lui est refusé aussi,
        // avec une alerte sans explication.
        let real = left.filter { !Self.isLink($0) && !Leftover.isProtected($0) }
        if !real.isEmpty { trashWithFinder(real) }
        for item in items { Self.exists(item.url) ? result.refused.append(item.url) : result.trashed.append(item.url) }
        return result
    }

    /// Sans suivre les liens : un lien cassé existe.
    private static func exists(_ url: URL) -> Bool { type(url) != nil }

    private static func isLink(_ url: URL) -> Bool { type(url) == .typeSymbolicLink }

    private static func type(_ url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    private static func quitApp(_ app: AppIdentity) -> Bool {
        let running = { NSWorkspace.shared.runningApplications.filter { ($0.bundleURL?.path).map { $0 == app.url.path || $0.hasPrefix(app.url.path + "/") } == true } }
        // Jamais de force : l'app peut avoir un document à enregistrer.
        running().forEach { $0.terminate() }
        for _ in 0 ..< 50 where !running().isEmpty { Thread.sleep(forTimeInterval: 0.1) }
        return running().isEmpty
    }

    /// Un agent resté chargé relancerait un programme disparu. Ceux du système s'arrêtent au redémarrage.
    private static func unloadAgent(_ url: URL) {
        guard url.path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path),
              let label = NSDictionary(contentsOf: url)?["Label"] as? String else { return }
        run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"])
    }

    private static func askFinder(_ urls: [URL]) {
        let script = """
            on run paths
                set chosen to {}
                repeat with onePath in paths
                    set end of chosen to (POSIX file onePath) as alias
                end repeat
                tell application "Finder" to delete chosen
            end run
            """
        run("/usr/bin/osascript", ["-e", script] + urls.map(\.path))
    }

    private static func run(_ tool: String, _ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return log.error("\(tool, privacy: .public) : \(error.localizedDescription, privacy: .public)") }
        process.waitUntilExit()
        if process.terminationStatus != 0 { log.error("\(tool, privacy: .public) a échoué : \(process.terminationStatus)") }
    }
}
