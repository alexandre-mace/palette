// Une entrée du presse-papiers, et la façon de reconnaître ce qu'elle contient.
import AppKit

enum ClipKind: String, CaseIterable {
    case text, link, email, color, image, file

    /// Le nom du filtre.
    var title: String {
        switch self {
        case .text: "Texte"
        case .link: "Liens"
        case .email: "E-mails"
        case .color: "Couleurs"
        case .image: "Images"
        case .file: "Fichiers"
        }
    }

    var symbol: String {
        switch self {
        case .text: "text.alignleft"
        case .link: "link"
        case .email: "envelope"
        case .color: "paintpalette"
        case .image: "photo"
        case .file: "doc"
        }
    }

    static func of(_ text: String) -> ClipKind {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count < 2_000, !trimmed.contains(where: \.isWhitespace) || trimmed.contains("(") else { return .text }
        if ClipColor.parse(trimmed) != nil { return .color }
        guard !trimmed.contains(where: \.isWhitespace) else { return .text }
        if trimmed.range(of: #"^https?://[^\s]+$"#, options: [.regularExpression, .caseInsensitive]) != nil { return .link }
        if trimmed.range(of: #"^(mailto:)?[^\s@/:]+@[^\s@/:]+\.[a-z]{2,}$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return .email
        }
        return .text
    }
}

enum ClipColor {
    /// #rgb, #rrggbb, #rrggbbaa, rgb() et rgba().
    static func parse(_ text: String) -> NSColor? {
        if text.hasPrefix("#") {
            var hex = String(text.dropFirst())
            guard [3, 6, 8].contains(hex.count), let value = { UInt64(hex, radix: 16) }() else { return nil }
            if hex.count == 3 {
                // « #123 » est plus souvent un ticket qu'une couleur ; « #333 » et « #1a2 » en sont.
                guard hex.contains(where: \.isLetter) || Set(hex).count == 1 else { return nil }
                hex = hex.map { "\($0)\($0)" }.joined()
                return parse("#" + hex)
            }
            let rgba = hex.count == 8 ? value : value << 8 | 0xff
            let part = { (shift: UInt64) in CGFloat(rgba >> shift & 0xff) / 255 }
            return NSColor(srgbRed: part(24), green: part(16), blue: part(8), alpha: part(0))
        }
        guard text.range(of: #"^rgba?\([\d\s.,/%]+\)$"#, options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        let parts = text.dropLast().split { "(, /".contains($0) }.dropFirst()
        let numbers = parts.enumerated().compactMap { index, part in
            part.hasSuffix("%") ? Double(part.dropLast()).map { $0 / 100 * (index < 3 ? 255 : 1) } : Double(part)
        }
        guard numbers.count >= 3, numbers[0 ... 2].allSatisfy({ $0 <= 255 }) else { return nil }
        let alpha = numbers.count > 3 ? min(numbers[3], 1) : 1
        return NSColor(srgbRed: numbers[0] / 255, green: numbers[1] / 255, blue: numbers[2] / 255, alpha: alpha)
    }
}

struct Clip: Identifiable, Equatable {
    let id: Int64
    let kind: ClipKind
    /// Le texte entier, les chemins des fichiers (un par ligne), ou vide pour une image.
    let text: String
    /// Le texte lu dans l'image.
    var ocr: String
    /// Le nom du PNG dans le dossier des images.
    let image: String?
    let pixelSize: CGSize?
    let bytes: Int
    /// L'identifiant de l'app d'où vient la copie.
    var app: String?
    var used: Date
    var pinned: Bool
    /// Ce que la recherche parcourt, déjà sans casse ni accents.
    var searchable: String

    var files: [URL] { kind == .file ? text.split(separator: "\n").map { URL(fileURLWithPath: String($0)) } : [] }

    /// La ligne de la liste.
    var title: String {
        switch kind {
        case .image:
            return "Image" + (pixelSize.map { " \(Int($0.width)) × \(Int($0.height))" } ?? "")
        case .file:
            let names = files.map(\.lastPathComponent)
            return names.count > 1 ? "\(names[0]) et \(names.count - 1) de plus" : names.first ?? "Fichier"
        default:
            return String(text.prefix(300)).split(whereSeparator: \.isNewline)
                .lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? "Espaces"
        }
    }
}
