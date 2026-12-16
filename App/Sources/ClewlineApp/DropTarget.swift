import AppKit
import ClewlineCore
import SwiftUI

final class DropView: NSView {
    static let recordType = NSPasteboard.PasteboardType("app.clewline.record")
    var enter: (Bool) -> Void = { _ in }
    var drop: ((NSPasteboard) -> Void)?
    var click: () -> Void = {}
    var cancel: () -> Void = {}

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL, .URL, .string, Self.recordType])
    }

    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { click() }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        enter(true)
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { enter(false) }
    override func draggingEnded(_ sender: NSDraggingInfo) { cancel() }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { drop != nil }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        enter(false)
        guard let drop else { return false }
        drop(sender.draggingPasteboard)
        window?.makeKey()
        return true
    }
}

struct DropTarget: NSViewRepresentable {
    @Binding var highlighted: Bool
    let click: () -> Void
    let drop: (NSPasteboard) -> Void

    func makeNSView(context: Context) -> DropView { DropView(frame: .zero) }
    func updateNSView(_ view: DropView, context: Context) {
        view.enter = { highlighted = $0 }
        view.click = click
        view.drop = drop
    }
}

extension Notebook {
    func accept(_ board: NSPasteboard, slot: Slot) {
        if let data = board.data(forType: DropView.recordType) {
            guard let record = records.first(where: { $0.id.path == String(decoding: data, as: UTF8.self) }),
                  record.state == .pending || record.state == .saved else {
                message = "这条记录已处理或不存在。"
                return
            }
            propose(.record(record), to: slot)
            return
        }
        guard (board.pasteboardItems?.count ?? 0) <= 1 else {
            message = "一次只能拖入一项内容。"
            return
        }
        var draft = Draft()
        draft.source = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
        if let file = board.string(forType: .fileURL).flatMap(URL.init(string:)), file.isFileURL {
            guard let file = (file as NSURL).filePathURL else {
                message = "无法获取文件路径，请重新拖入文件。"
                return
            }
            draft.file = file
            draft.type = "file"
            draft.title = file.lastPathComponent
        } else if let url = board.string(forType: .URL) {
            draft.type = "link"
            draft.url = url
            draft.text = url
            draft.title = board.string(forType: .init("public.url-name")) ?? ""
        } else if let text = board.string(forType: .string) {
            draft.text = text
            if let url = URL(string: text, encodingInvalidCharacters: false),
               ["http", "https"].contains(url.scheme?.lowercased()), url.host != nil {
                draft.type = "link"
                draft.url = text
            }
        }
        guard draft.hasContent else { message = "请拖入文字、链接或文件。"; return }
        propose(.draft(draft), to: slot)
    }
}
