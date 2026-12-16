import ClewlineCore
import SwiftUI

struct MenuPanel: View {
    @Bindable var book: Notebook
    @State private var deleting: Record?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("Clewline").font(.subheadline.weight(.semibold))
                Spacer()
                Button(action: book.showQuick) { Label("速记", systemImage: "square.and.pencil") }
                    .labelStyle(.iconOnly).help("打开速记（⌥⌘N）")
                Button(action: book.showManagement) { Label("Skills", systemImage: "square.grid.2x2") }
                    .labelStyle(.iconOnly).help("管理 Skills")
                Menu {
                    Button("设置…", action: book.showSettings).keyboardShortcut(",")
                    Divider()
                    Button("退出 Clewline") { NSApp.terminate(nil) }.keyboardShortcut("q")
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("更多操作")
            }.buttonStyle(.plain)
            if let warning = book.hotKeyError { Text(warning).foregroundStyle(.orange) }
            if let message = book.message {
                HStack {
                    Text(message).font(.callout).foregroundStyle(.red).lineLimit(3).help(message)
                    Spacer()
                    Button { book.message = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                }
            }
            if let payload = book.payload {
                delivery(payload)
            } else if let deleting {
                VStack(alignment: .leading, spacing: 12) {
                    Text("要将“\(deleting.title)”移到废纸篓吗？").lineLimit(2)
                    Text("只会移除这条记录，附件和已生成的笔记会保留。").foregroundStyle(.secondary)
                    HStack {
                        Spacer()
                        Button("取消") { self.deleting = nil }
                        Button("移到废纸篓", role: .destructive) {
                            book.perform { try $0.trash(deleting.id) }
                            self.deleting = nil
                        }
                    }
                }
            } else {
                // M3 的调用链路页与收件页在这里切换。
                inbox
            }
        }.disabled(book.writing != nil).padding(16).frame(width: 420).background(.regularMaterial)
            .onChange(of: book.focus) { deleting = nil }
    }

    private func delivery(_ payload: Payload) -> some View {
        let record: Record? = if case let .record(item) = payload { item } else { nil }
        let title: String = switch payload {
        case .draft(let draft): draft.title.isEmpty ? draft.text : draft.title
        case .record(let record): record.title
        }
        return VStack(alignment: .leading, spacing: 14) {
            Text(title).foregroundStyle(.secondary).lineLimit(2)
            DeliveryPicker(slots: book.slots, choice: book.menuChoice, existing: record != nil,
                           cancel: { book.payload = nil }, save: book.deliver)
        }
    }

    private var inbox: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: slotColumns(book.slots)) {
                ForEach(book.slots) { slot in
                    SlotTile(slot: slot, book: book)
                }
            }
            HStack {
                Text(book.slots.first { $0.id == book.filter }?.name ?? "最近记录")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if book.filter != nil { Button("返回最近", action: { book.filter = nil }).buttonStyle(.link) }
                if !book.issues.isEmpty {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
                        .help(book.issues.joined(separator: "\n")).accessibilityLabel("部分记录无法读取")
                }
                Text("近两个月").foregroundStyle(.tertiary).font(.caption)
            }.padding(.top, 4)
            let items = book.filter.map { id in book.records.filter { $0.slot == id } } ?? Array(book.records.prefix(20))
            if items.isEmpty {
                Text("将内容拖到上方投递，或按 ⌥⌘N 速记").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).frame(height: 88)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { record in
                            RecordRow(record: record, book: book) { deleting = record }
                        }
                    }
                }.frame(height: CGFloat(min(items.count, 6)) * 54)
            }
        }
    }
}

private struct RecordRow: View {
    let record: Record
    let book: Notebook
    let delete: () -> Void
    @State private var hovering = false

    private var slot: Slot? { book.slots.first { $0.id == record.slot } }
    private var symbol: String {
        switch record.type {
        case "decision": "checkmark.seal"
        case "idea": "lightbulb"
        case "summary": "text.alignleft"
        case "quote": "quote.bubble"
        case "link": "link"
        case "file": "doc"
        default: "note.text"
        }
    }

    private var status: String {
        switch record.state {
        case .saved: "已保存"
        case .pending: "待处理"
        case .failed: "处理失败"
        case .processed: "已处理"
        }
    }

