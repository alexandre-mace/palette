// Ce qu'une app laisse sur le Mac : ses réglages, caches, données, agents de démarrage.
// On cherche par identifiant (« com.raycast.macos »), puis par nom exact ; un lien moins sûr est montré sans être coché.
import AppKit

struct AppIdentity {
    let url: URL
    let id: String
    let title: String
    /// Le nom du fichier et celui que l'app se donne, passés par `fold`.
    var names: Set<String> = []
    /// Les identifiants des extensions et des services rangés dans l'app.
    var nested: [String] = []
    /// Les dossiers partagés qu'elle déclare dans sa signature.
    var groups: Set<String> = []
    /// Où elle est dans la corbeille, quand l'utilisateur l'a jetée lui-même.
    var trashed: URL?

    /// « com.raycast » pour com.raycast.macos ; nil quand il ne désigne pas un seul éditeur.
    var vendor: String? {
        let parts = id.lowercased().split(separator: ".")
        guard parts.count >= 3 else { return nil }
        let vendor = parts.prefix(2).joined(separator: ".")
        return ["com.apple", "com.google", "com.microsoft", "com.adobe", "com.github", "io.github", "com.electron", "org.mozilla"]
            .contains(vendor) ? nil : vendor
    }
}

extension AppIdentity {
    /// L'identité sans ouvrir l'app : assez pour savoir si un fichier appartient à une autre app installée.
    init?(brief url: URL) {
        self.init(neighbour: url)
        guard id.contains(".") else { return nil }
    }

    /// Une autre app installée protège ses fichiers même sans identifiant lisible : il lui reste son nom.
    init(neighbour url: URL) {
        // Une app iPhone range la sienne un cran plus bas.
        let info = ["Contents/Info.plist", "WrappedBundle/Info.plist"].lazy
            .compactMap { NSDictionary(contentsOf: url.appendingPathComponent($0)) as? [String: Any] }.first ?? [:]
        let file = url.deletingPathExtension().lastPathComponent
        self.init(url: url, id: info["CFBundleIdentifier"] as? String ?? "", title: Launcher.localizedName(url) ?? file)
        names = Set([file, info["CFBundleName"] as? String, info["CFBundleDisplayName"] as? String]
            .compactMap { $0.map(Matcher.fold) }
            // Un nom laissé par l'outil qui a fabriqué l'app ne désigne pas celle-ci.
            .filter { $0.count >= 3 && !["electron", "app", "application", "launcher", "helper", "updater"].contains($0) })
    }

    init?(full url: URL) {
        self.init(brief: url)
        nested = Self.nestedIDs(url).filter { $0.lowercased() != id.lowercased() }
        groups = Self.groups(url)
    }

    /// Les morceaux de l'éditeur seulement : une app embarque aussi ceux d'autres, comme Sparkle.
    private static func nestedIDs(_ url: URL) -> [String] {
        guard let own = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))?["CFBundleIdentifier"] as? String
        else { return [] }
        // Chez Google ou Microsoft, un service embarqué (GoogleUpdater) sert aussi leurs autres apps.
        let prefix = (AppIdentity(url: url, id: own, title: "").vendor ?? own.lowercased()) + "."
        var found = Set<String>()
        let files = FileManager.default.enumerator(at: url.appendingPathComponent("Contents"), includingPropertiesForKeys: nil)
        while let file = files?.nextObject() as? URL {
            if files!.level > 7 { files!.skipDescendants() }
            guard file.lastPathComponent == "Info.plist",
                  let id = NSDictionary(contentsOf: file)?["CFBundleIdentifier"] as? String,
                  id.lowercased().hasPrefix(prefix) else { continue }
            found.insert(id)
        }
        return found.sorted()
    }

    private static func groups(_ url: URL) -> Set<String> {
        var code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let rights = (info as? [String: Any])?[kSecCodeInfoEntitlementsDict as String] as? [String: Any] else { return [] }
        return Set(rights["com.apple.security.application-groups"] as? [String] ?? [])
    }
}

struct Leftover: Identifiable, Equatable {
    let url: URL
    /// Où il se trouve, en clair : « Réglages », « Caches »…
    let place: String
    /// Vrai quand l'identifiant ou le nom exact le relie à l'app. Sinon il est montré, décoché.
    let sure: Bool
    var size: Int64?
    /// Les clés du trousseau, qui ne sont pas des fichiers : `url` désigne alors l'app.
    var keys: [KeychainKey] = []
    var id: String { keys.isEmpty ? url.path : "trousseau" }

