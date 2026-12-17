import SwiftUI

@main
struct FanBarApp {
    @MainActor static func main() {
        signal(SIGPIPE, SIG_IGN)   // 守护进程重启时连接会断开，不能因此崩溃
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class FanPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let store = Store()
    private var status: NSStatusItem!
    private(set) var panel: FanPanel!
    private var monitors: [Any] = []
    private var hiddenAt: TimeInterval = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let b = status.button {
            b.image = NSImage(systemSymbolName: "fan", accessibilityDescription: "FanBar")
            b.imagePosition = .imageLeading
            b.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            b.target = self
            b.action = #selector(clicked)
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        panel = FanPanel(contentRect: CGRect(x: 0, y: 0, width: Shell.width, height: 400),
                         styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.delegate = self

        store.onUpdate = { [weak self] in self?.updateTitle() }
        updateTitle()
        NotificationCenter.default.addObserver(self, selector: #selector(updateTitle), name: UserDefaults.didChangeNotification, object: nil)
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in self?.hide() }) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in self?.handle(e) == true ? nil : e }) {
            monitors.append(m)
        }
        #if PREVIEW
        preview()
        #endif
    }

    @objc private func updateTitle() {
        let t = store.menuTitle
        let title = t.isEmpty ? "" : " " + t
        if status.button?.title != title { status.button?.title = title }
    }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            for (title, action) in [("设置…", #selector(openSettings)), ("退出 FanBar", #selector(quit))] {
                menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
            }
            status.menu = menu
            status.button?.performClick(nil)
            status.menu = nil
        } else if panel.isVisible {
            hide()
        } else if ProcessInfo.processInfo.systemUptime - hiddenAt > 0.4 {   // 按下图标时面板刚被收起，松开不再弹出
            show(.main)
        }
    }

    @objc private func openSettings() { show(.settings) }
    @objc private func quit() { NSApp.terminate(nil) }

    func show(_ page: Page) {
        store.page = page
        store.panelVisible = true
        let button = status.button?.window
        let bounds = (button?.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let host = NSHostingView(rootView: Shell(maxHeight: bounds.height - 16) { [weak self] h in
            DispatchQueue.main.async { self?.resize(h) }
        }.environmentObject(store))
        host.sizingOptions = []
        panel.contentView = host
        let x = (button?.frame.midX ?? bounds.maxX) - Shell.width / 2
        panel.setFrameTopLeftPoint(NSPoint(x: min(bounds.maxX - Shell.width - 6, max(bounds.minX + 6, x)), y: bounds.maxY - 5))
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    /// 高度跟着内容变，顶边保持不动。
    private func resize(_ h: CGFloat) {
        var f = panel.frame
        guard h > 1, abs(f.height - h) > 0.5 else { return }
        f.origin.y = f.maxY - h
        f.size.height = h
        panel.setFrame(f, display: true)
        panel.invalidateShadow()
    }

    private func hide() {
        guard panel.isVisible else { return }
        #if !PREVIEW
        hiddenAt = ProcessInfo.processInfo.systemUptime
        panel.orderOut(nil)
        panel.contentView = nil
        store.panelVisible = false
        #endif
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { show(.main); return true }
    func applicationDidResignActive(_ notification: Notification) { hide() }

    private func handle(_ e: NSEvent) -> Bool {
        guard panel.isKeyWindow else { return false }
        if e.keyCode == 53 {
            if store.page == .settings { store.page = .main } else { hide() }
            return true
        }
        guard e.modifierFlags.contains(.command) else { return false }
        switch e.charactersIgnoringModifiers {
        case "q": quit()
        case ",": store.page = .settings
        default: return false
        }
        return true
    }
}
