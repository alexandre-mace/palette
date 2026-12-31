// Ce que ⌘ Espace trouve tout de suite : nos commandes, les apps et les pages des Réglages Système.
import AppKit
import UniformTypeIdentifiers

enum Mode: String, CaseIterable {
    case root, clipboard, emoji, lucide, translate, speed, uninstall

    var title: String {
        switch self {
        case .root: ""
        case .clipboard: "Presse-papiers"
        case .emoji: "Emojis"
        case .lucide: "Icônes Lucide"
        case .translate: "Traduire"
        case .speed: "Tester la connexion"
        case .uninstall: "Désinstaller une app"
        }
    }

    var symbol: String {
        switch self {
        case .root: "magnifyingglass"
        case .clipboard: "doc.on.clipboard"
        case .emoji: "face.smiling"
        case .lucide: "square.on.circle"
        case .translate: "character.bubble"
        case .speed: "speedometer"
        case .uninstall: "trash"
        }
    }

    var placeholder: String {
        switch self {
        case .root: "Rechercher une app, un fichier ou une commande"
        case .clipboard: "Rechercher dans le presse-papiers"
        case .emoji: "Rechercher un emoji"
        case .lucide: "Rechercher une icône"
        case .translate: "Écrire ou coller un texte"
        case .speed: ""
        case .uninstall: "Choisir l'app à désinstaller"
        }
    }

    fileprivate var keywords: [String] {
        switch self {
        case .root: []
        case .clipboard: ["clipboard history", "historique", "copier coller"]
        case .emoji: ["smiley", "emoticone"]
        case .lucide: ["icons", "svg"]
        case .translate: ["translate", "traduction", "google translate", "anglais"]
        case .speed: ["speedtest", "speed test", "debit", "internet", "wifi"]
        case .uninstall: ["uninstall", "supprimer", "app cleaner"]
        }
    }
}

/// Une commande qui agit tout de suite, sans écran dans la fenêtre.
enum Tool: String {
    case color, keyboard

    var title: String {
        switch self {
        case .color: "Prendre une couleur"
        case .keyboard: "Nettoyer le clavier"
        }
    }

    var symbol: String {
        switch self {
        case .color: "eyedropper"
        case .keyboard: "keyboard"
        }
    }

    fileprivate var keywords: [String] {
        switch self {
        case .color: ["color picker", "pipette", "hex"]
        case .keyboard: ["clean keyboard", "bloquer", "verrouiller"]
        }
    }
}

struct RootItem {
    enum Target {
        case mode(Mode), tool(Tool), app(URL), setting(String), file(URL, UTType?)
        /// Le résultat d'un calcul, tel qu'il se colle.
        case result(String)
        /// La recherche complète du Finder.
        case finder(String)
    }

    let id: String
    let title: String
    let detail: String
    let target: Target
    let match: String
    let keywords: [String]
    /// Vrai pour une app que la désinstallation peut retirer.
    var removable = false

    /// Seuls les apps et les réglages s'épinglent : les commandes sont toujours là.
    var canPin: Bool {
        switch target {
        case .app, .setting: true
        default: false
        }
    }
}

enum Launcher {
    static let commands = [mode(.clipboard, "⌃⌥V"), mode(.emoji, "⌃⌥E"), mode(.lucide, "⌃⌥L"), mode(.translate, "⌃⌥T"),
                           tool(.color, "⌃⌥C"), tool(.keyboard), mode(.speed), mode(.uninstall)]

    private static func mode(_ mode: Mode, _ shortcut: String = "Commande") -> RootItem {
        RootItem(id: "mode:\(mode.rawValue)", title: mode.title, detail: shortcut, target: .mode(mode),
                 match: Matcher.fold(mode.title), keywords: mode.keywords.map(Matcher.fold))
    }

    private static func tool(_ tool: Tool, _ shortcut: String = "Commande") -> RootItem {
        RootItem(id: "tool:\(tool.rawValue)", title: tool.title, detail: shortcut, target: .tool(tool),
                 match: Matcher.fold(tool.title), keywords: tool.keywords.map(Matcher.fold))
    }

    /// Parcourt les dossiers d'apps et les Réglages, hors du fil principal.
    static func scan() -> [RootItem] { apps() + settings() }

