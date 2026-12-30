// Le clavier bloqué le temps de le nettoyer. Le trackpad reste actif : c'est lui qui débloque.
import AppKit
import SwiftUI

final class KeyboardLock: ObservableObject {
    /// Le clavier revient tout seul : personne ne doit rester enfermé.
    static let duration = 120.0

    @Published private(set) var left = Int(KeyboardLock.duration)
    /// Une heure de fin, et non des secondes comptées : le minuteur s'arrête pendant la veille.
    private(set) var end = Date.distantPast
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var timer: Timer?
    private var windows: [NSWindow] = []

    var isOn: Bool { tap != nil }

    /// Faux quand macOS refuse : le clavier n'est pas bloqué, et rien ne s'affiche.
    func start() -> Bool {
        guard !isOn else { return true }
        // 14 : les touches de luminosité, de son et de lecture.
        let types = [CGEventType.keyDown.rawValue, CGEventType.keyUp.rawValue, CGEventType.flagsChanged.rawValue, 14]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1)) }
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, info in
                let lock = Unmanaged<KeyboardLock>.fromOpaque(info!).takeUnretainedValue()
                // macOS coupe un filtre jugé trop lent.
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap = lock.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                    return Unmanaged.passUnretained(event)
                }
                return nil
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        arm()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        cover()
        return true
    }

    /// Le clavier revient à l'heure dite, et dès que le Mac s'endort, se verrouille ou change d'écran.
    func arm(now: Date = Date()) {
        end = now.addingTimeInterval(Self.duration)
        tick(now: now)
        let workspace = NSWorkspace.shared.notificationCenter
        let events: [(NotificationCenter, NSNotification.Name)] = [
            (workspace, NSWorkspace.willSleepNotification), (workspace, NSWorkspace.screensDidSleepNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification),
            (.default, NSApplication.didChangeScreenParametersNotification),
            (DistributedNotificationCenter.default(), .init("com.apple.screenIsLocked")),
        ]
        observers = events.map { center, name in
            (center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.stop() })
        }
    }

    func tick(now: Date = Date()) {
        left = max(0, Int(end.timeIntervalSince(now).rounded(.up)))
        if left == 0 { stop() }
    }

    func stop() {
        end = .distantPast
        observers.forEach { $0.removeObserver($1) }
        observers = []
        timer?.invalidate()
        timer = nil
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        (tap, source) = (nil, nil)
        windows.forEach { $0.orderOut(nil) }
        windows = []
    }

    /// Un voile sur chaque écran : on voit que le clavier est bloqué, et un clic en nettoyant ne touche rien.
    private func cover() {
        windows = NSScreen.screens.map { screen in
            let window = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            window.isOpaque = false
            window.backgroundColor = .clear
            window.isReleasedWhenClosed = false
            window.hidesOnDeactivate = false
            window.contentView = NSHostingView(rootView: KeyboardLockView(lock: self))
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            return window
        }
    }
}

struct KeyboardLockView: View {
    @ObservedObject var lock: KeyboardLock

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "keyboard").font(.system(size: 56, weight: .light))
            Text("Clavier bloqué").font(.system(size: 30, weight: .semibold))
            Text("Tu peux le nettoyer. Il se débloque seul dans \(lock.left / 60):\(String(format: "%02d", lock.left % 60)).\nLe bouton Touch ID, lui, reste actif.")
                .font(.system(size: 15)).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.7)).monospacedDigit()
            Button(action: lock.stop) {
                Text("Débloquer").font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 26).padding(.vertical, 11).background(Capsule().fill(.white)).contentShape(Capsule())
            }
            .buttonStyle(.plain).padding(.top, 8)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.88))
        .ignoresSafeArea()
    }
}
