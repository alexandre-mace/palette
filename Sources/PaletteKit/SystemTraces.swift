// Ce qu'une app laisse dans macOS plutôt que dans un dossier : l'ouverture à la connexion, ses programmes
// de fond, ses autorisations et ses clés du trousseau.
import AppKit

struct KeychainKey: Equatable {
    let service: String
    let account: String
}

enum SystemTraces {
    // MARK: - Trousseau

    /// Les noms seulement : le contenu des clés n'est jamais lu, et macOS ne demande donc rien.
    static func allKeys() -> [KeychainKey] {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecMatchLimit: kSecMatchLimitAll, kSecReturnAttributes: true]
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess else { return [] }
        return (found as? [[CFString: Any]] ?? []).compactMap { item in
            guard let service = item[kSecAttrService] as? String, let account = item[kSecAttrAccount] as? String else { return nil }
            return KeychainKey(service: service, account: account)
        }
    }

    /// `SecItemDelete` est réservé à l'app qui a créé la clé ; l'outil de macOS ne l'est pas.
    static func delete(_ key: KeychainKey) -> Bool {
        run("/usr/bin/security", ["delete-generic-password", "-s", key.service, "-a", key.account])
    }

    // MARK: - Démarrage et autorisations

    /// À appeler tant que l'app est en place : son ouverture à la connexion s'y rattache encore. Renvoie ce qui reste à faire quand elle est partie.
    /// `kept` : les fichiers de démarrage que l'utilisateur a décochés, dont le programme continue.
    static func detach(_ app: AppIdentity, others: [AppIdentity], kept: [URL]) -> () -> Void {
        // Une seconde copie garde ses autorisations et ses programmes de fond.
        let alone = !others.contains { $0.id.lowercased() == app.id.lowercased() }
        // Sans monter un disque absent ni poser de question, pour les éléments des autres apps.
        let quiet = UInt32(kLSSharedFileListNoUserInteraction | kLSSharedFileListDoNotMountVolumes)
        let logins = loginItems().filter { item in
            let path = (LSSharedFileListItemCopyResolvedURL(item, quiet, nil)?.takeRetainedValue() as URL?)?.path
            // Une app déjà jetée ne laisse que son nom.
            guard let path else { return app.trashed != nil && isNamed(item, after: app) }
            return path == app.url.path || path == app.trashed?.path || path.hasPrefix(app.url.path + "/")
        }
        let jobs = alone ? Leftovers(app: app, others: others).jobs(among: labels(), kept: kept) : []
        return {
            if let list = loginList() { logins.forEach { LSSharedFileListItemRemove(list, $0) } }
            jobs.forEach { run("/bin/launchctl", ["bootout", "gui/\(getuid())/\($0)"]) }
            if alone { resetPermissions(app.id) }
            log.notice("démarrage : \(logins.count) ouverture à la connexion et \(jobs.count) programmes de fond retirés")
        }
    }

    private static func isNamed(_ item: LSSharedFileListItem, after app: AppIdentity) -> Bool {
        let name = LSSharedFileListItemCopyDisplayName(item).takeRetainedValue() as String
        return name == app.url.deletingPathExtension().lastPathComponent
    }

    /// `tccutil` ne connaît que les apps présentes : une app vide, du même identifiant, prend sa place un instant.
    static func resetPermissions(_ id: String) {
        let files = FileManager.default
        // macOS n'enregistre pas une app rangée dans un dossier temporaire.
        let double = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("local.palette/\(UUID().uuidString).app")
        defer { try? files.removeItem(at: double) }
        do {
            let contents = double.appendingPathComponent("Contents")
            try files.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
            try files.copyItem(atPath: "/usr/bin/true", toPath: contents.path + "/MacOS/vide")
            let info = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL", "CFBundleName": "vide", "CFBundleExecutable": "vide"]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
        } catch { return log.error("autorisations : \(error.localizedDescription, privacy: .public)") }
        LSRegisterURL(double as CFURL, true)
        run("/usr/bin/tccutil", ["reset", "All", id])
    }

    // L'API est ancienne, mais la nouvelle ne laisse une app gérer que ses propres éléments,
    // et passer par System Events demanderait une autorisation de plus.
    private static func loginList() -> LSSharedFileList? {
        LSSharedFileListCreate(nil, kLSSharedFileListSessionLoginItems.takeUnretainedValue(), nil)?.takeRetainedValue()
    }

    private static func loginItems() -> [LSSharedFileListItem] {
        loginList().flatMap { LSSharedFileListCopySnapshot($0, nil)?.takeRetainedValue() as? [LSSharedFileListItem] } ?? []
    }

    private static func labels() -> [String] {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["list"]
        process.standardOutput = output
        guard (try? process.run()) != nil else { return [] }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return text.split(separator: "\n").dropFirst().compactMap { $0.split(separator: "\t").last.map(String.init) }
    }

    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch {
            log.error("\(tool, privacy: .public) : \(error.localizedDescription, privacy: .public)")
            return false
        }
        process.waitUntilExit()
        if process.terminationStatus != 0 { log.error("\(tool, privacy: .public) a échoué : \(process.terminationStatus)") }
        return process.terminationStatus == 0
    }
}

extension Leftovers {
    /// Par identifiant seulement : un programme nommé « slack » tout court peut être à n'importe qui.
    func jobs(among labels: [String], kept: [URL] = []) -> [String] {
        let ids = ([app.id] + app.nested).map { $0.lowercased() }.filter { !$0.isEmpty }
        let keptLabels = kept.compactMap { NSDictionary(contentsOf: $0)?["Label"] as? String }
        return labels.filter { label in
            ids.contains { label.lowercased().contains($0) } && !keptLabels.contains(label) && match(name: label) == true
        }
    }

    /// « com.raycast.macos », « Raycast » ou « Slack Safe Storage ». Une clé d'une autre app n'est jamais proposée.
    func keys(among all: [KeychainKey] = SystemTraces.allKeys()) -> [KeychainKey] {
        all.filter { key in
            if match(name: key.service) == true { return true }
            let folded = Matcher.fold(key.service)
            guard folded.hasSuffix(" safe storage") else { return false }
            let name = String(folded.dropLast(" safe storage".count))
            return app.names.contains(name) && !others.contains { $0.names.contains(name) }
        }
    }

    /// Une seule ligne pour toutes les clés : c'est la seule chose effacée pour de bon.
    static func row(for keys: [KeychainKey], of app: AppIdentity) -> Leftover? {
        keys.isEmpty ? nil : Leftover(url: app.url, place: "Trousseau", sure: false, keys: keys)
    }
}
