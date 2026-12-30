// Ce qui sert le plus remonte : un compte qui perd la moitié de sa valeur en deux semaines.
import Foundation

final class Usage {
    private struct Entry: Codable {
        var weight: Double
        var last: Date
    }

    private static let halfLife: TimeInterval = 14 * 86_400
    private let file: URL
    private var entries: [String: Entry]

    init(file: URL) {
        self.file = file
        entries = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    func weight(_ key: String, now: Date = Date()) -> Double {
        guard let entry = entries[key] else { return 0 }
        return entry.weight * pow(0.5, max(0, now.timeIntervalSince(entry.last)) / Self.halfLife)
    }

    func record(_ key: String, now: Date = Date()) {
        entries[key] = Entry(weight: weight(key, now: now) + 1, last: now)
        try? JSONEncoder().encode(entries).write(to: file, options: .atomic)
    }

    /// Les clés qui commencent par `prefix`, de la plus utilisée à la moins utilisée.
    func top(_ prefix: String, limit: Int) -> [String] {
        let now = Date()
        return entries.keys.filter { $0.hasPrefix(prefix) }
            .sorted { weight($0, now: now) > weight($1, now: now) }
            .prefix(limit).map { String($0.dropFirst(prefix.count)) }
    }
}
