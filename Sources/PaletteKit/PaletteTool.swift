// Palette : la fenêtre de ⌘ Espace. Elle ouvre les apps et les Réglages, et cherche dans l'historique du
// presse-papiers, les emojis et les icônes Lucide, en remplacement de Raycast. Elle traduit, prend une couleur,
// bloque le clavier, teste la connexion et désinstalle une app avec ses fichiers.
// Le module sert l'app autonome et l'app Tray, qui regroupe les outils sous une seule icône.
import AppKit
import Carbon
import OSLog

let log = Logger(subsystem: "local.palette", category: "palette")

/// L'outil, sans élément de barre des menus : l'app qui l'accueille ajoute `menuItems()` à son menu.
public final class PaletteTool: NSObject {
    private static let retentions: [(days: Int, title: String)] = [
        (7, "7 jours"), (30, "1 mois"), (90, "3 mois"), (365, "1 an"),
    ]
    /// Les apps de mots de passe, exclues d'office.
    private static let defaultExclusions = [
        "com.apple.Passwords", "com.apple.keychainaccess", "me.proton.pass.electron", "me.proton.pass.catalyst",
        "com.1password.1password", "com.bitwarden.desktop",
    ]

    /// Appelé quand l'enregistrement est activé ou coupé, et quand l'historique est effacé.
    public var onChange: (() -> Void)?
    /// Le domaine de l'app autonome, pour que les réglages soient les mêmes dans les deux apps.
    private let defaults = UserDefaults(suiteName: "local.palette") ?? .standard
    private let watcher = PasteboardWatcher()
    private let trash = TrashWatcher()
    /// Les apps jetées, tant que la fenêtre sert à autre chose.
    private var offers: [Removal] = []
    private let hotKeys = HotKeys()
    private let speedTest = SpeedTest()
    private let keyboard = KeyboardLock()
    private var store: ClipStore?
    private var model: PaletteModel?
    private var panel: PalettePanel?
    private var purgeTimer: Timer?
    /// Demandé une seule fois par lancement : la fenêtre de macOS ne doit pas revenir à chaque collage.
    private var askedPermission = false

