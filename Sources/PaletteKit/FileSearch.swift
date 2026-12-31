// Les fichiers et dossiers, cherchés par leur nom dans l'index de Spotlight : rien n'est parcouru ni gardé ici.
import AppKit
import CoreServices
import UniformTypeIdentifiers

enum FileSearch {
    /// À partir de deux lettres : une seule répond à tout le disque.
    static let minimum = 2
    private static let queue = DispatchQueue(label: "local.palette.files", qos: .userInitiated)

    /// Répond sur le fil principal. `wanted` dit si la réponse sert encore : la frappe a pu continuer.
    static func find(_ query: String, usage: @escaping (String) -> Double, wanted: @escaping () -> Bool, then: @escaping ([RootItem]) -> Void) {
        // Le temps de finir de taper.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            guard wanted() else { return }
            queue.async {
                let found = search(query)
                DispatchQueue.main.async { if wanted() { then(best(found, query: query, usage: usage)) } }
            }
        }
    }

    /// La première question d'une app que macOS ne connaît pas encore a pris de 4 à 8 s : elle est posée au lancement.
    static func warmUp() { queue.async { _ = search("palette") } }

    struct Found {
        let url: URL
        let type: UTType?
        /// La dernière ouverture ou modification.
        let date: Date
    }

    /// Chaque mot tapé commence un mot du nom : c'est ce que l'index sait faire vite (0,2 s, contre 2 pour « contient »).
    static func predicate(_ query: String) -> String? {
        let words = query.split(whereSeparator: \.isWhitespace).map {
            $0.replacingOccurrences(of: #"([\\"*?])"#, with: #"\\$1"#, options: .regularExpression)
        }
        guard !words.isEmpty else { return nil }
        // Le code source noierait le reste, et les apps sont déjà dans la liste.
        return (words.map { "kMDItemFSName == \"\($0)*\"cdw" }
            + ["kMDItemContentTypeTree != \"public.source-code\"", "kMDItemContentTypeTree != \"com.apple.application\""])
            .joined(separator: " && ")
    }

    static func search(_ query: String) -> [Found] {
        guard let text = predicate(query), let request = MDQueryCreate(nil, text as CFString, nil, nil) else { return [] }
        MDQuerySetSearchScope(request, folders() as CFArray, 0)
        MDQuerySetMaxCount(request, 3_000)
        guard MDQueryExecute(request, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        let items = (0 ..< MDQueryGetResultCount(request)).compactMap { index in
            MDQueryGetResultAtIndex(request, index).map { Unmanaged<MDItem>.fromOpaque($0).takeUnretainedValue() }
        }
        guard !items.isEmpty else { return [] }
        // En un seul lot : un par un, 2 000 fichiers prennent près de 4 s au lieu de 0,1.
        let names = [kMDItemPath, kMDItemContentType, kMDItemLastUsedDate, kMDItemContentModificationDate] as [CFString]
        let rows = MDItemsCopyAttributes(items as CFArray, names as CFArray) as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let path = (row[kMDItemPath as String] as? String).map(usual), isShown(path) else { return nil }
            let dates = [kMDItemLastUsedDate, kMDItemContentModificationDate].compactMap { row[$0! as String] as? Date }
            return Found(url: URL(fileURLWithPath: path), type: (row[kMDItemContentType as String] as? String).flatMap(UTType.init),
                         date: dates.max() ?? .distantPast)
        }
    }

    /// Le dossier personnel sans sa Bibliothèque, dont seul iCloud Drive intéresse.
    private static func folders() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let all = (try? FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return all.filter { $0.lastPathComponent != "Library" }.map(\.path) + [home.path + "/Library/Mobile Documents"]
    }

    /// L'index rend parfois le chemin du volume de données, le même fichier sous un nom que personne ne reconnaît.
    static func usual(_ path: String) -> String {
        path.hasPrefix("/System/Volumes/Data/") ? String(path.dropFirst("/System/Volumes/Data".count)) : path
    }

    static func isShown(_ path: String) -> Bool {
        !["/node_modules/", "/vendor/", "/."].contains(where: path.contains)
    }

    static func best(_ found: [Found], query: String, limit: Int = 8, now: Date = Date(), usage: (String) -> Double = { _ in 0 }) -> [RootItem] {
        let query = Matcher.fold(query).trimmingCharacters(in: .whitespaces)
        return found.map { file -> (Double, Found) in
            let name = file.url.lastPathComponent, bare = file.url.deletingPathExtension().lastPathComponent
            let score = max(Matcher.score(query, title: Matcher.fold(bare)) ?? 0, Matcher.score(query, title: Matcher.fold(name)) ?? 0)
            // Entre deux noms proches, le plus récent : son avance fond de moitié tous les trois mois.
            let fresh = 25 * pow(0.5, max(0, now.timeIntervalSince(file.date)) / (90 * 86_400))
            return (score + fresh + min(usage(id(file.url)), 10) * 2, file)
        }
        .sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1.url.path < $1.1.url.path }
        .prefix(limit).map { item($0.1) }
    }

    private static func id(_ url: URL) -> String { "file:" + url.path }

    static func item(_ file: Found) -> RootItem {
        let name = file.url.lastPathComponent
        return RootItem(id: id(file.url), title: name, detail: place(file.url.deletingLastPathComponent().path),
                        target: .file(file.url, file.type), match: Matcher.fold(name), keywords: [])
    }

    /// « Documents/Factures », « iCloud Drive/Photos ».
    static func place(_ folder: String, home: String = NSHomeDirectory()) -> String {
        for (start, name) in [("/Library/Mobile Documents/com~apple~CloudDocs", "iCloud Drive"), ("/Library/Mobile Documents", "iCloud")]
        where folder == home + start || folder.hasPrefix(home + start + "/") {
            return name + folder.dropFirst((home + start).count)
        }
        if folder == home { return "Dossier personnel" }
        return folder.hasPrefix(home + "/") ? String(folder.dropFirst(home.count + 1)) : folder
    }
}
