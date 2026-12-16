import ClewlineCore
import SwiftUI

struct Management: View {
    let book: Notebook
    @State private var paths: Paths
    @State private var settings = false
    @State private var search = ""
    @State private var skills = [Skill]()
    @State private var readOnly = [String]()
    @State private var message: String?
    @State private var copying: (Agent, Agent)?
    @State private var showReadOnly = false
    @AppStorage("ignoreBrowser") private var ignoreBrowser = false

    init(book: Notebook) {
        self.book = book
        _paths = State(initialValue: book.paths)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("管理", selection: $settings) {
                    Text("Skills").tag(false)
                    Text("设置").tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                if !settings {
                    TextField("搜索名称、描述或仓库", text: $search).textFieldStyle(.roundedBorder).frame(width: 242)
                    Button(action: scan) { Image(systemName: "arrow.clockwise") }.help("刷新")
                    copyMenu
                }
            }.padding(16)
            Divider()
            if settings { preferences } else { matrix }
            if let message {
                HStack {
                    Text(message).textSelection(.enabled).foregroundStyle(.red)
                    Spacer()
                    Button("关闭") { self.message = nil }
                }.padding()
            }
        }
        .frame(minWidth: 840, minHeight: 520)
        .onAppear(perform: scan)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if (note.object as? NSWindow)?.identifier?.rawValue == "management" { scan() }
        }
        .alert("复制直接链接？", isPresented: Binding(get: { copying != nil }, set: { if !$0 { copying = nil } }),
               presenting: copying) { pair in
            Button("取消", role: .cancel) {}
            Button("复制", role: .destructive) {
                change {
                    for skill in skills where skill.links[pair.0] != .protected && skill.links[pair.1] != .protected {
                        let enabled = skill.links[pair.0] == .linked
                        if enabled != (skill.links[pair.1] == .linked) {
                            try book.paths.skills.set(enabled, skill: skill.id, agent: pair.1)
                        }
                    }
                }
            }
        } message: { pair in
            Text("用 \(pair.0.info.name) 的直接链接替换 \(pair.1.info.name) 的配置，包括移除多余链接。跳过只读项。")
        }
    }

    private var copyMenu: some View {
        Menu("复制配置") {
            ForEach(Agent.allCases) { from in
                Menu("从 \(from.info.name) 复制到") {
                    ForEach(Agent.allCases.filter { $0 != from }) { to in
                        Button(to.info.name) { copying = (from, to) }
                    }
                }
            }
        }.fixedSize()
    }

    private var matrix: some View {
        let filtered = skills.filter { skill in
            search.isEmpty || [skill.name, skill.id, skill.description, skill.source ?? ""].contains {
                $0.localizedCaseInsensitiveContains(search)
            }
        }
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("\(filtered.count) 个 Skill").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                ForEach(Agent.allCases) { agent in
                    VStack(spacing: 5) {
                        if let file = Bundle.main.url(forResource: agent.info.icon, withExtension: "svg", subdirectory: "AgentIcons"),
                           let icon = NSImage(contentsOf: file) {
                            Image(nsImage: icon).renderingMode(agent.info.icon.hasSuffix("template") ? .template : .original)
                                .resizable().scaledToFit().frame(width: 18, height: 18)
                        }
                        Text(agent.info.name).font(.caption.weight(.medium))
                    }.frame(width: 94).help(book.paths.agents[agent] ?? "")
                }
                Spacer().frame(width: 32)
            }.padding(.horizontal, 20).padding(.vertical, 10)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(filtered) { skill in
                        HStack(spacing: 0) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(skill.name).font(.headline).textSelection(.enabled)
                                Text(skill.description).foregroundStyle(.secondary).lineLimit(2).help(skill.description)
                                HStack {
                                    if let source = skill.source { Text(source) }
                                    if let date = skill.installed { Text(date, style: .date) }
                                }.font(.caption).foregroundStyle(.tertiary)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 12)
                            ForEach(Agent.allCases) { cell(skill, $0).frame(width: 94) }
                            Menu {
                                Button("接入全部 Agent") {
                                    change {
                                        for agent in Agent.allCases where skill.links[agent] == .off {
                                            try book.paths.skills.set(true, skill: skill.id, agent: agent)
                                        }
                                    }
                                }
                                Button("在访达中显示") {
                                    NSWorkspace.shared.activateFileViewerSelecting([book.paths.skills.root.appendingPathComponent(skill.id)])
                                }
                            } label: { Image(systemName: "ellipsis.circle") }
                                .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize().frame(width: 32)
                        }.padding(.vertical, 11)
                        Divider()
                    }
                    if filtered.isEmpty {
                        ContentUnavailableView(search.isEmpty ? "未找到 Skills，请检查正本目录" : "没有匹配的 Skill",
                                               systemImage: "folder")
                    }
                }.padding(.horizontal, 20)
            }.background(.background)
            Divider()
            HStack {
                Text("开关只管理直接链接。OpenCode 也能从 Codex 和 Claude Code 的目录读取。")
                Spacer()
                Button("只读项 (\(readOnly.count))") { showReadOnly.toggle() }
                    .popover(isPresented: $showReadOnly) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(readOnly, id: \.self) { Text($0).textSelection(.enabled) }
                            }.padding()
                        }.frame(width: 460, height: 200)
                    }.disabled(readOnly.isEmpty)
            }.padding(12).foregroundStyle(.secondary).font(.callout)
        }
    }

    @ViewBuilder private func cell(_ skill: Skill, _ agent: Agent) -> some View {
        if skill.links[agent] == .protected {
            Image(systemName: "lock").foregroundStyle(.secondary).help("真实目录或其他链接，仅读取")
        } else {
            let sources = skill.inherited(agent).map(\.info.name).joined(separator: "、")
            Toggle("\(skill.name) · \(agent.info.name)", isOn: Binding(
                get: { skill.links[agent] == .linked },
                set: { enabled in change { try book.paths.skills.set(enabled, skill: skill.id, agent: agent) } }
            )).toggleStyle(.switch).controlSize(.small).labelsHidden()
                .overlay(alignment: .bottom) {
                    if !sources.isEmpty {
                        Text("兼容读取").font(.caption2).foregroundStyle(.secondary).fixedSize().offset(y: 17)
                    }
                }.help(sources.isEmpty ? "管理直接链接" : "也可从 \(sources) 读取。单独禁用需在 OpenCode 的 permissions 中设置 deny。")
        }
    }

    private var preferences: some View {
        Form {
            Section("速记 · ⌥⌘N") {
                Toggle("读取当前浏览器的网址和标题", isOn: Binding(get: { !ignoreBrowser }, set: { ignoreBrowser = !$0 }))
                HStack {
                    Text("授权辅助功能后，可自动附上选中文字。")
                    Spacer()
                    Button("打开辅助功能设置") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }
                }
                Button("在访达中显示 slots.json") {
                    book.loadSlots()
                    NSWorkspace.shared.activateFileViewerSelecting([Paths.config])
                }
            }
            Section("目录") {
                TextField("Vault 根目录", text: $paths.vault)
                TextField("Skills 正本", text: $paths.library)
                ForEach(Agent.allCases) { agent in
                    TextField(agent.info.name, text: Binding(get: { paths.agents[agent] ?? "" }, set: { paths.agents[agent] = $0 }))
                }
                HStack {
                    Text("切换目录不会迁移文件。").foregroundStyle(.secondary)
                    Spacer()
                    Button("恢复默认") { paths = Paths() }
                    Button("应用") {
                        do { try book.apply(paths); scan() }
                        catch { message = error.localizedDescription }
                    }.disabled(paths == book.paths)
                }
            }
        }.formStyle(.grouped)
    }

    private func scan() {
        do {
            (skills, readOnly) = try book.paths.skills.scan()
            message = nil
        } catch {
            skills = []
            message = error.localizedDescription
        }
    }

    private func change(_ action: () throws -> Void) {
        do { try action(); scan() }
        catch { scan(); message = error.localizedDescription }
    }
}
