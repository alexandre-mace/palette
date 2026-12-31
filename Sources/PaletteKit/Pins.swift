// Les apps et réglages épinglés en haut de l'accueil, dans l'ordre où ils l'ont été.
import Foundation

final class Pins {
    private let file: URL
    private(set) var ids: [String]

    init(file: URL) {
        self.file = file
        ids = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
    }

    func toggle(_ id: String) {
        if let index = ids.firstIndex(of: id) { ids.remove(at: index) } else { ids.append(id) }
        do { try JSONEncoder().encode(ids).write(to: file, options: .atomic) } catch {
            log.error("favoris : \(error.localizedDescription, privacy: .public)")
        }
    }
}
