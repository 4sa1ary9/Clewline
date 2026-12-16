import Carbon.HIToolbox
import ClewlineCore
import SwiftUI

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    var escape: () -> Void = {}
    var submit: ((Bool) -> Void)?

    init(content: some View) {
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                   backing: .buffered, defer: false)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hidesOnDeactivate = false
        let host = NSHostingView(rootView: content.fixedSize().onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] size in
            guard let self, size != self.contentView?.frame.size else { return }
            let top = NSPoint(x: self.frame.minX, y: self.frame.maxY)
            self.setContentSize(size)
            self.setFrameTopLeftPoint(top)
        })
        host.sizingOptions = [.intrinsicContentSize]
        contentView = host
        setContentSize(host.fittingSize)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        if event.keyCode == kVK_Return, flags == .command || flags == [.shift, .command], let submit {
            submit(flags.contains(.shift))
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == kVK_Escape,
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            escape()
            return
        }
        super.sendEvent(event)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let book = Notebook()
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private lazy var menu = FloatingPanel(content: MenuPanel(book: book))
    private lazy var quick = FloatingPanel(content: QuickEntry(book: book))
    private var management: NSWindow?
    private var hotKey: EventHotKeyRef?
    private var capture: Task<Void, Never>?
    private var clickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installEditMenu()
        book.showManagement = { [weak self] in self?.manage() }
        book.showQuick = { [weak self] in self?.toggleQuick() }
        book.closeMenu = { [weak self] in self?.menu.orderOut(nil) }
        book.closeQuick = { [weak self] in
            guard let self else { return }
            capture?.cancel()
            quick.orderOut(nil)
            if !book.quick.hasContent { book.quick.source = "" }
            book.choosing = false
            book.quickError = nil
        }
        menu.escape = { [weak self] in
            if self?.book.payload != nil { self?.book.payload = nil }
            else { self?.book.closeMenu() }
        }
        quick.escape = { [weak self] in self?.book.closeQuick() }
        quick.submit = { [weak book] send in
            guard let book, !book.choosing, book.quick.hasContent else { return }
            if send { book.chooseQuick() } else { book.saveQuick() }
        }
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "tray.and.arrow.down", accessibilityDescription: "Clewline")
            button.action = #selector(toggleMenu)
            button.target = self
            let receiver = DropView(frame: button.bounds)
            receiver.autoresizingMask = [.width, .height]
            receiver.click = { [weak self] in self?.toggleMenu() }
            receiver.enter = { [weak self] inside in
                guard inside, let self, !menu.isVisible else { return }
                presentMenu(dragging: true)
            }
            receiver.cancel = { [weak self] in
                guard let self, !menu.isKeyWindow, book.payload == nil else { return }
                book.closeMenu()
            }
            button.addSubview(receiver)
        }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self else { return }
            if menu.isVisible { book.closeMenu() }
            if quick.isVisible { book.closeQuick() }
        }
        registerHotKey()
    }

    private func registerHotKey() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { (NSApp.delegate as? AppDelegate)?.toggleQuick() }
            return noErr
        }, 1, &type, nil, nil)
        let key = EventHotKeyID(signature: 0x434C4557, id: 1)
        if installed != noErr || RegisterEventHotKey(UInt32(kVK_ANSI_N), UInt32(cmdKey | optionKey),
                                                      key, GetApplicationEventTarget(), 0, &hotKey) != noErr {
            book.hotKeyError = "无法注册 ⌥⌘N，请检查快捷键冲突。"
        }
    }

    @objc private func toggleMenu() {
        if menu.isVisible { book.closeMenu() }
        else { presentMenu(dragging: false) }
    }

    private func presentMenu(dragging: Bool) {
        guard let button = item.button, let window = button.window else { return }
        if quick.isVisible { book.closeQuick() }
        book.filter = nil
        book.payload = nil
        book.focus += 1
        book.loadSlots()
        book.refresh()
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = window.screen?.visibleFrame ?? anchor
        let x = min(max(visible.minX + 6, anchor.midX - menu.frame.width / 2), visible.maxX - menu.frame.width - 6)
        menu.setFrameTopLeftPoint(NSPoint(x: x, y: anchor.minY - 4))
        if dragging { menu.orderFrontRegardless() }
        else { menu.makeKeyAndOrderFront(nil) }
    }

    private func toggleQuick() {
        if quick.isVisible { book.closeQuick(); return }
        let source = NSWorkspace.shared.frontmostApplication
        book.closeMenu()
        if !book.quick.hasContent, book.quick.source.isEmpty, let source, source.processIdentifier != getpid() {
            captureSource(source)
        }
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            quick.setFrameTopLeftPoint(NSPoint(x: frame.midX - quick.frame.width / 2, y: frame.midY + frame.height * 0.24))
        }
        quick.makeKeyAndOrderFront(nil)
        book.focus += 1
    }

    private func captureSource(_ app: NSRunningApplication) {
        let name = app.localizedName ?? ""
        let pid = app.processIdentifier
        let id = UserDefaults.standard.bool(forKey: "ignoreBrowser") ? "" : app.bundleIdentifier ?? ""
        book.quick.source = name
        capture = Task {
            let selection = await Task.detached { Capture.selection(pid: pid) }.value
            guard !Task.isCancelled, book.quick.source == name else { return }
            book.quick.selection = selection
            do {
                let page = try await Task.detached { try Capture.browser(id) }.value
                guard !Task.isCancelled, book.quick.source == name, let page else { return }
                book.quick.url = page.url
                book.quick.title = page.title
            } catch {
                if !Task.isCancelled, book.quick.source == name { book.quickError = error.localizedDescription }
            }
        }
    }

    private func manage() {
        book.closeMenu()
        if management == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: Management(book: book)))
            window.identifier = .init("management")
            window.title = "Clewline"
            window.setContentSize(.init(width: 940, height: 640))
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.center()
            management = window
        }
        NSApp.activate()
        management?.makeKeyAndOrderFront(nil)
    }

    private func installEditMenu() {
        let main = NSMenu()
        let application = main.addItem(withTitle: "Clewline", action: nil, keyEquivalent: "")
        application.submenu = NSMenu()
        application.submenu?.addItem(withTitle: "退出 Clewline", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = main.addItem(withTitle: "编辑", action: nil, keyEquivalent: "")
        edit.submenu = NSMenu(title: "编辑")
        for (title, action, key) in [("撤销", "undo:", "z"), ("重做", "redo:", "Z"), ("剪切", "cut:", "x"),
                                     ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            edit.submenu?.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        NSApp.mainMenu = main
    }
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.setActivationPolicy(.accessory)
application.delegate = delegate
application.run()