    var body: some View {
        HStack {
            if record.state == .saved || record.state == .pending {
                summary.onDrag {
                    let provider = NSItemProvider()
                    provider.registerDataRepresentation(forTypeIdentifier: DropView.recordType.rawValue, visibility: .ownProcess) { done in
                        done(Data(record.id.path.utf8), nil)
                        return nil
                    }
                    return provider
                }
            } else { summary }
            if record.state == .processed, record.result != nil {
                Button("打开笔记") {
                    do { open(try record.resultFile(in: book.paths.records.vault)) }
                    catch { book.message = error.localizedDescription }
                }.buttonStyle(.link).opacity(hovering ? 1 : 0)
            }
            Menu {
                if record.state != .processed, let initial = slot ?? book.slots.first {
                    let title = record.state == .failed ? "重新投递…" : record.state == .pending ? "更改投递…" : "投递…"
                    Button(title) { book.propose(.record(record), to: initial) }
                }
                if record.state == .pending {
                    Button("取消投递") { book.perform { try $0.update(record.id, delivery: nil) } }
                }
                Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([record.id]) }
                Divider()
                Button("移到废纸篓…", role: .destructive, action: delete)
            } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("更多操作")
                .opacity(hovering ? 1 : 0)
        }
        .padding(.horizontal, 7).frame(height: 54)
        .background(.primary.opacity(hovering ? 0.06 : 0), in: .rect(cornerRadius: 7))
        .contentShape(Rectangle()).onHover { hovering = $0 }
    }

    private var summary: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 4) {
                Text(record.title)
                HStack(spacing: 4) {
                    if let name = slot?.name ?? record.slot { Text(name); Text("·") }
                    Text(status)
                    Text("·")
                    Text(record.created, format: .relative(presentation: .named).locale(Locale(identifier: "zh_CN")))
                }.font(.caption).foregroundStyle(.secondary)
            }.lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        .onTapGesture { open(record.id) }
        .help(record.error ?? record.processAt?.formatted() ?? record.title)
    }

    private func open(_ file: URL) {
        if NSWorkspace.shared.open(file) { book.closeMenu() }
        else { book.message = "无法打开“\(file.lastPathComponent)”。" }
    }
}

func slotColumns(_ slots: [Slot]) -> [GridItem] {
    Array(repeating: GridItem(.flexible(), spacing: 8), count: min(3, max(1, slots.count)))
}

struct SlotCard<Content: View>: View {
    let slot: Slot
    let active: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 6) {
            Text(slot.name).font(.callout.weight(.medium)).lineLimit(1)
            content().font(.caption).monospacedDigit()
        }
        .frame(maxWidth: .infinity).padding(.vertical, 10)
        .background(active ? Color.accentColor.opacity(0.14) : .secondary.opacity(0.08), in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(active ? Color.accentColor : .clear) }
        .contentShape(Rectangle())
    }
}

private struct SlotTile: View {
    let slot: Slot
    let book: Notebook
    @State private var hovering = false

    var body: some View {
        let items = book.records.filter { $0.slot == slot.id }
        let counts = [(Record.State.pending, "待处理"), (.processed, "已处理"), (.failed, "处理失败")].compactMap { state, label in
            let count = items.filter { $0.state == state }.count
            return count == 0 ? nil : (state, "\(count) \(label)")
        }
        SlotCard(slot: slot, active: hovering || book.filter == slot.id) {
            if counts.isEmpty { Text("空闲").foregroundStyle(.tertiary) }
            else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 5) { labels(counts) }.fixedSize()
                    VStack(spacing: 2) { labels(counts) }
                }
            }
        }
        .overlay { DropTarget(highlighted: $hovering, click: select) { book.accept($0, slot: slot) } }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { select() }
        .help("点按查看队列记录，或将内容拖到这里投递")
    }

    private func labels(_ counts: [(Record.State, String)]) -> some View {
        ForEach(counts, id: \.1) { state, label in
            Text(label).foregroundStyle(state == .failed ? Color.orange : .secondary)
        }
    }

    private func select() { book.filter = book.filter == slot.id ? nil : slot.id }
}
