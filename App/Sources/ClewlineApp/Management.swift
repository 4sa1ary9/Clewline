import ClewlineCore
import ServiceManagement
import SwiftUI

@MainActor @Observable
final class SkillControls: NSObject, NSToolbarDelegate {
    var filter: Bool?
    var search = ""
    var copying: (Agent, Agent)?
    var refresh = 0

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, .init("controls")]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard id.rawValue == "controls" else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.view = NSHostingView(rootView: controls)
        return item
    }

    private var controls: some View {
        @Bindable var model = self
        return HStack(spacing: 12) {
            Picker("筛选", selection: $model.filter) {
                Text("全部").tag(Bool?.none)
                Text("未启用").tag(false as Bool?)
                Text("已启用").tag(true as Bool?)
            }.pickerStyle(.segmented).labelsHidden()
            Menu("复制配置") {
                ForEach(Agent.allCases) { from in
                    Menu("从 \(from.info.name) 复制到") {
                        ForEach(Agent.allCases.filter { $0 != from }) { to in
                            Button(to.info.name) { model.copying = (from, to) }
                        }
                    }
                }
            }
            Button { model.refresh += 1 } label: { Image(systemName: "arrow.clockwise") }.help("刷新")
            TextField("搜索名称、简介或来源", text: $model.search)
                .textFieldStyle(.roundedBorder).frame(width: 220)
        }.fixedSize()
    }
}

struct Management: View {
    let book: Notebook
    let controls: SkillControls
    @State private var skills = [Skill]()
    @State private var readOnly = [String]()
    @State private var issues = [String]()
    @State private var message: String?
    @State private var showReadOnly = false
    @State private var hovered: String?

    private static let icons = Dictionary(uniqueKeysWithValues: Agent.allCases.compactMap { agent -> (Agent, NSImage)? in
        guard let file = Bundle.main.url(forResource: agent.info.icon, withExtension: "svg", subdirectory: "AgentIcons"),
              let icon = NSImage(contentsOf: file) else { return nil }
        icon.isTemplate = agent.info.icon.hasSuffix("template")
        return (agent, icon)
    })