    /// Vrai quand les copies vont dans l'historique.
    public private(set) var enabled: Bool {
        get { defaults.object(forKey: "recording") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "recording") }
    }

    /// Vrai quand une app mise à la corbeille ouvre la fenêtre sur ses restes.
    private var cleansTrashed: Bool {
        get { defaults.object(forKey: "cleansTrashed") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "cleansTrashed") }
    }

    private var retention: Int {
        get { defaults.object(forKey: "retentionDays") as? Int ?? 90 }
        set { defaults.set(newValue, forKey: "retentionDays") }
    }

    private var exclusions: [String] {
        get { defaults.stringArray(forKey: "excludedApps") ?? Self.defaultExclusions }
        set { defaults.set(newValue, forKey: "excludedApps") }
    }

    public override init() { super.init() }

    public func start() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("local.palette", isDirectory: true)
        do {
            let store = try ClipStore(folder: folder)
            let model = PaletteModel(store: store, usage: Usage(file: folder.appendingPathComponent("usage.json")), pins: Pins(file: folder.appendingPathComponent("pins.json")))
            let panel = PalettePanel(model: model)
            model.close = { [weak panel] in panel?.dismiss() }
            model.closeAndPaste = { [weak self] in self?.closeAndPaste() }
            model.reopen = { [weak panel] in if panel?.isVisible == false { panel?.present() } }
            model.selectedText = Translator.selectedText
            model.selectQuery = { [weak panel] in panel?.selectQuery() }
            model.measure = { [speedTest] in speedTest.run($0) }
            model.cancelMeasure = { [speedTest] in speedTest.cancel() }
            model.runTool = { [weak self] in self?.run($0) }
            model.wrote = { [weak self] in self?.watcher.ignoreCurrent() }
            model.emptyHistory = { [weak self] in
                if self?.enabled == false { return "L'historique est en pause" }
                return PasteboardWatcher.denied ? "macOS refuse la lecture du presse-papiers" : "Ce que tu copies apparaîtra ici"
            }
            (self.store, self.model, self.panel) = (store, model, panel)
        } catch {
            log.error("ouverture de l'historique : \(error.localizedDescription, privacy: .public)")
            return
        }
        watcher.isExcluded = { [weak self] in self?.exclusions.contains($0) ?? false }
        watcher.onCopy = { [weak self] in self?.record($0) }
        if enabled { watcher.start() }
        trash.onTrash = { [weak self] app in
            DispatchQueue.main.async {
                guard let self, self.model?.isRemoved(app) == false else { return }
                self.look(app)
            }
        }
        model?.onClosed = { [weak self] in
            // Le temps de coller dans l'app du dessous.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.offerNext() }
        }
        if cleansTrashed { trash.start() }
        log.notice("presse-papiers lisible : \(!PasteboardWatcher.denied), collage autorisé : \(Paster.allowed)")
        registerHotKeys()
        purge()
        purgeTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3_600, repeats: true) { [weak self] _ in self?.purge() }
        // La première recherche d'emoji ou d'icône n'attend pas la lecture des données.
        DispatchQueue.global(qos: .utility).async { _ = (Catalog.emojis.count, Catalog.lucide.count) }
        FileSearch.warmUp()
    }

    private func registerHotKeys() {
        let shortcuts: [(RootItem.Target, HotKeys.Shortcut, String)] = [
            (.mode(.root), .init(key: kVK_Space, modifiers: cmdKey), "⌘ Espace"),
            (.mode(.clipboard), .init(key: kVK_ANSI_V, modifiers: controlKey | optionKey), "⌃⌥V"),
            (.mode(.emoji), .init(key: kVK_ANSI_E, modifiers: controlKey | optionKey), "⌃⌥E"),
            (.mode(.lucide), .init(key: kVK_ANSI_L, modifiers: controlKey | optionKey), "⌃⌥L"),
            (.mode(.translate), .init(key: kVK_ANSI_T, modifiers: controlKey | optionKey), "⌃⌥T"),
            (.tool(.color), .init(key: kVK_ANSI_C, modifiers: controlKey | optionKey), "⌃⌥C"),
        ]
        for (target, shortcut, name) in shortcuts {
            let action = { [weak self] in
                switch target {
                case .mode(let mode): self?.toggle(mode)
                case .tool(let tool): self?.run(tool)
                default: break
                }
            }
            if hotKeys.register(shortcut, action: action) {
                log.notice("raccourci enregistré : \(name, privacy: .public)")
            } else {
                log.error("raccourci refusé par macOS : \(name, privacy: .public)")
            }
        }
    }

    /// Le même raccourci ouvre et ferme.
    private func toggle(_ mode: Mode) {
        log.info("raccourci reçu : \(mode.title, privacy: .public)")
        guard let panel, let model else { return }
        if panel.isVisible, model.mode == mode || mode == .root { return panel.dismiss() }
        model.open(mode)
        panel.present()
    }

    private func run(_ tool: Tool) {
        log.info("commande : \(tool.rawValue, privacy: .public)")
        panel?.dismiss()
        switch tool {
        case .color: ColorPicker.pick()
        case .keyboard:
            guard !keyboard.start() else { return }
            log.error("clavier non bloqué : macOS refuse")
            Toast.show("macOS n'autorise pas à bloquer le clavier")
            Paster.askPermission()
        }
    }

    /// Ouvre la fenêtre d'accueil.
    public func open() {
        guard let panel, let model else { return }
        model.open(.root)
        panel.present()
    }

    private func closeAndPaste() {
        panel?.dismiss()
        guard Paster.allowed else {
            log.notice("collage impossible sans autorisation : le contenu reste dans le presse-papiers")
            if !askedPermission { Paster.askPermission() }
            askedPermission = true
            return
        }
        // Le temps que l'app du dessous reprenne le clavier.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { Paster.paste() }
    }

    // MARK: - App jetée

    private func look(_ app: AppIdentity) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let found = PaletteModel.leftovers(of: app) else { return }
            DispatchQueue.main.async {
                guard let self, self.cleansTrashed else { return }
                self.offers.append(found)
                self.offerNext()
            }
        }
    }

    private func offerNext() {
        guard let panel, let model, !panel.isVisible, !model.removing, !offers.isEmpty else { return }
        let next = offers.removeFirst()
        guard !FileManager.default.fileExists(atPath: next.app.url.path) else { return offerNext() }
        model.offer(next)
        panel.present()
    }

    // MARK: - Historique

    private func record(_ new: NewClip) {
        do {
            guard let store, let clip = try store.add(new) else { return }
            log.info("copie enregistrée : \(clip.kind.rawValue, privacy: .public), \(clip.bytes) octets")
            model?.clipsChanged()
            guard clip.kind == .image, clip.ocr.isEmpty, let url = store.imageURL(clip) else { return }
            PasteboardWatcher.recognizeText(url) { [weak self] text in
                guard !text.isEmpty else { return }
                try? self?.store?.setOCR(clip.id, text)
                self?.model?.clipsChanged()
            }
        } catch {
            log.error("copie non enregistrée : \(error.localizedDescription, privacy: .public)")
        }
    }

    private func purge() {
        do { try store?.purge(before: Date(timeIntervalSinceNow: -Double(retention) * 86_400)) }
        catch { log.error("purge : \(error.localizedDescription, privacy: .public)") }
    }

    public func toggle() {
        enabled.toggle()
        enabled ? watcher.start() : watcher.stop()
        onChange?()
    }

    /// Une autorisation de macOS manque.
    public var needsAccess: Bool { enabled && (PasteboardWatcher.denied || !Paster.allowed) }

    public var subtitle: String {
        guard enabled else { return "En pause" }
        if PasteboardWatcher.denied { return "Lecture refusée par macOS" }
        if !Paster.allowed { return "Collage direct à autoriser" }
        let count = store?.clips.count ?? 0
        return count == 0 ? "Rien pour l'instant" : count == 1 ? "1 copie gardée" : "\(count) copies gardées"
    }

    // MARK: - Menu

    /// Le menu de l'app autonome : la fenêtre, l'interrupteur, puis les réglages.
    public func menuItems() -> [NSMenuItem] {
        let open = item("Ouvrir Palette", #selector(openClicked))
        open.subtitle = "⌘ Espace"
        let toggle = item("Garder l'historique du presse-papiers", #selector(toggleClicked))
        toggle.state = enabled ? .on : .off
        toggle.subtitle = subtitle
        return [open, toggle] + settingsItems()
    }

    /// La durée de l'historique, les apps exclues, et l'effacement.
    public func settingsItems() -> [NSMenuItem] {
        let settings = NSMenuItem(title: "Presse-papiers", action: nil, keyEquivalent: "")
        settings.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil)
        settings.submenu = historyMenu()
        return [settings, cleaningItem()] + accessItems()
    }

    /// La durée de garde, les apps exclues et l'effacement.
    public func historyMenu() -> NSMenu {
        let menu = NSMenu()

        menu.addItem(.sectionHeader(title: "Garder les copies"))
        for choice in Self.retentions {
            let entry = item(choice.title, #selector(retentionChosen(_:)))
            entry.tag = choice.days
            entry.state = choice.days == retention ? .on : .off
            menu.addItem(entry)
        }

        menu.addItem(.sectionHeader(title: "Ne rien garder de"))
        let excluded = exclusions
        for id in excluded {
            // Une app absente du Mac n'a rien à faire dans le menu, mais reste exclue.
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { continue }
            let entry = item(appTitle(url), #selector(exclusionToggled(_:)))
            entry.representedObject = id
            entry.state = .on
            menu.addItem(entry)
        }
        if let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier,
           id != Bundle.main.bundleIdentifier, !excluded.contains(id) {
            let entry = item("\(app.localizedName ?? id) (app au premier plan)", #selector(exclusionToggled(_:)))
            entry.representedObject = id
            menu.addItem(entry)
        }

        menu.addItem(.separator())
        let clear = item("Effacer l'historique…", #selector(clearClicked))
        clear.isEnabled = store?.clips.contains { !$0.pinned } ?? false
        menu.addItem(clear)
        menu.autoenablesItems = false
        return menu
    }

    public func cleaningItem() -> NSMenuItem {
        let cleaning = item("Proposer de nettoyer une app jetée", #selector(cleaningToggled))
        cleaning.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
        cleaning.state = cleansTrashed ? .on : .off
        return cleaning
    }

    /// Les autorisations de macOS qui manquent.
    public func accessItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        if PasteboardWatcher.denied {
            let access = item("Autoriser la lecture du presse-papiers…", #selector(accessClicked))
            access.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
            items.append(access)
        }
        if !Paster.allowed {
            let permission = item("Autoriser le collage direct…", #selector(permissionClicked))
            permission.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
            items.append(permission)
        }
        return items
    }

    private func appTitle(_ url: URL) -> String {
        Launcher.localizedName(url) ?? url.deletingPathExtension().lastPathComponent
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        return entry
    }

    @objc private func openClicked() { open() }

    @objc private func toggleClicked() { toggle() }

    @objc private func cleaningToggled() {
        cleansTrashed.toggle()
        cleansTrashed ? trash.start() : trash.stop()
        offers = []
    }

    @objc private func permissionClicked() {
        Paster.askPermission()
        openPrivacy("?Privacy_Accessibility")
    }

    private func openPrivacy(_ anchor: String = "") {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension" + anchor) {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func accessClicked() { openPrivacy() }

    @objc private func retentionChosen(_ sender: NSMenuItem) {
        retention = sender.tag
        purge()
    }

    @objc private func exclusionToggled(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        exclusions = sender.state == .on ? exclusions.filter { $0 != id } : exclusions + [id]
    }

    @objc private func clearClicked() {
        let alert = NSAlert()
        alert.messageText = "Effacer l'historique du presse-papiers ?"
        alert.informativeText = "Les favoris sont gardés. Le reste ne pourra pas être récupéré."
        alert.addButton(withTitle: "Effacer").hasDestructiveAction = true
        alert.addButton(withTitle: "Annuler")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do { try store?.clear() } catch { log.error("effacement : \(error.localizedDescription, privacy: .public)") }
        onChange?()
    }
}
