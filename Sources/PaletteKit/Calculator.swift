// Le calcul tapé dans la recherche. Pas de NSExpression : une saisie incomplète y lève une exception qui ferme l'app.
import Foundation

struct Calculator {
    /// Le résultat, nil quand le texte n'est pas un calcul complet. Un nombre seul n'en est pas un.
    static func evaluate(_ text: String) -> Double? {
        var text = Matcher.fold(text)
        if text.trimmingCharacters(in: .whitespaces).hasSuffix("=") { text = String(text[..<text.lastIndex(of: "=")!]) }
        guard let tokens = tokens(text), tokens.contains(where: { if case .sign = $0 { true } else { false } }) else { return nil }
        var parser = Calculator(tokens: tokens)
        guard let value = parser.sum(), parser.index == tokens.count, parser.operations > 0, value.isFinite else { return nil }
        return value
    }

    /// `grouped` met des espaces entre les milliers : à lire, pas à coller dans un tableur.
    static func format(_ value: Double, grouped: Bool) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.numberStyle = abs(value) >= 1e15 ? .scientific : .decimal
        formatter.usesGroupingSeparator = grouped
        // Quinze chiffres : ce qu'un Double garde juste, et 0,1 + 0,2 donne 0,3.
        formatter.usesSignificantDigits = true
        formatter.maximumSignificantDigits = 15
        return formatter.string(from: NSNumber(value: value == 0 ? 0 : value)) ?? ""
    }

    private enum Token: Equatable { case number(Double), sign(Character) }

    private static func tokens(_ text: String) -> [Token]? {
        // « 20 % de 150 » ; les espaces de milliers, insécables compris, collent au nombre.
        let clean = text.replacingOccurrences(of: #"%\s*de\s"#, with: "% * ", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=\d)[\s\u00A0\u202F](?=\d{3}(?!\d))"#, with: "", options: .regularExpression)
        let signs: [Character: Character] = ["+": "+", "-": "-", "−": "-", "*": "*", "×": "*", "x": "*", "/": "/", "÷": "/", ":": "/",
                                             "^": "^", "(": "(", ")": ")", "%": "%"]
        var found: [Token] = [], rest = Substring(clean)
        while let first = rest.first {
            if first.isWhitespace {
                rest.removeFirst()
            } else if let sign = signs[first] {
                found.append(.sign(sign))
                rest.removeFirst()
            } else {
                let digits = rest.prefix { $0.isASCII && $0.isNumber || $0 == "," || $0 == "." }
                guard !digits.isEmpty, let number = Double(digits.replacingOccurrences(of: ",", with: ".")) else { return nil }
                found.append(.number(number))
                rest = rest.dropFirst(digits.count)
            }
        }
        return found
    }

    private let tokens: [Token]
    private var index = 0, operations = 0, depth = 0

    private init(tokens: [Token]) { self.tokens = tokens }

    private mutating func take(_ signs: Character...) -> Character? {
        guard index < tokens.count, case .sign(let sign) = tokens[index], signs.contains(sign) else { return nil }
        index += 1
        return sign
    }

    private mutating func sum() -> Double? {
        guard var total = product() else { return nil }
        while let sign = take("+", "-") {
            let start = index
            guard var next = product() else { return nil }
            // « 150 + 20 % » ajoute 20 % de 150, comme une calculatrice de poche.
            if index == start + 2, tokens[index - 1] == .sign("%") { next *= total }
            total += sign == "+" ? next : -next
            operations += 1
        }
        return total
    }

    private mutating func product() -> Double? {
        guard var total = negated() else { return nil }
        while let sign = take("*", "/") {
            guard let next = negated() else { return nil }
            total = sign == "*" ? total * next : total / next
            operations += 1
        }
        return total
    }

    private mutating func negated() -> Double? {
        // Une pile bornée : mille parenthèses collées ne doivent pas fermer l'app.
        depth += 1
        defer { depth -= 1 }
        guard depth < 100 else { return nil }
        if take("-") != nil { return negated().map { -$0 } }
        return power()
    }

    private mutating func power() -> Double? {
        guard var base = value() else { return nil }
        if take("%") != nil { base /= 100 }
        guard take("^") != nil else { return base }
        operations += 1
        return negated().map { pow(base, $0) }
    }

    private mutating func value() -> Double? {
        if take("(") != nil {
            guard let inside = sum(), take(")") != nil else { return nil }
            return inside
        }
        guard index < tokens.count, case .number(let number) = tokens[index] else { return nil }
        index += 1
        return number
    }
}
