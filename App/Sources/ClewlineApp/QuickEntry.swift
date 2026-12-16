import Carbon.HIToolbox
import ClewlineCore
import SwiftUI

@MainActor @Observable
final class DeliveryChoice {
    var slot: Slot
    var timing: Timing
    var custom: Date
    private var manual: Bool

    init(slot: Slot, date: Date? = nil) {
        self.slot = slot
        timing = date == nil ? slot.defaultTime ?? .now : .custom
        custom = date ?? .now.addingTimeInterval(3600)
        manual = date != nil
    }

    func select(_ slot: Slot) {
        self.slot = slot
        if !manual { timing = slot.defaultTime ?? .now }
    }

    func select(_ time: Timing) {
        manual = true
        timing = time
    }

    var delivery: Delivery { Delivery(slot: slot.id, date: timing.date(custom: custom)) }

    func handle(_ event: NSEvent, slots: [Slot], save: (Delivery) -> Void) -> Bool {
        if event.modifierFlags.contains(.command) {
            guard let key = event.charactersIgnoringModifiers, let digit = Int(key),
                  (1...slots.count).contains(digit) else { return false }
            select(slots[digit - 1])
            return true
        }
        switch Int(event.keyCode) {
        case kVK_Return, kVK_ANSI_KeypadEnter: save(delivery)
        case kVK_LeftArrow, kVK_RightArrow:
            let times = Timing.allCases
            let index = times.firstIndex(of: timing)! + (event.keyCode == kVK_LeftArrow ? -1 : 1)
            if times.indices.contains(index) { select(times[index]) }
        default: return false
        }
        return true
    }
}

struct DeliveryPicker: View {
    let slots: [Slot]
    @Bindable var choice: DeliveryChoice
    var existing = false
    let cancel: () -> Void
    let save: (Delivery) -> Void

