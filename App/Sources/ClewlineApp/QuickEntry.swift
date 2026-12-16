import ClewlineCore
import SwiftUI

struct DeliveryPicker: View {
    let slots: [Slot]
    let cancel: () -> Void
    let save: (Delivery) -> Void
    @State private var slot: String
    @State private var timing: Timing
    @State private var custom: Date

    init(slots: [Slot], initial: String, date: Date? = nil, cancel: @escaping () -> Void,
         save: @escaping (Delivery) -> Void) {
        self.slots = slots
        self.cancel = cancel
        self.save = save
        _slot = State(initialValue: initial)
        _timing = State(initialValue: date == nil ? slots.first { $0.id == initial }?.defaultTime ?? .now : .custom)
        _custom = State(initialValue: date ?? .now.addingTimeInterval(3600))
    }

    var body: some View {
        VStack(spacing: 14) {
            Picker("投递到", selection: $slot) {
                ForEach(slots) { Text($0.name).tag($0.id) }
            }
            .onChange(of: slot) { _, id in timing = slots.first { $0.id == id }?.defaultTime ?? .now }
            Picker("处理时间", selection: $timing) {
                Text("立即").tag(Timing.now)
                Text("今晚").tag(Timing.tonight)
                Text("明早").tag(Timing.tomorrow)
                Text("自定义").tag(Timing.custom)
            }.pickerStyle(.segmented).labelsHidden()
            if timing == .custom {
                DatePicker("处理时间", selection: $custom).labelsHidden()
            }
            HStack {
                if timing == .tonight || timing == .tomorrow {
                    Text(timing.date(custom: custom), format: .dateTime.month().day().hour().minute())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消", action: cancel)
                Button("确认投递") { save(Delivery(slot: slot, date: timing.date(custom: custom))) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(!slots.contains { $0.id == slot })
            }
        }
    }
}

struct QuickEntry: View {
    @Bindable var book: Notebook
    @FocusState private var focused: Bool
    private let types = [("", "不分类"), ("decision", "决策"), ("idea", "灵感"),
                         ("summary", "总结"), ("quote", "金句"), ("link", "链接")]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if book.choosing {
                Label("保存并投递", systemImage: "tray.and.arrow.down").font(.headline)
                DeliveryPicker(slots: book.slots, initial: book.slots.first?.id ?? "",
                               cancel: { book.choosing = false }, save: book.saveQuick)
            } else {
                ZStack(alignment: .topLeading) {
                    if book.quick.text.isEmpty {
                        Text("记下刚才的想法…").foregroundStyle(.tertiary).padding(.leading, 5)
                    }
                    TextEditor(text: $book.quick.text)
                        .scrollContentBackground(.hidden).focused($focused)
                }.font(.system(size: 17)).frame(height: 108)
                if book.quick.type == "decision" { decisionFields }
                if !book.quick.source.isEmpty || !book.quick.selection.isEmpty || !book.quick.url.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: book.quick.url.isEmpty ? "text.quote" : "link")
                        VStack(alignment: .leading, spacing: 3) {
                            Text(book.quick.title.isEmpty ? book.quick.source : book.quick.title)
                            if !book.quick.selection.isEmpty { Text(book.quick.selection).italic() }
                        }.lineLimit(1).help(book.quick.url)
                        Spacer()
                        Button {
                            book.quick.source = ""
                            book.quick.title = ""
                            book.quick.url = ""
                            book.quick.selection = ""
                        } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).help("移除来源与选区")
                    }.foregroundStyle(.secondary).font(.callout)
                }
                Divider()
                HStack {
                    Picker("类型", selection: $book.quick.type) {
                        ForEach(types, id: \.0) { Text($0.1).tag($0.0) }
                    }.labelsHidden().fixedSize()
                    Spacer()
                    Button("投递…", action: book.chooseQuick)
                        .help("保存并投递 ⇧⌘↩").disabled(!book.quick.hasContent)
                    Button("保存 ⌘↩") { book.saveQuick() }
                        .buttonStyle(.borderedProminent).disabled(!book.quick.hasContent)
                }
            }
            if let error = book.quickError { Text(error).font(.callout).foregroundStyle(.red) }
        }
        .padding(18).frame(width: 470).background(.regularMaterial)
        .onAppear { focused = true }
        .onChange(of: book.focus) { focused = true }
        .onChange(of: book.choosing) { focused = !book.choosing }
    }

    private var decisionFields: some View {
        VStack(spacing: 8) {
            TextField("候选", text: $book.quick.options)
            TextField("结论", text: $book.quick.conclusion)
            TextField("理由", text: $book.quick.reason)
            HStack {
                Toggle("安排复查", isOn: Binding(get: { book.quick.review != nil },
                    set: { book.quick.review = $0 ? Calendar.current.date(byAdding: .day, value: 7, to: .now) : nil }))
                if let review = Binding($book.quick.review) {
                    DatePicker("复查日期", selection: review, displayedComponents: .date).labelsHidden()
                }
                Spacer()
            }
        }.textFieldStyle(.roundedBorder)
    }
}