    static func search(_ query: String, in items: [RootItem], usage: Usage) -> [RootItem] {
        let query = Matcher.fold(query).trimmingCharacters(in: .whitespaces)
        let now = Date()
        return items
            .compactMap { item -> (Double, RootItem)? in
                guard let score = Matcher.score(query, title: item.match, keywords: item.keywords) else { return nil }
                // L'habitude départage deux noms proches, sans passer devant un nom tapé en entier.
                return (score + min(usage.weight(item.id, now: now), 10) * 2, item)
            }
            .sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1.title.localizedStandardCompare($1.1.title) == .orderedAscending }
            .map(\.1)
    }

    // MARK: - Apps

    static func appURLs() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let folders = ["/Applications", "/System/Applications", "/System/Cryptexes/App/System/Applications"]
            .map { URL(fileURLWithPath: $0) } + [home.appendingPathComponent("Applications")]
        return folders.flatMap { bundles(in: $0, depth: 2) } + [URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")]
    }

    private static func apps() -> [RootItem] {
        var seen = Set<String>()
        let found = appURLs().compactMap { url -> (url: URL, title: String, file: String)? in
            // Par chemin : deux raccourcis d'app créés par Raccourcis partagent le même identifiant.
            guard seen.insert(url.path).inserted else { return nil }
            let file = url.deletingPathExtension().lastPathComponent
            return (url, localizedName(url) ?? file, file)
        }
        let titles = Dictionary(grouping: found, by: \.title)
        return found.map { app in
            // Deux apps du même nom (Numbers et Numbers Creator Studio) se distinguent par leur fichier.
            let title = titles[app.title]!.count > 1 ? app.file : app.title
            return RootItem(id: "app:\(app.url.path)", title: title, detail: "App", target: .app(app.url),
                            match: Matcher.fold(title), keywords: title == app.file ? [] : [Matcher.fold(app.file)],
                            removable: AppIdentity(brief: app.url).map { Uninstaller.canRemove(app.url, id: $0.id) } ?? false)
        }
    }

    static func bundles(in folder: URL, depth: Int) -> [URL] {
        guard depth > 0, let items = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles) else { return [] }
        return items.flatMap { url -> [URL] in
            if url.pathExtension == "app" { return [url] }
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            return isFolder && url.pathExtension.isEmpty ? bundles(in: url, depth: depth - 1) : []
        }
    }

    // MARK: - Réglages Système

    /// Des pages sans sens ouvertes seules, ou réservées à un matériel absent.
    private static let hiddenSettings: Set<String> = [
        "com.apple.CD-DVD-Settings.extension", "com.apple.ClassKit-Settings.extension",
        "com.apple.Classroom-Settings.extension", "com.apple.FollowUpSettings.FollowUpSettingsExtension",
        "com.apple.Coverage-Settings.extension", "com.apple.Touch-Settings.extension",
        "com.apple.HeadphoneSettings", "com.apple.SecurityImprovements-Settings.extension",
        "com.apple.Home.PrivacySettingsExtension", "com.apple.Profiles-Settings.extension",
    ]

    private static func settings() -> [RootItem] {
        let folder = URL(fileURLWithPath: "/System/Library/ExtensionKit/Extensions")
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return items.compactMap { url in
            guard url.pathExtension == "appex", let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                  let attributes = bundle.infoDictionary?["EXAppExtensionAttributes"] as? [String: Any],
                  attributes["EXExtensionPointIdentifier"] as? String == "com.apple.Settings.extension.ui",
                  !hiddenSettings.contains(id) else { return nil }
            // macOS ne traduit pas le nom de celle-ci dans ses fichiers.
            let title = id == "com.apple.Battery-Settings.extension" ? "Batterie"
                : localizedName(url) ?? url.deletingPathExtension().lastPathComponent
            return RootItem(id: "setting:\(id)", title: title, detail: "Réglage", target: .setting(id),
                            match: Matcher.fold(title), keywords: ["reglages"])
        }
    }

    // MARK: - Noms

    /// Le nom traduit dans la langue du Mac, nil s'il ne l'est pas : le nom du fichier est alors celui
    /// que montre le Finder. Les API de macOS suivent les langues déclarées par notre
    /// app, et rendent « Calculator » à qui ne déclare pas le français.
    static func localizedName(_ url: URL) -> String? {
        let resources = url.appendingPathComponent("Contents/Resources")
        let language = Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "en"
        var tables: [[String: Any]] = []
        if let data = try? Data(contentsOf: resources.appendingPathComponent("InfoPlist.loctable")),
           let table = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let names = table[language] as? [String: Any] {
            tables.append(names)
        }
        if let names = NSDictionary(contentsOf: resources.appendingPathComponent("\(language).lproj/InfoPlist.strings")) as? [String: Any] {
            tables.append(names)
        }
        for table in tables {
            for key in ["CFBundleDisplayName", "CFBundleName"] {
                // WhatsApp commence son nom par une marque de sens d'écriture, invisible.
                if let name = (table[key] as? String)?.filter({ $0.unicodeScalars.allSatisfy { $0.properties.generalCategory != .format } }),
                   !name.isEmpty { return name }
            }
        }
        return nil
    }
}
