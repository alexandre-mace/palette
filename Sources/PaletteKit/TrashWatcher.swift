// Repère une app que l'utilisateur vient de mettre à la corbeille, pour proposer de nettoyer ses restes.
import AppKit

/// macOS interdit de lire la corbeille, mais dit où se trouve un fichier dont on connaît le numéro. On retient donc
/// celui de chaque app : une app jetée se distingue ainsi d'une app mise à jour, déplacée ou effacée.
final class TrashWatcher {
    private struct Known {
        let app: AppIdentity
        let file: FileNumber
        /// Faux tant qu'elle peut être en cours de copie : elle sera relue une fois complète.
        var settled: Bool
    }

    struct FileNumber: Equatable {
        let volume: fsid_t
        let inode: UInt64

        init?(_ url: URL) {
            var file = stat(), disk = statfs()
            guard lstat(url.path, &file) == 0, statfs(url.path, &disk) == 0 else { return nil }
            (volume, inode) = (disk.f_fsid, UInt64(file.st_ino))
        }

        /// Où il se trouve maintenant, corbeille comprise ; nil s'il n'existe plus.
        var url: URL? {
            var volume = volume, path = [CChar](repeating: 0, count: Int(PATH_MAX))
            return fsgetpath(&path, path.count, &volume, inode) > 0 ? URL(fileURLWithPath: String(cString: path)) : nil
        }

        static func == (a: Self, b: Self) -> Bool { a.inode == b.inode && a.volume.val == b.volume.val }
    }

    /// Appelé hors du fil principal.
    var onTrash: (AppIdentity) -> Void = { _ in }
    var folders = [URL(fileURLWithPath: "/Applications"),
                   FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
    var isTrash = TrashWatcher.isTrash
    var canRemove: (URL, String) -> Bool = { Uninstaller.canRemove($0, id: $1) }
    /// Une mise à jour jette parfois l'ancienne version juste avant de poser la nouvelle.
    var patience = 2.0
    /// Le calme après lequel une app copiée est complète.
    var calm = 5.0

    private let queue = DispatchQueue(label: "local.palette.trash", qos: .utility)
    private var known: [String: Known] = [:]
    private var changes = 0
    private var stream: FSEventStreamRef?

    deinit { close() }

    static func isTrash(_ url: URL) -> Bool { url.pathComponents.contains(".Trash") || url.pathComponents.contains(".Trashes") }

    /// Une autre copie, où qu'elle soit : ses fichiers servent encore.
    static func hasCopy(_ app: AppIdentity) -> Bool {
        NSWorkspace.shared.urlsForApplications(withBundleIdentifier: app.id).contains {
            isCopy($0) && FileManager.default.fileExists(atPath: $0.path)
        }
    }

    /// Discord et Battle.net rangent des copies d'eux-mêmes dans leurs données : ce sont des restes.
    static func isCopy(_ url: URL) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return !isTrash(url) && !url.path.hasPrefix(home + "/Library/") && !url.path.hasPrefix("/Library/")
    }

    func start() {
        guard stream == nil else { return }
        queue.async {
            self.known = [:]
            self.learn(settled: true)
        }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let changed: FSEventStreamCallback = { _, info, _, paths, _, _ in
            let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
            info.map { Unmanaged<TrashWatcher>.fromOpaque($0).takeUnretainedValue().check(paths) }
        }
        stream = FSEventStreamCreate(nil, changed, &context, folders.map(\.path) as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1, FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes))
        guard let stream else { return log.error("corbeille : surveillance impossible") }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
    }

    func stop() {
        close()
        queue.async { self.known = [:] }
    }

    private func close() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    /// Sur `queue`. Les apps absentes sont revues un peu plus tard, avant de conclure.
    private func check(_ paths: [String]) {
        // Un gros fichier ne se signale qu'une fois copié : l'app qui le reçoit sera relue.
        for path in known.keys where paths.contains(where: { $0.hasPrefix(path + "/") }) { known[path]?.settled = false }
        let missing = known.filter { FileNumber($0.value.app.url) == nil }.map(\.key)
        learn(settled: false)
        changes += 1
        let now = changes
        queue.asyncAfter(deadline: .now() + calm) { [weak self] in if self?.changes == now { self?.settle() } }
        guard !missing.isEmpty else { return }
        queue.asyncAfter(deadline: .now() + patience) { [weak self] in missing.forEach { self?.conclude($0) } }
    }

    private func conclude(_ path: String) {
        guard let old = known[path], FileNumber(old.app.url) == nil else { return }
        known[path] = nil
        // Une copie ailleurs, ou une app déplacée dans un autre dossier, garde ses fichiers.
        guard let place = old.file.url, isTrash(place),
              !known.values.contains(where: { $0.app.id.lowercased() == old.app.id.lowercased() }) else { return }
        log.notice("app jetée à la corbeille : \(old.app.id, privacy: .public)")
        var app = old.app
        app.trashed = place
        onTrash(app)
    }

    private func settle() {
        for (path, old) in known where !old.settled && FileNumber(old.app.url) == old.file {
            known[path] = Known(app: AppIdentity(full: old.app.url) ?? old.app, file: old.file, settled: true)
        }
    }

    /// Retient les apps nouvelles ou remplacées. Celles qui manquent restent, pour être reconnues.
    private func learn(settled: Bool) {
        for url in folders.flatMap({ Launcher.bundles(in: $0, depth: 2) }) {
            guard let file = FileNumber(url), known[url.path]?.file != file,
                  let brief = AppIdentity(brief: url), canRemove(url, brief.id) else { continue }
            known[url.path] = Known(app: AppIdentity(full: url) ?? brief, file: file, settled: settled)
        }
    }
}