    var body: some View {
        VStack(spacing: 14) {
            LazyVGrid(columns: slotColumns(slots)) {
                ForEach(Array(slots.enumerated()), id: \.element.id) { index, slot in
                    Button { choice.select(slot) } label: {
                        SlotCard(slot: slot, active: choice.slot == slot) {
                            Text("⌘\(index + 1)").foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain)
                        .accessibilityAddTraits(choice.slot == slot ? .isSelected : [])
                }
            }.accessibilityLabel("投递到")
            Picker("处理时间", selection: Binding(get: { choice.timing }, set: choice.select)) {
                Text("立即").tag(Timing.now)
                Text("今晚").tag(Timing.tonight)
                Text("明早").tag(Timing.tomorrow)
                Text("自定义").tag(Timing.custom)
            }.pickerStyle(.segmented).labelsHidden()
            if choice.timing == .custom {
                DatePicker("处理时间", selection: $choice.custom).labelsHidden()
            }
            HStack {
                TimelineView(.everyMinute) { context in
                    Text(preview(context.date)).foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                Button("取消", action: cancel)
                Button("投递") { save(choice.delivery) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func preview(_ now: Date) -> String {
        let date = choice.timing.date(now: now, custom: choice.custom)
        if choice.timing == .tonight && date == now { return "已过 20:00，将立即处理" }
        if date <= now { return existing ? "立即处理" : "保存后立即处理" }
        let format = Date.VerbatimFormatStyle(
            format: "\(month: .defaultDigits) 月 \(day: .defaultDigits) 日 \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
            timeZone: .current, calendar: .current)
        return "将在 \(date.formatted(format)) 处理"
    }
}

extension Notebook {
    func pasteImage() -> Bool {
        guard quickChoice == nil, !savingQuick else { return false }
        let board = NSPasteboard.general
        // 文字或 Finder 文件也常附带 TIFF 预览，只有纯图片才当截图附件
        guard board.availableType(from: [.string, .fileURL]) == nil else { return false }
        if let png = board.data(forType: .png) {
            quick.images.append(png)
        } else if let tiff = board.data(forType: .tiff) {
            guard let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
                quickError = "无法读取剪贴板中的图片。"
                return true
            }
            quick.images.append(png)
        } else { return false }
        return true
    }
}

struct QuickEntry: View {
    @Bindable var book: Notebook
    @FocusState private var focused: Bool
    private let types = [("", "无类型"), ("decision", "决策"), ("idea", "灵感"),
                         ("summary", "总结"), ("quote", "金句"), ("link", "链接")]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let choice = book.quickChoice {
                Label("保存并投递", systemImage: "tray.and.arrow.down").font(.headline)
                DeliveryPicker(slots: book.slots, choice: choice,
                               cancel: { book.quickChoice = nil }, save: book.saveQuick)
            } else {
                Text(book.quick.text + "\u{200B}").lineLimit(10).padding(.horizontal, 5)
                    .frame(maxWidth: .infinity, minHeight: 64).fixedSize(horizontal: false, vertical: true)
                    .hidden().overlay(alignment: .topLeading) {
                        if book.quick.text.isEmpty {
                            Text("记下想法、决策或链接…").foregroundStyle(.tertiary).padding(.leading, 5)
                        }
                        TextEditor(text: $book.quick.text).scrollContentBackground(.hidden).focused($focused)
                            .accessibilityLabel("速记")
                    }.font(.system(size: 17))
                if book.quick.type == "decision" || book.quick.hasDecision { decisionFields }
                if !book.quick.images.isEmpty {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(book.quick.images.indices, id: \.self) { i in
                                HStack {
                                    Label("截图-\(i + 1).png", systemImage: "photo")
                                    Button { book.quick.images.remove(at: i) } label: {
                                        Image(systemName: "xmark.circle.fill")
                                    }.buttonStyle(.plain).help("移除图片")
                                }
                            }
                        }
                    }.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if book.capture != nil { Text("正在获取当前页面…").font(.caption).foregroundStyle(.tertiary) }
                if !book.quick.selection.isEmpty || !book.quick.url.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: book.quick.url.isEmpty ? "text.quote" : "link")
                        VStack(alignment: .leading, spacing: 3) {
                            if !book.quick.url.isEmpty { Text(book.quick.title.isEmpty ? book.quick.url : book.quick.title) }
                            if !book.quick.selection.isEmpty { Text(book.quick.selection).italic() }
                        }.lineLimit(1).help(book.quick.url)
                        Spacer()
                        Button(action: book.removeContext) { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).help("移除附带上下文")
                    }.foregroundStyle(.secondary).font(.callout)
                }
                Divider()
                HStack {
                    Picker("类型", selection: $book.quick.type) {
                        ForEach(types, id: \.0) { Text($0.1).tag($0.0) }
                    }.labelsHidden().fixedSize()
                    Spacer()
                    Button("投递…", action: book.chooseQuick)
                        .help("保存并投递（⇧⌘↩）").disabled(!book.canSave)
                    Button("保存") { book.saveQuick() }
                        .buttonStyle(.borderedProminent).help("保存（⌘↩）").disabled(!book.canSave)
                }
            }
            if let error = book.quickError { Text(error).font(.callout).foregroundStyle(.red) }
        }
        .disabled(book.savingQuick)
        .padding(18).frame(width: 470).background(.regularMaterial)
        .onAppear { focused = true }
        .onChange(of: book.focus) { focused = true }
        .onChange(of: book.quickChoice == nil) { focused = book.quickChoice == nil }
    }

    private func field(_ label: String, _ value: Binding<String>) -> some View {
        HStack {
            Text(label).frame(width: 64, alignment: .leading).foregroundStyle(.secondary)
            TextField("可选", text: value).textFieldStyle(.plain).accessibilityLabel(label)
        }
    }

    private var decisionFields: some View {
        VStack(spacing: 7) {
            field("备选方案", $book.quick.options)
            Divider()
            field("决定", $book.quick.conclusion)
            Divider()
            field("理由", $book.quick.reason)
            Divider()
            HStack {
                Text("复查").frame(width: 64, alignment: .leading).foregroundStyle(.secondary)
                Toggle("到期复查", isOn: Binding(get: { book.quick.review != nil },
                    set: { book.quick.review = $0 ? Calendar.current.date(byAdding: .day, value: 7, to: .now) : nil }))
                    .labelsHidden()
                if let review = Binding($book.quick.review) {
                    DatePicker("复查日期", selection: review, displayedComponents: .date).labelsHidden()
                }
                Spacer()
            }
        }
    }
}
