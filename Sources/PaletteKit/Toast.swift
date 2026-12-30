// Un mot bref en bas de l'écran, quand la fenêtre est déjà fermée.
import AppKit
import SwiftUI

enum Toast {
    private static var panel: NSPanel?

    static func show(_ text: String, color: NSColor? = nil) {
        panel?.orderOut(nil)
        let view = NSHostingView(rootView: ToastView(text: text, color: color))
        view.frame.size = view.fittingSize
        let new = NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        new.level = .statusBar
        new.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        new.isOpaque = false
        new.backgroundColor = .clear
        new.ignoresMouseEvents = true
        new.isReleasedWhenClosed = false
        new.contentView = view
        let mouse = NSEvent.mouseLocation
        if let area = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame {
            new.setFrameOrigin(NSPoint(x: area.midX - view.frame.width / 2, y: area.minY + 60))
        }
        new.orderFrontRegardless()
        panel = new
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            new.orderOut(nil)
            if panel === new { panel = nil }
        }
    }
}

struct ToastView: View {
    let text: String
    let color: NSColor?

    var body: some View {
        HStack(spacing: 10) {
            if let color {
                Circle().fill(Color(nsColor: color)).overlay(Circle().strokeBorder(.primary.opacity(0.2))).frame(width: 18, height: 18)
            }
            Text(text).font(.system(size: 14, weight: .medium))
        }
        .padding(.horizontal, 18).padding(.vertical, 11)
        .background(Capsule().fill(.regularMaterial))
        .fixedSize()
    }
}
