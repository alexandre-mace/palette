// Le sélecteur de couleur de macOS : la couleur cliquée va dans le presse-papiers, et donc dans l'historique.
import AppKit

enum ColorPicker {
    /// Gardé en vie pendant le choix.
    private static var sampler: NSColorSampler?

    static func pick() {
        guard sampler == nil else { return }
        let new = NSColorSampler()
        sampler = new
        new.show { color in
            sampler = nil
            // Échap ne rend aucune couleur.
            guard let color, let hex = hex(color) else { return }
            Paster.write(hex)
            Toast.show("\(hex) copié", color: color)
        }
    }

    /// En sRGB, l'espace des couleurs du Web : l'écran rend la sienne dans son propre espace.
    static func hex(_ color: NSColor) -> String? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        let parts = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", parts[0], parts[1], parts[2])
    }
}
