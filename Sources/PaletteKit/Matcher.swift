// La recherche, la même partout : sans casse ni accents, chaque mot tapé doit être trouvé.
import Foundation

enum Matcher {
    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "œ", with: "oe")
    }

    /// Le score d'un élément, nil s'il ne répond pas. `title`, `aliases` (ses autres
    /// noms, comme l'anglais) et `keywords` sont déjà passés par `fold`.
    /// Un mot-clé vaut moins que le titre : « cœur » doit donner le cœur avant ce qui y fait penser.
    static func score(_ query: String, title: String, aliases: [String] = [], keywords: [String] = []) -> Double? {
        guard !query.isEmpty else { return 0 }
        if title == query { return 100 }
        if aliases.contains(query) { return 99 }
        let words = query.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return 0 }
        var total = 0.0
        for word in words {
            let best = max(wordScore(word, in: title) ?? 0,
                           (aliases.compactMap { wordScore(word, in: $0) }.max() ?? 0) * 0.9,
                           (keywords.compactMap { wordScore(word, in: $0) }.max() ?? 0) * 0.6)
            guard best > 0 else { return ([title] + keywords).contains { hasInitials(query, $0) } ? 50 : nil }
            total += best
        }
        // Un mot-clé tapé en entier (« fire » pour 🔥) passe devant ceux qui le contiennent.
        // À égalité, le titre le plus court est le plus proche de ce qui est tapé.
        let named = aliases.contains { (wordScore(query, in: $0) ?? 0) >= 70 }
        return max(total / Double(words.count), keywords.contains(query) ? (named ? 97 : 94) : 0)
            - min(Double(title.count), 40) / 20
    }

    private static func wordScore(_ word: String, in text: String) -> Double? {
        var best: Double?, start = text.startIndex
        while let range = text.range(of: word, range: start ..< text.endIndex) {
            best = max(best ?? 0, placeScore(range, in: text))
            start = range.upperBound
        }
        return best
    }

    private static func placeScore(_ range: Range<String.Index>, in text: String) -> Double {
        let startsWord = range.lowerBound == text.startIndex || !text[text.index(before: range.lowerBound)].isLetter
        let endsWord = range.upperBound == text.endIndex || !text[range.upperBound].isLetter
        if range.lowerBound == text.startIndex { return endsWord ? 98 : 80 }
        if startsWord { return endsWord ? 70 : 60 }
        return 30
    }

    /// « vsc » trouve Visual Studio Code.
    private static func hasInitials(_ query: String, _ text: String) -> Bool {
        guard query.count >= 2 else { return false }
        let letters = text.split { !$0.isLetter && !$0.isNumber }.compactMap(\.first)
        return String(letters).hasPrefix(query)
    }
}