    var detail: String {
        guard !keys.isEmpty else { return url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
        let names = Set(keys.map(\.service)).sorted().joined(separator: ", ")
        return keys.count == 1 ? "1 clé : \(names)" : "\(keys.count) clés : \(names)"
    }

    /// Dans /var/folders. macOS en garde certains pour lui, et les vide lui-même.
    static let temporary = "Temporaires"

    /// macOS ne laisse que l'utilisateur jeter ces dossiers, à la main, dans le Finder.
    static func isProtected(_ url: URL) -> Bool {
        ["Containers", "Group Containers"].contains(url.deletingLastPathComponent().lastPathComponent)
    }
}

struct Leftovers {
    private struct Place {
        let path: String
        let title: String
        /// Cherche aussi un cran plus bas : « Application Support/Google/Chrome ».
        var deep = false
        /// macOS demande un accord avant de lire dedans : on n'en mesure pas la taille.
        var sealed = false
    }

    private static let places: [Place] = [
        Place(path: "Application Support", title: "Données", deep: true),
        Place(path: "Containers", title: "Données", sealed: true),
        Place(path: "Group Containers", title: "Données partagées", sealed: true),
        Place(path: "Preferences", title: "Réglages"), Place(path: "Preferences/ByHost", title: "Réglages"),
        Place(path: "Caches", title: "Caches", deep: true), Place(path: "HTTPStorages", title: "Web"),
        Place(path: "WebKit", title: "Web"), Place(path: "Cookies", title: "Web"),
        Place(path: "Saved Application State", title: "Fenêtres"), Place(path: "Autosave Information", title: "Fenêtres"),
        Place(path: "Logs", title: "Journaux"), Place(path: "Logs/DiagnosticReports", title: "Journaux"),
        Place(path: "Application Scripts", title: "Scripts"),
        Place(path: "LaunchAgents", title: "Démarrage"), Place(path: "LaunchDaemons", title: "Démarrage"),
        Place(path: "PrivilegedHelperTools", title: "Service"), Place(path: "Extensions", title: "Extension"),
        Place(path: "Audio/Plug-Ins/HAL", title: "Pilote audio"), Place(path: "PreferencePanes", title: "Extension"),
        Place(path: "Internet Plug-Ins", title: "Extension"), Place(path: "QuickLook", title: "Extension"),
        Place(path: "Input Methods", title: "Extension"), Place(path: "Screen Savers", title: "Extension"),
        Place(path: "Services", title: "Extension"),
    ]
    /// Des dossiers de macOS, dont certains demandent un accord dès qu'on les ouvre.
    private static let system: Set<String> = [
        "AddressBook", "CallHistoryDB", "CallHistoryTransactions", "CloudDocs", "FaceTime", "FileProvider", "Knowledge",
        "MobileSync", "SyncServices", "iCloud", "Apple",
    ]

    let app: AppIdentity
    /// Les autres apps installées : ce qui leur revient n'est jamais proposé.
    let others: [AppIdentity]
    var home = FileManager.default.homeDirectoryForCurrentUser
    var root = URL(fileURLWithPath: "/")
    /// Les caches et fichiers temporaires que macOS range hors de Bibliothèque, dans /var/folders.
    var temporary = [_CS_DARWIN_USER_CACHE_DIR, _CS_DARWIN_USER_TEMP_DIR].compactMap(Self.systemFolder)

