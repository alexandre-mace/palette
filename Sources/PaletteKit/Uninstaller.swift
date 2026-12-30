// La désinstallation : quitter l'app, arrêter ses agents, puis tout mettre à la corbeille. Seules les
// clés du trousseau sont effacées pour de bon, si on les coche. Les fichiers ne partent que si l'app est partie.
import AppKit

struct Removal {
    enum State: Equatable { case searching, ready, working, stopped(String), done(String) }

    let app: AppIdentity
    var appSize: Int64?
    var items: [Leftover] = []
    /// Les autres apps installées, dont rien ne doit bouger.
    var others: [AppIdentity] = []
    var checked: Set<String> = []
    var state = State.searching

    var chosen: [Leftover] { items.filter { checked.contains($0.id) } }
    var bytes: Int64 { (appSize ?? 0) + chosen.reduce(0) { $0 + ($1.size ?? 0) } }
}

struct Uninstaller {
    struct Result {
        var trashed: [URL] = []
        var refused: [URL] = []
        /// Les clés du trousseau effacées, et celles qui ne l'ont pas été.
        var erased = 0, keysLeft = 0
        /// Ce qui a tout arrêté avant la moindre suppression.
        var stopped: String?
    }

    var quit: (AppIdentity) -> Bool = Self.quitApp
    var hasCopy: (AppIdentity) -> Bool = TrashWatcher.hasCopy
    var unload: (URL) -> Void = Self.unloadAgent
    var trash: (URL) -> Bool = { (try? FileManager.default.trashItem(at: $0, resultingItemURL: nil)) != nil }
    var detach: (AppIdentity, [AppIdentity], [URL]) -> () -> Void = SystemTraces.detach
    var erase: (KeychainKey) -> Bool = SystemTraces.delete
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
    func run(_ app: AppIdentity, items chosen: [Leftover], others: [AppIdentity] = [], kept: [Leftover] = []) -> Result {
        // L'utilisateur a pu la remettre en place, ou en installer une autre version, entre-temps.
        if app.trashed != nil, Self.exists(app.url) || hasCopy(app) {
            return Result(stopped: "Une autre copie de \(app.title) est sur le Mac. Ses fichiers n'ont pas été touchés.")
        }
        guard quit(app) else {
            return Result(stopped: "\(app.title) ne s'est pas fermée. Quitte-la, puis recommence.")
        }
        let items = chosen.filter(\.keys.isEmpty)
        var result = Result()
        let finishDetaching = detach(app, others, kept.filter { $0.place == "Démarrage" }.map(\.url))
        if app.trashed == nil, !trash(app.url), !Self.isLink(app.url) { trashWithFinder([app.url]) }
        guard !Self.exists(app.url) else {
            return Result(refused: [app.url], stopped: "macOS a refusé de retirer \(app.title). Ses fichiers n'ont pas été touchés.")
        }
        result.trashed.append(app.url)
        finishDetaching()
        for item in items where item.place == "Démarrage" { unload(item.url) }
        let left = items.filter { Self.exists($0.url) && !trash($0.url) && $0.place != Leftover.temporary }.map(\.url)
        // Le Finder suivrait un lien, et jetterait ce qu'il désigne. Un dossier protégé lui est refusé aussi,
        // avec une alerte sans explication.
        let real = left.filter { !Self.isLink($0) && !Leftover.isProtected($0) }
        if !real.isEmpty { trashWithFinder(real) }
        for item in items {
            if !Self.exists(item.url) { result.trashed.append(item.url) }
            else if item.place != Leftover.temporary { result.refused.append(item.url) }
        }
        let keys = chosen.flatMap(\.keys)
        result.erased = keys.filter(erase).count
        result.keysLeft = keys.count - result.erased
        return result
    }

    /// Sans suivre les liens : un lien cassé existe.
    private static func exists(_ url: URL) -> Bool { type(url) != nil }

    private static func isLink(_ url: URL) -> Bool { type(url) == .typeSymbolicLink }

    private static func type(_ url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    /// Discord s'ouvre depuis ses propres données : le chemin ne suffit pas, l'identifiant compte aussi.
    static func isRunning(_ url: URL?, id: String?, as app: AppIdentity) -> Bool {
        guard let url else { return false }
        return url.path == app.url.path || url.path.hasPrefix(app.url.path + "/")
            || (id?.lowercased() == app.id.lowercased() && !TrashWatcher.isCopy(url))
    }

    private static func quitApp(_ app: AppIdentity) -> Bool {
        let running = { NSWorkspace.shared.runningApplications.filter { isRunning($0.bundleURL, id: $0.bundleIdentifier, as: app) } }
        // Jamais de force : l'app peut avoir un document à enregistrer.
        running().forEach { $0.terminate() }
        for _ in 0 ..< 50 where !running().isEmpty { Thread.sleep(forTimeInterval: 0.1) }
        return running().isEmpty
    }

    /// Un agent resté chargé relancerait un programme disparu. Ceux du système s'arrêtent au redémarrage.
    private static func unloadAgent(_ url: URL) {
        guard url.path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path),
              let label = NSDictionary(contentsOf: url)?["Label"] as? String else { return }
        SystemTraces.run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"])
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
        SystemTraces.run("/usr/bin/osascript", ["-e", script] + urls.map(\.path))
    }
}