    var body: some View {
        let filtered = skills.filter { skill in
            if let filter = controls.filter, filter != skill.links.values.contains(.linked) { return false }
            return controls.search.isEmpty || [skill.name, skill.id, skill.description, skill.source ?? ""].contains {
                $0.localizedCaseInsensitiveContains(controls.search)
            }
        }
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(filtered.isEmpty ? "Skills" : "\(filtered.count) 个 Skill")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                ForEach(Agent.allCases) { agent in
                    HStack(spacing: 4) {
                        if let icon = Self.icons[agent] {
                            Image(nsImage: icon).resizable().scaledToFit().frame(width: 16, height: 16)
                        }
                        Text(agent.info.name).font(.caption.weight(.medium))
                    }.frame(width: 110).help(book.paths.agents[agent] ?? "")
                }
                Spacer().frame(width: 30)
            }.padding(.horizontal, 16).padding(.vertical, 10)
            Divider()
            List(filtered) { skill in
                row(skill).listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            }.listStyle(.plain)
                .overlay {
                    if filtered.isEmpty {
                        ContentUnavailableView(skills.isEmpty ? "未找到任何 Skill" : "没有匹配的 Skill",
                            systemImage: "folder", description: skills.isEmpty ? Text("请在“设置”中检查 Skills 源文件夹。") : nil)
                    }
                }
            Divider()
            if let message {
                HStack {
                    ScrollView { Text(message).textSelection(.enabled).foregroundStyle(.red) }.frame(maxHeight: 80)
                    Button("好") { self.message = nil }
                }.padding()
            }
            HStack {
                Text("OpenCode 会自动共享 Claude Code 和 Codex 中已启用的 Skill。")
                Spacer()
                if !issues.isEmpty {
                    Label("部分信息无法读取", systemImage: "exclamationmark.triangle").help(issues.joined(separator: "\n"))
                }
                if !readOnly.isEmpty {
                    Button("未托管项 (\(readOnly.count))") { showReadOnly.toggle() }
                        .popover(isPresented: $showReadOnly) {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(readOnly, id: \.self) { Text($0).textSelection(.enabled) }
                                }.padding()
                            }.frame(width: 460, height: 200)
                        }
                }
            }.padding(12).foregroundStyle(.secondary).font(.callout)
        }
        .frame(minWidth: 840, minHeight: 520)
        .onAppear(perform: scan)
        .onChange(of: controls.refresh) { message = nil; scan() }
        .onChange(of: book.paths) { scan() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if (note.object as? NSWindow)?.identifier?.rawValue == "management" { scan() }
        }
        .alert(copyTitle, isPresented: Binding(get: { controls.copying != nil }, set: { if !$0 { controls.copying = nil } }),
               presenting: controls.copying) { from, to in
            Button("取消", role: .cancel) {}
            Button("替换", role: .destructive) { change(copyChanges(from, to)) }
        } message: { from, to in
            let changes = copyChanges(from, to)
            let add = changes.filter(\.enabled).count
            let skip = skills.filter { $0.links[from] == .protected || $0.links[to] == .protected }.count
            Text("将启用 \(add) 项、停用 \(changes.count - add) 项，跳过 \(skip) 个未托管项。")
        }
    }

    private var copyTitle: String {
        guard let (from, to) = controls.copying else { return "" }
        return "要将 \(from.info.name) 的配置复制到 \(to.info.name) 吗？"
    }

    private typealias Change = (id: String, agent: Agent, enabled: Bool)

    private func copyChanges(_ from: Agent, _ to: Agent) -> [Change] {
        skills.compactMap { skill in
            guard skill.links[from] != .protected, skill.links[to] != .protected,
                  skill.links[from] != skill.links[to] else { return nil }
            return (skill.id, to, skill.links[from] == .linked)
        }
    }

    private func row(_ skill: Skill) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(skill.name).fontWeight(.medium).textSelection(.enabled)
                Text(skill.description).foregroundStyle(.secondary).lineLimit(2).help(skill.description)
                HStack {
                    if let source = skill.source { Text(source) }
                    if let date = skill.installed { Text(date, style: .date) }
                }.font(.caption).foregroundStyle(.tertiary)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 12)
            ForEach(Agent.allCases) { cell(skill, $0).frame(width: 110) }
            Menu {
                ForEach([true, false], id: \.self) { enabled in
                    let targets = Agent.allCases.filter { skill.links[$0] == (enabled ? .off : .linked) }
                    Button(enabled ? "在所有 Agent 中启用" : "在所有 Agent 中停用") {
                        change(targets.map { (skill.id, $0, enabled) })
                    }.disabled(targets.isEmpty)
                }
                Button("在访达中显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([book.paths.skills.root.appendingPathComponent(skill.id)])
                }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize().frame(width: 30)
                .help("更多操作").opacity(hovered == skill.id ? 1 : 0)
        }.contentShape(Rectangle()).onHover { inside in
            if inside { hovered = skill.id } else if hovered == skill.id { hovered = nil }
        }
    }

    @ViewBuilder private func cell(_ skill: Skill, _ agent: Agent) -> some View {
        if skill.links[agent] == .protected {
            Image(systemName: "lock").foregroundStyle(.secondary).help("非本应用管理的文件夹或链接，不会修改。")
        } else {
            let sources = skill.inherited(agent).map(\.info.name).joined(separator: "、")
            VStack(spacing: 2) {
                Toggle("\(skill.name) · \(agent.info.name)", isOn: Binding(
                    get: { skill.links[agent] == .linked },
                    set: { enabled in change([(skill.id, agent, enabled)]) }
                )).toggleStyle(.checkbox).labelsHidden()
                if !sources.isEmpty {
                    Text("自动共享").font(.caption2).foregroundStyle(.tertiary)
                }
            }.help(sources.isEmpty ? "为 \(agent.info.name) 启用或停用此 Skill" :
                    "已通过 \(sources) 自动共享。若要仅在 OpenCode 中禁用，需在 opencode.json 的 permissions 中添加 deny 规则。")
        }
    }

    private func scan() {
        do { (skills, readOnly, issues) = try book.paths.skills.scan() }
        catch {
            skills = []
            readOnly = []
            issues = []
            message = error.localizedDescription
        }
    }

    private func change(_ changes: [Change]) {
        let library = book.paths.skills
        var failures = [String]()
        for (id, agent, enabled) in changes {
            do {
                try library.set(enabled, skill: id, agent: agent)
                if let index = skills.firstIndex(where: { $0.id == id }) {
                    skills[index].links[agent] = enabled ? .linked : .off
                }
            } catch { failures.append("\(id) · \(agent.info.name) · \(error.localizedDescription)") }
        }
        message = failures.isEmpty ? nil : "以下项目未完成：\n" + failures.joined(separator: "\n")
    }
}

