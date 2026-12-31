// L'état de la fenêtre : le mode, ce qui est tapé, les résultats et la sélection.
import AppKit
import SwiftUI

final class PaletteModel: ObservableObject {
    /// Une section de résultats. Les indices se suivent d'une section à l'autre.
    struct Section<Item> {
        let title: String
        let items: [Item]
    }

    enum Key { case up, down, left, right, enter, plainEnter, copy, escape, backspace, filter(Int), pin, delete }

    static let emojiColumns = 10
    static let lucideColumns = 9

    @Published private(set) var mode = Mode.root
    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            if mode == .root { searchFiles() }
            refresh()
        }
    }
    @Published private(set) var selection = 0
    @Published private(set) var filter: ClipKind?
    @Published private(set) var roots: [Section<RootItem>] = []
    @Published private(set) var clips: [Section<Clip>] = []
    @Published private(set) var emojis: [Section<Emoji>] = []
    @Published private(set) var icons: [Section<LucideIcon>] = []
    @Published private(set) var removal: Removal?
    @Published private(set) var translated: Translated?
    @Published private(set) var speed = SpeedState.running
    /// Change à chaque ouverture, pour remettre le curseur dans le champ et la liste en haut.
    @Published private(set) var session = 0

    let store: ClipStore
    private let usage: Usage
    private let pins: Pins
    private var files: [RootItem] = []
    private var items = Launcher.commands
    /// Vrai quand Échap ramène à l'accueil au lieu de fermer.
    private(set) var cameFromRoot = false
    private var rows: [Range<Int>] = []

    var close: () -> Void = {}
    /// Ferme la fenêtre, puis colle ce qui vient d'être mis dans le presse-papiers.
    var closeAndPaste: () -> Void = {}
    /// Ce que dit l'historique vide, selon que l'enregistrement tourne ou non.
    var emptyHistory: () -> String = { "Ce que tu copies apparaîtra ici" }
    /// Remontre la fenêtre, fermée par une demande de mot de passe.
    var reopen: () -> Void = {}
    var onClosed: () -> Void = {}
    var uninstaller = Uninstaller()
    var findFiles = FileSearch.find
    var translate = Translator.translate
    /// Le texte sélectionné dans l'app du dessous, à traduire d'office.
    var selectedText: () -> String? = { nil }
    /// Sélectionne le contenu du champ, pour que la frappe le remplace.
    var selectQuery: () -> Void = {}
    var measure: (@escaping (Speed?) -> Void) -> Void = { _ in }
    var cancelMeasure: () -> Void = {}
    var runTool: (Tool) -> Void = { _ in }
    /// À appeler après chaque écriture dans le presse-papiers.
    var wrote: () -> Void = {}

    init(store: ClipStore, usage: Usage, pins: Pins) {
        self.store = store
        self.usage = usage
        self.pins = pins
    }

    // MARK: - Ouverture

    func open(_ mode: Mode) {
        cameFromRoot = false
        show(mode)
        DispatchQueue.global(qos: .userInitiated).async {
            let found = Launcher.commands + Launcher.scan()
            DispatchQueue.main.async {
                self.items = found
                if self.mode == .root || self.mode == .uninstall { self.refresh(keepingSelection: true) }
            }
        }
    }

    private func show(_ mode: Mode) {
        self.mode = mode
        filter = nil
        files = []
        removal = nil
        reversed = false
        cancelMeasure()
        let text = mode == .translate ? selectedText() ?? "" : ""
        query = text
        session += 1
        refresh()
        if !text.isEmpty { selectQuery() }
        if mode == .speed { startMeasure() }
    }

    /// La fenêtre s'est fermée : un test de débit n'a plus personne à qui répondre.
    func closed() {
        cancelMeasure()
        onClosed()
    }

    func goBack() {
        if let removal { return removal.app.trashed == nil ? show(.uninstall) : close() }
        guard mode != .root, cameFromRoot else { return close() }
        cameFromRoot = false
        show(.root)
    }

    /// Une copie faite ou un texte reconnu pendant que la fenêtre est ouverte.
    func clipsChanged() { if mode == .clipboard { refreshKeepingClip(selectedClip?.id) } }

    // MARK: - Résultats

    private func refresh(keepingSelection: Bool = false) {
        switch mode {
        case .root:
            roots = rootSections()
            rows = Grid.rows(roots.map(\.items.count), columns: 1)
        case .clipboard:
            clips = clipSections()
            rows = Grid.rows(clips.map(\.items.count), columns: 1)
        case .emoji:
            emojis = catalogSections(Catalog.emojis, found: Catalog.searchEmojis(query), prefix: "emoji:", key: \.emoji,
                                     frequent: Self.emojiColumns * 2) { all in
                Dictionary(grouping: all, by: \.group).sorted { $0.key < $1.key }
                    .map { Section(title: Emoji.groups[$0.key] ?? "", items: $0.value) }
            }
            rows = Grid.rows(emojis.map(\.items.count), columns: Self.emojiColumns)
        case .lucide:
            icons = catalogSections(Catalog.lucide, found: Catalog.searchLucide(query), prefix: "lucide:", key: \.name,
                                    frequent: Self.lucideColumns * 2) { [Section(title: "Toutes les icônes", items: $0)] }
            rows = Grid.rows(icons.map(\.items.count), columns: Self.lucideColumns)
        case .translate:
            rows = []
            startTranslation()
        case .speed: rows = []
        case .uninstall:
            if let removal {
                rows = Grid.rows([1 + removal.items.count], columns: 1)
            } else {
                roots = removableSections()
                rows = Grid.rows(roots.map(\.items.count), columns: 1)
            }
        }
        let last = max(0, (rows.last?.upperBound ?? 1) - 1)
        guard !keepingSelection else { return selection = min(selection, last) }
        // Le presse-papiers s'ouvre sur la dernière copie, sous les favoris.
        let pinned = mode == .clipboard && query.isEmpty ? clips.first?.items.filter(\.pinned).count ?? 0 : 0
        selection = min(pinned, last)
    }

    private func rootSections() -> [Section<RootItem>] {
        let text = query.trimmingCharacters(in: .whitespaces)
        if !text.isEmpty {
            let result = Calculator.evaluate(text).map {
                RootItem(id: "result", title: Calculator.format($0, grouped: true), detail: "Résultat",
                         target: .result(Calculator.format($0, grouped: false)), match: "", keywords: [])
            }
            let finder = RootItem(id: "finder", title: "Chercher « \(text) » dans le Finder", detail: "Recherche complète",
                                  target: .finder(text), match: "", keywords: [])
            return [Section(title: "Calcul", items: [result].compactMap { $0 }),
                    Section(title: "Résultats", items: Array(Launcher.search(query, in: items, usage: usage).prefix(30))),
                    Section(title: "Fichiers et dossiers", items: files), Section(title: "Ailleurs", items: [finder])]
                .filter { !$0.items.isEmpty }
        }
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let recent = (usage.top("app:", limit: 6).map { "app:" + $0 } + usage.top("setting:", limit: 3).map { "setting:" + $0 })
            .sorted { usage.weight($0) > usage.weight($1) }
            .filter { !pins.ids.contains($0) }.compactMap { byID[$0] }.prefix(6)
        return [Section(title: "Favoris", items: pins.ids.compactMap { byID[$0] }), Section(title: "Commandes", items: Launcher.commands), Section(title: "Souvent utilisés", items: Array(recent))]
            .filter { !$0.items.isEmpty }
    }

    /// Les fichiers arrivent après le reste, sous la sélection qu'ils ne déplacent pas.
    private func searchFiles() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count >= FileSearch.minimum else { return files = [] }
        // En attendant, ceux d'avant qui répondent encore.
        files.removeAll { Matcher.score(Matcher.fold(text), title: $0.match) == nil }
        let typed = query
        findFiles(text, { [usage] in usage.weight($0) }, { [weak self] in self?.mode == .root && self?.query == typed }) { [weak self] found in
            guard let self else { return }
            let chosen = self.selection > 0 ? self.selectedRoot?.id : nil
            self.files = found
            self.refreshKeepingRoot(chosen)
        }
    }

    private func refreshKeepingRoot(_ id: String?) {
        refresh(keepingSelection: true)
        if let index = roots.flatMap(\.items).firstIndex(where: { $0.id == id }) { selection = index }
    }

    private func removableSections() -> [Section<RootItem>] {
        let apps = items.filter(\.removable)
        let found = query.trimmingCharacters(in: .whitespaces).isEmpty
            ? apps.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            : Launcher.search(query, in: apps, usage: usage)
        return found.isEmpty ? [] : [Section(title: "Apps installées", items: found)]
    }

    private func clipSections() -> [Section<Clip>] {
        let words = Matcher.fold(query).split(separator: " ")
        let found = store.clips.filter { clip in
            (filter == nil || clip.kind == filter) && words.allSatisfy { clip.searchable.contains($0) }
        }
        let calendar = Calendar.current, now = Date()
        let groups = Dictionary(grouping: found) { clip -> Int in
            if clip.pinned { return 0 }
            if calendar.isDateInToday(clip.used) { return 1 }
            if calendar.isDateInYesterday(clip.used) { return 2 }
            return now.timeIntervalSince(clip.used) < 7 * 86_400 ? 3 : 4
        }
        let titles = ["Favoris", "Aujourd’hui", "Hier", "Cette semaine", "Plus ancien"]
        return groups.sorted { $0.key < $1.key }.map { Section(title: titles[$0.key], items: $0.value) }
    }

    private func catalogSections<T>(_ all: [T], found: [T], prefix: String, key: KeyPath<T, String>, frequent: Int,
                                    grouped: ([T]) -> [Section<T>]) -> [Section<T>] {
        if !query.trimmingCharacters(in: .whitespaces).isEmpty {
            // Dans les réponses, l'habitude passe devant : 👍 avant 👎 pour qui n'utilise que lui.
            let used = found.enumerated().sorted {
                let (a, b) = (usage.weight(prefix + $0.element[keyPath: key]), usage.weight(prefix + $1.element[keyPath: key]))
                return a != b ? a > b : $0.offset < $1.offset
            }
            return found.isEmpty ? [] : [Section(title: "Résultats", items: used.map(\.element))]
        }
        let byKey = Dictionary(all.map { ($0[keyPath: key], $0) }, uniquingKeysWith: { first, _ in first })
        let top = usage.top(prefix, limit: frequent).compactMap { byKey[$0] }
        return (top.isEmpty ? [] : [Section(title: "Souvent utilisés", items: top)]) + grouped(all)
    }

    /// La sélection suit sa copie quand la liste bouge autour d'elle.
    private func refreshKeepingClip(_ id: Int64?) {
        refresh(keepingSelection: true)
        if let index = clips.flatMap(\.items).firstIndex(where: { $0.id == id }) { selection = index }
    }

    // MARK: - Sélection

    private func item<T>(_ sections: [Section<T>]) -> T? {
        var index = selection
        for section in sections {
            if index < section.items.count { return section.items[index] }
            index -= section.items.count
        }
        return nil
    }

    var selectedRoot: RootItem? { mode == .root ? item(roots) : nil }
    func isPinned(_ item: RootItem) -> Bool { pins.ids.contains(item.id) }
    var selectedClip: Clip? { mode == .clipboard ? item(clips) : nil }
    var selectedEmoji: Emoji? { mode == .emoji ? item(emojis) : nil }
    var selectedIcon: LucideIcon? { mode == .lucide ? item(icons) : nil }

    func select(_ index: Int) { selection = index }

    func setFilter(_ kind: ClipKind?) {
        filter = kind
        refresh()
    }

    // MARK: - Clavier

    /// Vrai quand la touche a servi ; sinon elle va au champ de recherche.
    func handle(_ key: Key) -> Bool {
        if Date() < deaf, mode == .uninstall { return true }
        switch key {
        case .up: selection = Grid.move(selection, rows: rows, by: -1)
        case .down: selection = Grid.move(selection, rows: rows, by: 1)
        case .left, .right:
            // Dans une grille, les flèches se déplacent ; dans une liste, elles restent au texte.
            guard mode == .emoji || mode == .lucide else { return false }
            let delta = if case .left = key { -1 } else { 1 }
            selection = min(max(0, selection + delta), max(0, (rows.last?.upperBound ?? 1) - 1))
        case .enter: run(.paste)
        case .plainEnter: run(.plain)
        case .copy: run(.copy)
        case .escape: if query.isEmpty { goBack() } else { query = "" }
        case .backspace:
            guard query.isEmpty, mode != .root, cameFromRoot else { return false }
            goBack()
        case .filter where mode == .translate:
            reversed.toggle()
            startTranslation()
        case .filter(let step):
            guard mode == .clipboard else { return true }
            let all: [ClipKind?] = [nil] + ClipKind.allCases
            setFilter(all[(all.firstIndex(of: filter)! + step + all.count) % all.count])
        case .pin where mode == .root:
            guard let item = selectedRoot, item.canPin else { return true }
            pins.toggle(item.id)
            refreshKeepingRoot(item.id)
        case .pin:
            guard let clip = selectedClip else { return true }
            attempt { try store.setPinned(clip.id, !clip.pinned) }
            refreshKeepingClip(clip.id)
        case .delete where mode == .uninstall:
            guard removal != nil else { return false }
            remove()
        case .delete:
            guard let clip = selectedClip else { return false }
            attempt { try store.delete(clip.id) }
        }
        return true
    }

    // MARK: - Traduction et débit

    /// Vrai quand ⇥ a retourné le sens reconnu.
    private var reversed = false
    private var translation: Task<Void, Never>?

    private func startTranslation() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            translation?.cancel()
            return translated = nil
        }
        var (from, to) = Translator.direction(of: text)
        if reversed { (from, to) = (to, from) }
        let wanted = Translated(text: text, from: from, to: to)
        // Une espace tapée à la fin ne relance rien ; un échec se retente, la langue a pu être téléchargée.
        if let translated, translated.text == text, translated.from == from {
            guard case .failed = translated.state else { return }
        }
        translation?.cancel()
        translated = wanted
        translation = Task { @MainActor [translate] in
            // Le temps de finir de taper.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            var result = wanted
            do {
                result.state = .done(try await translate(text, from, to))
            } catch {
                result.state = .failed((error as? Translator.Failure)?.message ?? "La traduction a échoué")
                log.error("traduction : \(String(describing: error), privacy: .public)")
            }
            if !Task.isCancelled, self.translated == wanted { self.translated = result }
        }
    }

    private func startMeasure() {
        speed = .running
        measure { [weak self] result in
            guard let self, self.mode == .speed else { return }
            self.speed = result.map(SpeedState.done) ?? .failed
        }
    }

    // MARK: - Désinstallation

    private var search = UUID()
    private(set) var removing = false
    /// Les apps retirées d'ici : leur arrivée dans la corbeille n'est pas une nouvelle.
    private var removed: [String: Date] = [:]
    /// La fenêtre s'est ouverte seule : une touche déjà partie vers le Finder ne doit rien jeter.
    private var deaf = Date.distantPast

    private func choose(_ url: URL) {
        guard !removing, let brief = AppIdentity(brief: url) else { return NSSound.beep() }
        query = ""
        let wanted = UUID()
        search = wanted
        removal = Removal(app: brief)
        refresh()
        DispatchQueue.global(qos: .userInitiated).async {
            let app = AppIdentity(full: url) ?? brief
            let others = Launcher.appURLs().filter { $0 != url }.map(AppIdentity.init(neighbour:))
            let search = Leftovers(app: app, others: others), size = Leftovers.size(url)
            let items = search.find() + [Leftovers.row(for: search.keys(), of: app)].compactMap { $0 }
            DispatchQueue.main.async {
                // L'utilisateur a pu revenir en arrière, ou choisir une autre app entre-temps.
                guard self.search == wanted, self.mode == .uninstall, self.removal?.state == .searching else { return }
                self.present(app, size: size, items: items, others: others)
            }
        }
    }

    func present(_ app: AppIdentity, size: Int64?, items: [Leftover], others: [AppIdentity] = []) {
        guard mode == .uninstall else { return }
        removal = Removal(app: app, appSize: size, items: items, others: others, checked: Set(items.filter(\.sure).map(\.id)), state: .ready)
        refresh()
    }

    /// Pour une app que cette fenêtre retire, ou vient de retirer.
    func isRemoved(_ app: AppIdentity) -> Bool {
        guard let date = removed[app.url.path] else { return false }
        return removing || date.timeIntervalSinceNow > -30
    }

    /// Les restes d'une app que l'utilisateur vient de jeter lui-même : nil quand il n'y a rien à lui proposer.
    static func leftovers(of app: AppIdentity) -> Removal? {
        guard !TrashWatcher.hasCopy(app) else { return nil }
        let others = Launcher.appURLs().map(AppIdentity.init(neighbour:))
        let search = Leftovers(app: app, others: others)
        let items = search.find()
        guard items.contains(where: \.sure) else { return nil }
        return Removal(app: app, items: items + [Leftovers.row(for: search.keys(), of: app)].compactMap { $0 }, others: others,
                       checked: Set(items.filter(\.sure).map(\.id)), state: .ready)
    }

    /// Ouvre la fenêtre sur ses restes.
    func offer(_ found: Removal) {
        open(.uninstall)
        removal = found
        deaf = Date(timeIntervalSinceNow: 1.5)
        refresh()
    }

    /// Coche ou décoche. La première ligne est l'app, toujours retirée.
    func toggleLeftover() {
        guard removal?.state == .ready, selection > 0, let item = removal?.items[selection - 1] else { return }
        if removal?.checked.remove(item.id) == nil { removal?.checked.insert(item.id) }
    }

    private func remove() {
        guard !removing, mode == .uninstall, let current = removal, current.state == .ready else { return }
        removing = true
        if current.app.trashed == nil { removed[current.app.url.path] = Date() }
        removal?.state = .working
        log.notice("désinstallation : \(current.app.id, privacy: .public), \(current.chosen.count) éléments")
        DispatchQueue.global(qos: .userInitiated).async {
            let result = self.uninstaller.run(current.app, items: current.chosen, others: current.others,
                                              kept: current.items.filter { !current.checked.contains($0.id) })
            DispatchQueue.main.async { self.finish(current, result) }
        }
    }

    private func finish(_ old: Removal, _ result: Uninstaller.Result) {
        log.notice("désinstallation finie : \(result.trashed.count) à la corbeille, \(result.refused.count) refusés")
        removing = false
        if old.app.trashed == nil { removed[old.app.url.path] = Date() }
        var new = old
        new.items = old.items.filter { $0.keys.isEmpty && result.refused.contains($0.url) }
        new.checked = []
        if let stopped = result.stopped {
            new.state = .stopped(stopped)
            removed[old.app.url.path] = nil
        } else {
            items.removeAll { $0.id == "app:\(old.app.url.path)" }
            let gone = result.trashed.count - 1, kept = old.items.count - old.checked.count
            let locked = result.refused.allSatisfy(Leftover.isProtected)
            new.state = .done((result.refused.isEmpty
                ? "\(old.app.title) est à la corbeille" + (gone > 0 ? ", avec \(gone) de ses fichiers et dossiers." : ".")
                    + (kept > 0 ? " Gardés : \(kept)." : "")
                : "\(old.app.title) est à la corbeille. " + (locked
                    ? "macOS te laisse jeter toi-même ces éléments protégés : ⌘↩ les montre dans le Finder."
                    : "macOS a refusé ces éléments : ⌘↩ les montre dans le Finder."))
                + (result.erased > 0 ? " Clés du trousseau effacées : \(result.erased)." : "")
                + (result.keysLeft > 0 ? " Clés que macOS a gardées : \(result.keysLeft)." : ""))
        }
        mode = .uninstall
        query = ""
        removal = new
        refresh()
        // L'app elle-même n'est plus dans la liste.
        if !new.items.isEmpty { selection = 1 }
        reopen()
    }

    private func revealInFinder() {
        guard let removal else { return }
        let urls: [URL]
        switch removal.state {
        case .ready: urls = [selection == 0 ? removal.app.trashed ?? removal.app.url : removal.items[selection - 1].url]
        case .done where !removal.items.isEmpty: urls = removal.items.map(\.url)
        default: return
        }
        close()
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    private func attempt(_ change: () throws -> Void) {
        do { try change() } catch { log.error("historique : \(error.localizedDescription, privacy: .public)") }
        refresh(keepingSelection: true)
    }

    enum Action { case paste, plain, copy }

    func run(_ action: Action) {
        switch mode {
        case .root:
            guard let item = selectedRoot else { return }
            switch item.target {
            case .result(let text):
                Paster.write(text)
                return finish(action)
            case .finder(let text):
                close()
                if !NSWorkspace.shared.showSearchResults(forQueryString: text) { NSSound.beep() }
                return
            case .app(let url) where action == .copy, .file(let url, _) where action == .copy:
                close()
                return NSWorkspace.shared.activateFileViewerSelecting([url])
            default: usage.record(item.id)
            }
            switch item.target {
            case .result, .finder: break
            case .file(let url, _):
                close()
                // Refusé : fichier effacé depuis, ou sans app pour l'ouvrir. Le Finder montre au moins où il est.
                if !NSWorkspace.shared.open(url) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            case .mode(let mode):
                cameFromRoot = true
                show(mode)
            case .tool(let tool):
                close()
                runTool(tool)
            case .app(let url):
                close()
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
            case .setting(let id):
                close()
                if let url = URL(string: "x-apple.systempreferences:\(id)") { NSWorkspace.shared.open(url) }
            }
        case .clipboard:
            guard let clip = selectedClip else { return }
            guard Paster.write(clip, from: store, plain: action == .plain) else {
                log.error("copie illisible, rien n'est collé")
                return NSSound.beep()
            }
            try? store.touch(clip.id)
            finish(action)
        case .emoji:
            guard let emoji = selectedEmoji else { return }
            usage.record("emoji:" + emoji.emoji)
            Paster.write(emoji.emoji)
            finish(action)
        case .uninstall:
            if removal != nil { return action == .copy ? revealInFinder() : toggleLeftover() }
            if case .app(let url) = item(roots)?.target { choose(url) }
        case .translate:
            guard let translated else { return }
            if action == .plain {
                close()
                if let url = Translator.googleURL(translated) { NSWorkspace.shared.open(url) }
                return
            }
            guard case .done(let text) = translated.state else { return NSSound.beep() }
            Paster.write(text)
            finish(action)
        case .speed:
            switch (action, speed) {
            case (_, .running): return
            case (.copy, .done(let result)):
                Paster.write(result.text)
                finish(.copy)
            default: startMeasure()
            }
        case .lucide:
            guard let icon = selectedIcon else { return }
            usage.record("lucide:" + icon.name)
            Paster.write(action == .copy ? icon.svg : action == .plain ? icon.name : icon.jsx)
            finish(action)
        }
    }

    private func finish(_ action: Action) {
        wrote()
        action == .copy ? close() : closeAndPaste()
    }
}