    func find() -> [Leftover] {
        var found: [Leftover] = []
        for library in [home.appendingPathComponent("Library"), root.appendingPathComponent("Library")] {
            for place in Self.places {
                let folder = library.appendingPathComponent(place.path)
                for url in contents(folder) {
                    if let sure = match(url, in: place.path) {
                        found.append(Leftover(url: url, place: place.title, sure: sure, size: place.sealed ? nil : Self.size(url)))
                    } else if place.deep, !Self.system.contains(url.lastPathComponent), !url.lastPathComponent.hasPrefix("com.apple.") {
                        found += inside(url).map { Leftover(url: $0, place: place.title, sure: $1, size: Self.size($0)) }
                    }
                }
            }
        }
        // Ces dossiers ont des centaines d'éléments : seuls ceux qui citent l'app sont comparés aux autres.
        let ids = ([app.id] + app.nested).filter { !$0.isEmpty }
        for url in temporary.flatMap(contents)
        where ids.contains(where: { url.lastPathComponent.localizedCaseInsensitiveContains($0) }) && match(url) == true {
            found.append(Leftover(url: url, place: Leftover.temporary, sure: true, size: Self.size(url)))
        }
        for name in app.names {
            for path in [".config/\(name)", ".\(name)"] {
                let url = home.appendingPathComponent(path)
                if FileManager.default.fileExists(atPath: url.path) {
                    found.append(Leftover(url: url, place: "Réglages", sure: false, size: Self.size(url)))
                }
            }
        }
        found += casks().map { Leftover(url: $0, place: "Homebrew", sure: true, size: Self.size($0)) }
        var seen = Set<String>()
        return found.filter { seen.insert($0.id).inserted }
            .sorted { $0.sure != $1.sure ? $0.sure : ($0.size ?? 0) > ($1.size ?? 0) }
    }

    // MARK: - Correspondance

    /// Vrai : à cette app. Faux : peut-être. Nil : rien à voir, ou à une autre app.
    func match(_ url: URL, in place: String = "") -> Bool? {
        if place.hasPrefix("Launch"), let job = NSDictionary(contentsOf: url) {
            // Un agent se reconnaît surtout au programme qu'il lance.
            let program = [job["Program"] as? String].compactMap { $0 } + (job["ProgramArguments"] as? [String] ?? [])
            if program.contains(where: { $0.hasPrefix(app.url.path + "/") }) { return true }
        }
        return match(name: url.lastPathComponent)
    }

    /// Le nom entier : celui d'une clé ou d'un programme de fond peut contenir des « / ».
    func match(name raw: String) -> Bool? {
        let name = Self.stem(raw)
        // Une autre app dont l'identifiant est aussi précis, ou une seconde copie de la même, garde ses fichiers.
        if others.contains(where: { owns($0, name) && !(owns(app, name) && $0.id.count < app.id.count) }) { return nil }
        if owns(app, name) { return Self.isOwnPart(name, of: app.id) || app.nested.contains { Self.belongs(name, to: $0) } }
        // Un service ou un dossier partagé peut servir à une autre app du même éditeur.
        let alone = app.vendor != nil && !others.contains { $0.vendor == app.vendor }
        if app.nested.contains(where: { Self.belongs(name, to: $0) }) { return alone }
        if app.groups.contains(raw) { return false }
        let folded = Matcher.fold(name)
        if app.names.contains(folded) {
            if others.contains(where: { $0.names.contains(folded) }) { return nil }
            // Le dossier d'un éditeur qui a d'autres apps, même si celle-ci porte son nom.
            return !others.contains { Self.maker($0.id) == folded }
        }
        // « Raycast Content Indexer » ou « Raycast_2026-12-02.ips ».
        if app.names.contains(where: { own in own.count >= 4 && [" ", "_", "-"].contains { folded.hasPrefix(own + $0) } }) {
            return others.contains { $0.names.contains { folded.hasPrefix($0) } } ? nil : false
        }
        if let vendor = app.vendor, Self.belongs(name, to: vendor), !others.contains(where: { $0.vendor == vendor }) { return false }
        return nil
    }

    private func owns(_ app: AppIdentity, _ name: String) -> Bool { Self.belongs(name, to: app.id) }

    private static func belongs(_ name: String, to id: String) -> Bool {
        let name = name.lowercased(), id = id.lowercased()
        guard !id.isEmpty else { return false }
        return name == id || name.hasPrefix(id + ".")
    }

    /// « com.google.Chrome.helper » est à Chrome ; « com.google.chrome.for.testing » est une autre app.
    private static func isOwnPart(_ name: String, of id: String) -> Bool {
        guard name.count > id.count else { return true }
        let part = name.dropFirst(id.count + 1).lowercased().split(separator: ".").first.map(String.init) ?? ""
        return parts.contains(part) || UUID(uuidString: part) != nil
    }

    private static let parts: Set<String> = [
        "helper", "shipit", "shared", "backups", "backup", "renderer", "agent", "daemon", "updater", "launcher",
        "loginitem", "cache", "caches", "group", "extension", "hotkey", "settings", "savedstate", "service", "xpc",
    ]

