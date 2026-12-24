#if DEBUG
import AppKit

/// Scripted runs stay out of the way: no Dock icon, no focus taken, and every window fully clear.
/// The script draws its pictures from the views themselves, so nothing needs to be on screen.
/// Add `-seen YES` to watch one.
@MainActor enum Quiet {
    static var on: Bool { let a = ProcessInfo.processInfo.arguments; return a.contains("-do") && !a.contains("-seen") }
    static func start() {
        guard on else { return }
        NSApp.setActivationPolicy(.accessory)
        func swap(_ a: Selector, _ b: Selector) {
            if let x = class_getInstanceMethod(NSWindow.self, a), let y = class_getInstanceMethod(NSWindow.self, b) { method_exchangeImplementations(x, y) }
        }
        swap(#selector(setter: NSWindow.alphaValue), #selector(NSWindow.quietAlpha(_:)))
        swap(#selector(NSWindow.makeKeyAndOrderFront(_:)), #selector(NSWindow.quietKey(_:)))
        swap(#selector(NSWindow.orderFront(_:)), #selector(NSWindow.quietFront(_:)))
        swap(#selector(NSWindow.orderFrontRegardless), #selector(NSWindow.quietRegardless))
        swap(#selector(NSWindow.order(_:relativeTo:)), #selector(NSWindow.quietOrder(_:relativeTo:)))
        // Pictures come out sharp whatever screen this Mac has.
        if ProcessInfo.processInfo.environment["EASEL_SHARP"] != nil { swap(#selector(getter: NSWindow.backingScaleFactor), #selector(getter: NSWindow.quietScale)) }
        NSApp.windows.forEach { $0.alphaValue = 1 }
        NotificationCenter.default.addObserver(forName: NSApplication.didUpdateNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { for w in NSApp.windows where w.alphaValue != 0 { w.alphaValue = 0 } } }
    }
}

extension NSWindow {
    // Each calls the original, which the exchange has moved to this name.
    @objc fileprivate var quietScale: CGFloat { 2 }
    @objc fileprivate func quietAlpha(_ value: CGFloat) { quietAlpha(0) }
    @objc fileprivate func quietKey(_ sender: Any?) { alphaValue = 0; ignoresMouseEvents = true; quietKey(sender) }
    @objc fileprivate func quietFront(_ sender: Any?) { alphaValue = 0; ignoresMouseEvents = true; quietFront(sender) }
    @objc fileprivate func quietRegardless() { alphaValue = 0; ignoresMouseEvents = true; quietRegardless() }
    @objc fileprivate func quietOrder(_ place: NSWindow.OrderingMode, relativeTo other: Int) { alphaValue = 0; ignoresMouseEvents = true; quietOrder(place, relativeTo: other) }
}
#endif
