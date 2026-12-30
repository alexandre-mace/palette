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
    @Published var query = "" { didSet { if query != oldValue { refresh() } } }
    @Published private(set) var selection = 0
    @Published private(set) var filter: ClipKind?
    @Published private(set) var roots: [Section<RootItem>] = []
    @Published private(set) var clips: [Section<Clip>] = []
    @Published private(set) var emojis: [Section<Emoji>] = []
    @Published private(set) var icons: [Section<LucideIcon>] = []
    /// Change à chaque ouverture, pour remettre le curseur dans le champ et la liste en haut.
    @Published private(set) var session = 0

    let store: ClipStore
    private let usage: Usage
    private var items = Launcher.commands
    /// Vrai quand Échap ramène à l'accueil au lieu de fermer.
    private(set) var cameFromRoot = false
    private var rows: [Range<Int>] = []

    var close: () -> Void = {}
    /// Ferme la fenêtre, puis colle ce qui vient d'être mis dans le presse-papiers.
    var closeAndPaste: () -> Void = {}
    /// Ce que dit l'historique vide, selon que l'enregistrement tourne ou non.
    var emptyHistory: () -> String = { "Ce que tu copies apparaîtra ici" }
    /// À appeler après chaque écriture dans le presse-papiers.
    var wrote: () -> Void = {}

    init(store: ClipStore, usage: Usage) {
        self.store = store
        self.usage = usage
    }

    // MARK: - Ouverture

    func open(_ mode: Mode) {
        cameFromRoot = false
        show(mode)
        DispatchQueue.global(qos: .userInitiated).async {
            let found = Launcher.commands + Launcher.scan()
            DispatchQueue.main.async {
                self.items = found
                if self.mode == .root { self.refresh(keepingSelection: true) }
            }
        }
    }

    private func show(_ mode: Mode) {
        self.mode = mode
        filter = nil
        query = ""
        session += 1
        refresh()
    }

    func goBack() {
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
        }
        let last = max(0, (rows.last?.upperBound ?? 1) - 1)
        guard !keepingSelection else { return selection = min(selection, last) }
        // Le presse-papiers s'ouvre sur la dernière copie, sous les favoris.
        let pinned = mode == .clipboard && query.isEmpty ? clips.first?.items.filter(\.pinned).count ?? 0 : 0
        selection = min(pinned, last)
    }

    private func rootSections() -> [Section<RootItem>] {
        if !query.trimmingCharacters(in: .whitespaces).isEmpty {
            let found = Launcher.search(query, in: items, usage: usage)
            return found.isEmpty ? [] : [Section(title: "Résultats", items: Array(found.prefix(30)))]
        }
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let recent = (usage.top("app:", limit: 6).map { "app:" + $0 } + usage.top("setting:", limit: 3).map { "setting:" + $0 })
            .sorted { usage.weight($0) > usage.weight($1) }
            .compactMap { byID[$0] }.prefix(6)
        return [Section(title: "Commandes", items: Launcher.commands), Section(title: "Souvent utilisés", items: Array(recent))]
            .filter { !$0.items.isEmpty }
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
        case .filter(let step):
            guard mode == .clipboard else { return true }
            let all: [ClipKind?] = [nil] + ClipKind.allCases
            setFilter(all[(all.firstIndex(of: filter)! + step + all.count) % all.count])
        case .pin:
            guard let clip = selectedClip else { return true }
            attempt { try store.setPinned(clip.id, !clip.pinned) }
            refreshKeepingClip(clip.id)
        case .delete:
            guard let clip = selectedClip else { return false }
            attempt { try store.delete(clip.id) }
        }
        return true
    }

    private func attempt(_ change: () throws -> Void) {
        do { try change() } catch { log.error("historique : \(error.localizedDescription, privacy: .public)") }
        refresh(keepingSelection: true)
    }

    enum Action { case paste, plain, copy }

    func run(_ action: Action) {
        switch mode {
        case .root:
            guard let item = item(roots) else { return }
            usage.record(item.id)
            switch item.target {
            case .mode(let mode):
                cameFromRoot = true
                show(mode)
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