    private static func maker(_ id: String) -> String? {
        let parts = id.lowercased().split(separator: ".")
        return parts.count >= 3 ? String(parts[1]) : nil
    }

    /// « .com.raycast.macos.backups », « SY64MV22J9.com.raycast.macos.shared », « com.apple.WebKit.GPU+com.raycast.macos »…
    private static func stem(_ name: String) -> String {
        var name = name
        for ending in [".plist", ".savedState", ".binarycookies", ".log", ".kext", ".driver", ".prefPane", ".plugin"]
        where name.hasSuffix(ending) { name.removeLast(ending.count) }
        if name.hasPrefix(".") { name.removeFirst() }
        if name.hasPrefix("com.apple.WebKit."), let plus = name.firstIndex(of: "+") { name = String(name[name.index(after: plus)...]) }
        if let team = name.range(of: #"^[A-Z0-9]{10}\."#, options: .regularExpression) { name.removeSubrange(team) }
        if name.hasPrefix("group.") { name.removeFirst(6) }
        return name
    }

    /// Un cran plus bas : « Google/Chrome » est à Chrome, « SentryCrash/Raycast » l'est peut-être.
    private func inside(_ folder: URL) -> [(URL, Bool)] {
        let parts = app.id.lowercased().split(separator: ".").map(String.init)
        let ofVendor = parts.count >= 3 && Matcher.fold(folder.lastPathComponent) == parts[1]
        // Le dossier d'une autre app : ce qu'il contient est à elle, même sous un nom connu.
        if !ofVendor, others.contains(where: { $0.names.contains(Matcher.fold(folder.lastPathComponent)) || owns($0, Self.stem(folder.lastPathComponent)) }) {
            return []
        }
        return contents(folder).compactMap { url in
            let name = Self.stem(url.lastPathComponent), folded = Matcher.fold(name)
            // Une seconde copie, ou une autre app de l'éditeur qui porte ce nom, garde ce dossier.
            let claimed = others.contains { other in
                other.id.lowercased() == app.id.lowercased() || other.names.contains(folded)
                    || (Self.maker(other.id) == Self.maker(app.id) && other.id.lowercased().split(separator: ".").last.map(String.init) == folded)
            }
            guard !claimed else { return nil }
            if ofVendor, folded == parts.last || app.names.contains(folded) { return (url, true) }
            // « SentryCrash/Raycast Accessibility » : un morceau de l'app, sauf si une autre app porte ce début de nom.
            let part = !ofVendor && app.names.contains { $0.count >= 5 && folded.hasPrefix($0 + " ") }
                && !others.contains { $0.names.contains { folded.hasPrefix($0) } }
            let mine = name.lowercased() == app.id.lowercased() || (folded.count >= 5 && app.names.contains(folded)) || part
            return mine ? (url, false) : nil
        }
    }

    /// Homebrew garde un dossier par app : sans lui, il la croirait encore installée.
    private func casks() -> [URL] {
        contents(root.appendingPathComponent("opt/homebrew/Caskroom")).filter { cask in
            contents(cask).contains { version in
                // Un lien vers cette app précise : une copie ailleurs, du même nom, n'est pas celle de Homebrew.
                (try? FileManager.default.destinationOfSymbolicLink(
                    atPath: version.appendingPathComponent(app.url.lastPathComponent).path)) == app.url.path
            }
        }
    }

    // MARK: - Fichiers

    private static func systemFolder(_ name: Int32) -> URL? {
        var path = [CChar](repeating: 0, count: Int(PATH_MAX))
        return confstr(name, &path, path.count) > 0 ? URL(fileURLWithPath: String(cString: path)) : nil
    }

    private func contents(_ folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).map(folder.appendingPathComponent)
    }

    /// Nil quand macOS ne laisse pas lire le dossier.
    static func size(_ url: URL) -> Int64? {
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        if isFolder, (try? FileManager.default.contentsOfDirectory(atPath: url.path)) == nil { return nil }
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        func one(_ url: URL) -> Int64 {
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { return 0 }
            return Int64(values.totalFileAllocatedSize ?? 0)
        }
        var total = one(url)
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys))
        while let file = files?.nextObject() as? URL { total += one(file) }
        return total
    }
}
