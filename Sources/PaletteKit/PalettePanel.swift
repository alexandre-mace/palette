// La fenêtre : elle prend le clavier sans activer l'app, pour que celle du dessous reste devant et
// reçoive ce qu'on colle.
import AppKit
import SwiftUI

final class PalettePanel: NSPanel, NSWindowDelegate {
    static let size = NSSize(width: 760, height: 560)
    static let radius: CGFloat = 22
    private let model: PaletteModel
    private var monitor: Any?

    init(model: PaletteModel) {
        self.model = model
        super.init(contentRect: NSRect(origin: .zero, size: Self.size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        title = "Palette"
        level = .modalPanel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        delegate = self

        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = Self.radius
        background.layer?.cornerCurve = .continuous
        background.layer?.masksToBounds = true
        let content = NSHostingView(rootView: PaletteView(model: model))
        content.frame = background.bounds
        content.autoresizingMask = [.width, .height]
        background.addSubview(content)
        contentView = background
    }

    override var canBecomeKey: Bool { true }

    func present() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            setFrame(NSRect(x: area.midX - Self.size.width / 2, y: area.maxY - area.height * 0.18 - Self.size.height,
                            width: Self.size.width, height: Self.size.height), display: false)
        }
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.window === self, let key = self.key(event) else { return event }
                // ⌘⌫ gardé enfoncé depuis le Finder ne doit pas valider une désinstallation.
                if case .delete = key, event.isARepeat, self.model.mode == .uninstall { return nil }
                return self.model.handle(key) ? nil : event
            }
        }
        makeKeyAndOrderFront(nil)
    }

    /// Une app sans menu Édition perd les raccourcis de texte : ils sont rendus au champ.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .option, .control]) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        let shift = event.modifierFlags.contains(.shift)
        let action: Selector? = switch event.charactersIgnoringModifiers?.lowercased() {
        case "a": #selector(NSText.selectAll(_:))
        case "c": #selector(NSText.copy(_:))
        case "v": #selector(NSText.paste(_:))
        case "x": #selector(NSText.cut(_:))
        case "z": shift ? Selector(("redo:")) : Selector(("undo:"))
        default: nil
        }
        if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: event)
    }

    /// Une fois le champ affiché.
    func selectQuery() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { (self.firstResponder as? NSTextView)?.selectAll(nil) }
    }

    func dismiss() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        orderOut(nil)
        model.closed()
    }

    func windowDidResignKey(_ notification: Notification) { dismiss() }

    private func key(_ event: NSEvent) -> PaletteModel.Key? {
        // Un accent en cours de frappe (^ puis e) garde ses touches.
        if let editor = firstResponder as? NSTextView, editor.hasMarkedText() { return nil }
        let command = event.modifierFlags.contains(.command), shift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 126: return .up
        case 125: return .down
        case 123 where !command && !shift: return .left
        case 124 where !command && !shift: return .right
        case 36, 76: return command ? .copy : shift ? .plainEnter : .enter
        case 53: return .escape
        case 48: return .filter(shift ? -1 : 1)
        case 51: return command ? .delete : .backspace
        default: return command && event.charactersIgnoringModifiers?.lowercased() == "p" ? .pin : nil
        }
    }
}
