import Carbon.HIToolbox
import ClewlineCore
import SwiftUI

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    var escape: () -> Void = {}
    var submit: ((Bool) -> Void)?
    var pasteImage: (() -> Bool)?
    var deliveryKey: ((NSEvent) -> Bool)?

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
        if (firstResponder as? NSTextView)?.hasMarkedText() == true {
            return super.performKeyEquivalent(with: event)
        }
        if flags == .command {
            if event.keyCode == kVK_ANSI_V, pasteImage?() == true { return true }
            if deliveryKey?(event) == true { return true }
        }
        if event.keyCode == kVK_Return, flags == .command || flags == [.shift, .command], let submit {
            submit(flags.contains(.shift))
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, (firstResponder as? NSTextView)?.hasMarkedText() != true {
            if event.keyCode == kVK_Escape { escape(); return }
            if event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty,
               deliveryKey?(event) == true { return }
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
    private var feedback: Task<Void, Never>?
    private var settings: NSWindow?
    private var clickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installEditMenu()
        book.showManagement = { [weak self] in self?.manage() }
        book.showQuick = { [weak self] in self?.toggleQuick() }
        book.closeMenu = { [weak self] in self?.menu.orderOut(nil) }
        book.showSettings = { [weak self] in self?.openSettings() }
        book.saved = { [weak self] in self?.showCheckmark() }
        book.closeQuick = { [weak self] in
            guard let self else { return }
            quick.orderOut(nil)
            if !book.quick.hasInput {
                book.removeContext()
                book.quick = Draft()
            }
            book.quickChoice = nil
            book.quickError = nil
            Task {
                do { try await book.persistDraft() }
                catch { book.quickError = "无法存储草稿。\(error.localizedDescription)" }
            }
        }
        menu.escape = { [weak book] in
            guard let book, book.writing == nil else { return }
            if book.payload != nil { book.payload = nil }
            else { book.closeMenu() }
        }
        quick.escape = { [weak book] in
            guard let book, !book.savingQuick else { return }
            if book.quickChoice != nil { book.quickChoice = nil }
            else { book.closeQuick() }
        }
        menu.deliveryKey = { [weak book] event in
            guard let book, book.payload != nil, book.writing == nil else { return false }
            return book.menuChoice.handle(event, slots: book.slots, save: book.deliver)
        }
        quick.deliveryKey = { [weak book] event in
            guard let book, let choice = book.quickChoice, book.writing == nil else { return false }
            return choice.handle(event, slots: book.slots, save: book.saveQuick)
        }
        quick.pasteImage = { [weak book] in book?.pasteImage() ?? false }
        quick.submit = { [weak book] send in
            guard let book, book.quickChoice == nil else { return }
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
            if quick.isVisible, !book.savingQuick { book.closeQuick() }
        }
        registerHotKey()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await book.writing?.value
            do {
                try await book.persistDraft()
                sender.reply(toApplicationShouldTerminate: true)
            } catch {
                book.quickError = "无法存储草稿。\(error.localizedDescription)"
                if !quick.isVisible { toggleQuick() }
                sender.reply(toApplicationShouldTerminate: false)
            }
        }
        return .terminateLater
    }

    private func showCheckmark() {
        feedback?.cancel()
        item.button?.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "已保存")
        feedback = Task {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            item.button?.image = NSImage(systemSymbolName: "tray.and.arrow.down", accessibilityDescription: "Clewline")
        }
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
            book.hotKeyError = "快捷键 ⌥⌘N 已被其他应用占用，无法启用。"
        }
    }

    @objc private func toggleMenu() {
        if menu.isVisible { book.closeMenu() }
        else { presentMenu(dragging: false) }
    }

    private func presentMenu(dragging: Bool) {
        guard let button = item.button, let window = button.window else { return }
        guard !book.savingQuick else { return }
        if quick.isVisible { book.closeQuick() }
        book.filter = nil
        book.focus += 1
        if book.payload == nil { book.loadSlots() }
        book.refresh()
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = window.screen?.visibleFrame ?? anchor
        let x = min(max(visible.minX + 6, anchor.midX - menu.frame.width / 2), visible.maxX - menu.frame.width - 6)
        menu.setFrameTopLeftPoint(NSPoint(x: x, y: anchor.minY - 4))
        if dragging { menu.orderFrontRegardless() }
        else { menu.makeKeyAndOrderFront(nil) }
    }

    private func toggleQuick() {
        guard !book.savingQuick else { return }
        if quick.isVisible { book.closeQuick(); return }
        let source = NSWorkspace.shared.frontmostApplication
        book.closeMenu()
        if !book.quick.hasInput, let source, source.processIdentifier != getpid() {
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
        book.capture = Task {
            let selection = Task.detached { Capture.selection(pid: pid) }
            let browser = Task.detached { try Capture.browser(id) }
            let text = await selection.value
            guard !Task.isCancelled else { return }
            book.quick.selection = text
            let result = await browser.result
            guard !Task.isCancelled else { return }
            book.capture = nil
            switch result {
            case .success(let page):
                book.quick.url = page?.url ?? ""
                book.quick.title = page?.title ?? ""
            case .failure(let error): book.quickError = error.localizedDescription
            }
        }
    }

    @objc private func openSettings() {
        guard !book.savingQuick else { return }
        book.closeMenu()
        if quick.isVisible { book.closeQuick() }
        if settings == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: Preferences(book: book)))
            window.title = "设置"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settings = window
        }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }

    private func manage() {
        book.closeMenu()
        if management == nil {
            let controls = SkillControls()
            let window = NSWindow(contentViewController: NSHostingController(rootView: Management(book: book, controls: controls)))
            let toolbar = NSToolbar(identifier: "Skills")
            toolbar.delegate = controls
            toolbar.displayMode = .iconOnly
            window.toolbar = toolbar
            window.identifier = .init("management")
            window.title = "Skills"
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
        application.submenu?.addItem(withTitle: "设置…", action: #selector(openSettings), keyEquivalent: ",").target = self
        application.submenu?.addItem(.separator())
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
