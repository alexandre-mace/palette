// Les emojis et les icônes Lucide, lus une fois dans les données livrées avec l'app (`Tools/build-data.py`).
import AppKit

struct Emoji {
    let emoji: String
    let label: String
    let group: Int
    let title: String
    let aliases: [String]
    let keywords: [String]

    static let groups = [0: "Visages", 1: "Personnes", 3: "Animaux et nature", 4: "Nourriture", 5: "Voyages et lieux",
                         6: "Activités", 7: "Objets", 8: "Symboles", 9: "Drapeaux"]
}

struct LucideIcon {
    let name: String
    let title: String
    let aliases: [String]
    let keywords: [String]
    private let markup: String

    init(name: String, aliases: [String], tags: [String], markup: String) {
        self.name = name
        self.markup = markup
        title = Self.words(name)
        self.aliases = aliases.map(Self.words)
        keywords = tags.map(Matcher.fold)
    }

    private static func words(_ name: String) -> String { Matcher.fold(name.replacingOccurrences(of: "-", with: " ")) }

    /// Le SVG tel que lucide.dev le donne à copier.
    var svg: String {
        """
        <svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" \
        stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">\(markup)</svg>
        """
    }

    var jsx: String { "<\(Self.component(name)) />" }

    /// Le nom du composant dans lucide-react.
    static func component(_ name: String) -> String {
        name.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }

    /// Une image modèle, que SwiftUI teinte selon le thème.
    var image: NSImage {
        if let cached = Self.cache.object(forKey: name as NSString) { return cached }
        let image = NSImage(data: Data(svg.replacingOccurrences(of: "currentColor", with: "black").utf8)) ?? NSImage()
        image.isTemplate = true
        Self.cache.setObject(image, forKey: name as NSString)
        return image
    }

    private static let cache = NSCache<NSString, NSImage>()
}

enum Catalog {
    static let emojis: [Emoji] = {
        struct Row: Decodable { let e: String, l: String, a: [String], g: Int, t: [String] }
        return load("emoji.json", [Row].self).filter { isDrawable($0.e) }.map {
            Emoji(emoji: $0.e, label: $0.l, group: $0.g, title: Matcher.fold($0.l),
                  aliases: $0.a.map(Matcher.fold), keywords: $0.t.map(Matcher.fold))
        }
    }()

    /// Les données vont plus vite que macOS : un emoji que la police ne connaît pas s'affiche « ? », ou en
    /// plusieurs morceaux quand il en combine d'autres.
    private static func isDrawable(_ emoji: String) -> Bool {
        let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 16, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: emoji, attributes: [.font: font]))
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        guard runs.count == 1, CTLineGetTypographicBounds(line, nil, nil, nil) < 30 else { return false }
        let used = (CTRunGetAttributes(runs[0]) as NSDictionary)[kCTFontAttributeName]
        return used.map { CTFontCopyPostScriptName($0 as! CTFont) as String == "AppleColorEmoji" } ?? false
    }

    static let lucide: [LucideIcon] = {
        struct Row: Decodable { let n: String, a: [String], t: [String], s: String }
        return load("lucide.json", [Row].self).map { LucideIcon(name: $0.n, aliases: $0.a, tags: $0.t, markup: $0.s) }
    }()

    static func searchEmojis(_ query: String) -> [Emoji] {
        search(query, emojis, title: \.title, aliases: \.aliases, keywords: \.keywords)
    }

    static func searchLucide(_ query: String) -> [LucideIcon] {
        search(query.replacingOccurrences(of: "-", with: " "), lucide, title: \.title, aliases: \.aliases, keywords: \.keywords)
    }

    private static func search<T>(_ query: String, _ all: [T], title: (T) -> String, aliases: (T) -> [String],
                                  keywords: (T) -> [String]) -> [T] {
        let query = Matcher.fold(query).trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return all }
        return all.enumerated()
            .compactMap { item in
                Matcher.score(query, title: title(item.element), aliases: aliases(item.element), keywords: keywords(item.element))
                    .map { ($0, item) }
            }
            .sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1.offset < $1.1.offset }
            .map(\.1.element)
    }

    private static func load<T: Decodable>(_ name: String, _ type: [T].Type) -> [T] {
        guard let data = try? Data(contentsOf: resources.appendingPathComponent(name)) else {
            log.error("données absentes : \(name, privacy: .public)")
            return []
        }
        return (try? JSONDecoder().decode(type, from: data)) ?? []
    }

    /// Dans une app, les données sont dans Contents/Resources, où la signature les accepte ;
    /// `Bundle.module` ne regarde qu'à la racine de l'app et arrête le programme s'il ne trouve rien.
    private static let resources: URL = {
        let packed = Bundle.main.resourceURL?.appendingPathComponent("palette_PaletteKit.bundle")
        let bundle = packed.flatMap(Bundle.init(url:)) ?? .module
        return (bundle.resourceURL ?? bundle.bundleURL).appendingPathComponent("Resources")
    }()
}

/// Le déplacement au clavier dans une grille coupée en sections.
enum Grid {
    /// Les lignes, en indices : chaque section commence une nouvelle ligne.
    static func rows(_ sections: [Int], columns: Int) -> [Range<Int>] {
        var rows: [Range<Int>] = [], start = 0
        for count in sections {
            let end = start + count
            while start < end {
                rows.append(start ..< min(start + columns, end))
                start = rows.last!.upperBound
            }
        }
        return rows
    }

    static func move(_ index: Int, rows: [Range<Int>], by delta: Int) -> Int {
        guard let row = rows.firstIndex(where: { $0.contains(index) }) else { return 0 }
        let target = row + delta
        guard rows.indices.contains(target) else { return index }
        return min(rows[target].lowerBound + index - rows[row].lowerBound, rows[target].upperBound - 1)
    }
}
