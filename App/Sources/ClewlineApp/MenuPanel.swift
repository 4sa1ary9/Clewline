import ClewlineCore
import SwiftUI

struct MenuPanel: View {
    @Bindable var book: Notebook
    @State private var deleting: Record?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Clewline").font(.headline)
                Spacer()
                Button(action: book.showQuick) { Label("速记", systemImage: "square.and.pencil") }
                    .help("速记 ⌥⌘N")
                Button(action: book.showManagement) { Image(systemName: "slider.horizontal.3") }.help("Skills 与设置")
                Menu {
                    Button("退出 Clewline") { NSApp.terminate(nil) }.keyboardShortcut("q")
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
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
                    Text("将“\(deleting.title)”移到废纸篓？").lineLimit(2)
                    Text("仅移除 Markdown 记录，保留附件和 Facet 笔记。").foregroundStyle(.secondary)
                    HStack {
                        Spacer()
                        Button("取消") { self.deleting = nil }
                        Button("移到废纸篓", role: .destructive) {
                            book.perform { try book.paths.records.trash(deleting.id) }
                            self.deleting = nil
                        }
                    }
                }
            } else {
                // M3 的调用链路页与收件页在这里切换。
                inbox
            }
        }.padding(16).frame(width: 408).background(.regularMaterial)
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
            DeliveryPicker(slots: book.slots, initial: book.target, date: record?.processAt,
                           cancel: { book.payload = nil }, save: book.deliver)
        }
    }

    private var inbox: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: min(3, max(1, book.slots.count)))) {
                ForEach(book.slots) { slot in
                    SlotTile(slot: slot, book: book)
                }
            }
            HStack {
                Text(book.slots.first { $0.id == book.filter }?.name ?? "最近记录")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if book.filter != nil { Button("显示最近", action: { book.filter = nil }).buttonStyle(.link) }
                Text("近两个月").foregroundStyle(.secondary).font(.caption)
            }.padding(.top, 4)
            let items = book.filter.map { id in book.records.filter { $0.slot == id } } ?? Array(book.records.prefix(20))
            if items.isEmpty {
                Text("拖到上方的槽，或按 ⌥⌘N 速记").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).frame(height: 88)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { record in
                            Divider()
                            row(record)
                        }
                    }
                }.frame(height: CGFloat(min(items.count, 6)) * 54)
            }
        }
    }

    private func row(_ record: Record) -> some View {
        let slot = book.slots.first { $0.id == record.slot }
        let actionable = record.state == .saved || record.state == .pending
        return HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(record.title).lineLimit(1)
                HStack(spacing: 5) {
                    if let name = slot?.name ?? record.slot { Text(name) }
                    switch record.state {
                    case .saved: Text(record.created, style: .relative)
                    case .pending:
                        Image(systemName: "clock")
                        if let date = record.processAt { Text(date, format: .dateTime.month().day().hour().minute()) }
                    case .failed: Text(record.error ?? "失败").foregroundStyle(.red).lineLimit(1)
                    case .processed: Label("已处理", systemImage: "checkmark").foregroundStyle(.green)
                    }
                }.font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { open(record.id) }
                .help(record.error ?? record.title)
                .onDrag {
                    let provider = NSItemProvider()
                    if actionable {
                        provider.registerDataRepresentation(forTypeIdentifier: DropView.recordType.rawValue, visibility: .ownProcess) { done in
                            done(Data(record.id.path.utf8), nil)
                            return nil
                        }
                    }
                    return provider
                }
            if record.state == .processed, record.result != nil {
                Button("查看结果") {
                    do { open(try record.resultFile(in: book.paths.records.vault)) }
                    catch { book.message = error.localizedDescription }
                }.buttonStyle(.link)
            }
            Menu {
                if actionable {
                    if let initial = slot ?? book.slots.first {
                        Button(record.state == .pending ? "更改投递…" : "投递…") {
                            book.propose(.record(record), to: initial)
                        }
                    }
                    if record.state == .pending {
                        Button("撤回投递") { book.perform { try book.paths.records.update(record.id, delivery: nil) } }
                    }
                }
                Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([record.id]) }
                Divider()
                Button("删除…", role: .destructive) { deleting = record }
            } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("记录操作")
        }.frame(height: 53)
    }

    private func open(_ file: URL) {
        if NSWorkspace.shared.open(file) { book.closeMenu() }
        else { book.message = "无法打开 \(file.lastPathComponent)" }
    }
}

private struct SlotTile: View {
    let slot: Slot
    let book: Notebook
    @State private var hovering = false

    var body: some View {
        let items = book.records.filter { $0.slot == slot.id }
        let active = hovering || book.filter == slot.id
        VStack(spacing: 8) {
            Text(slot.name).font(.callout.weight(.medium)).lineLimit(1)
            HStack(spacing: 7) {
                count(items, .pending, "clock", "待处理", .secondary)
                count(items, .processed, "checkmark", "已处理", .green)
                count(items, .failed, "exclamationmark.triangle", "失败", .orange)
            }.font(.caption).monospacedDigit()
        }
        .frame(maxWidth: .infinity).padding(.vertical, 12)
        .background(active ? Color.accentColor.opacity(0.14) : .secondary.opacity(0.08), in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(active ? Color.accentColor : .clear) }
        .overlay { DropTarget(highlighted: $hovering, click: select) { book.accept($0, slot: slot) } }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { select() }
        .help("点击查看全部，或拖到这里投递")
    }

    private func select() { book.filter = book.filter == slot.id ? nil : slot.id }
    private func count(_ items: [Record], _ state: Record.State, _ icon: String, _ title: String, _ color: Color) -> some View {
        let value = items.filter { $0.state == state }.count
        return HStack(spacing: 2) {
            Image(systemName: icon).foregroundStyle(value == 0 ? .secondary : color)
            Text("\(value)")
        }.accessibilityLabel("\(title) \(value)")
    }
}