struct Preferences: View {
    let book: Notebook
    @State private var paths: Paths
    @State private var message: String?
    @State private var login = SMAppService.mainApp.status
    @AppStorage("ignoreBrowser") private var ignoreBrowser = false

    init(book: Notebook) {
        self.book = book
        _paths = State(initialValue: book.paths)
    }

    var body: some View {
        Form {
            Section {
                Toggle("登录时打开", isOn: Binding(get: { login == .enabled || login == .requiresApproval }, set: setLogin))
                if login == .requiresApproval {
                    Button("在系统设置中允许登录项…") { SMAppService.openSystemSettingsLoginItems() }
                }
            }
            Section("速记（⌥⌘N）") {
                Toggle("自动获取当前网页的标题和链接", isOn: Binding(get: { !ignoreBrowser }, set: { ignoreBrowser = !$0 }))
                HStack {
                    Text("开启“辅助功能”权限后，速记时可自动附带选中的文字。")
                    Spacer()
                    Button("打开系统设置…") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }
                }
                HStack {
                    Text("队列名称和默认处理时间保存在 slots.json 中。").foregroundStyle(.secondary)
                    Spacer()
                    Button("编辑投递队列配置…") {
                        book.loadSlots()
                        if !NSWorkspace.shared.open(Paths.config) {
                            message = book.slots.isEmpty ? book.message : "无法打开“slots.json”。"
                        }
                    }
                }
            }
            Section("文件夹位置") {
                folder("知识库文件夹", $paths.vault)
                folder("Skills 源文件夹", $paths.library)
                ForEach(Agent.allCases) { agent in
                    folder(agent.info.name, Binding(get: { paths.agents[agent] ?? "" }, set: { paths.agents[agent] = $0 }))
                }
                HStack {
                    Text("更改文件夹位置不会移动现有文件。").foregroundStyle(.secondary)
                    Spacer()
                    Button("恢复默认") { paths = Paths() }
                    Button("存储") {
                        do { try book.apply(paths); paths = book.paths; message = nil }
                        catch { message = error.localizedDescription }
                    }.disabled(paths == book.paths || book.writing != nil)
                }
            }
            if let message { Text(message).foregroundStyle(.red) }
        }.formStyle(.grouped).frame(width: 600, height: 600)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                login = SMAppService.mainApp.status
            }
    }

    private func folder(_ label: String, _ value: Binding<String>) -> some View {
        LabeledContent(label) {
            TextField(label, text: value).labelsHidden().truncationMode(.middle)
            Button("选择…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.directoryURL = Paths.url(value.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines))
                if panel.runModal() == .OK, let url = panel.url { value.wrappedValue = url.path }
            }
        }
    }

    private func setLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled { try service.register() } else { try service.unregister() }
            message = nil
        } catch { message = error.localizedDescription }
        login = service.status
    }
}
