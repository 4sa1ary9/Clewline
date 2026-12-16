import Foundation

package enum Agent: String, CaseIterable, Sendable, Identifiable {
    case claude, codex, antigravity, opencode
    package var id: String { rawValue }
    package var info: (name: String, icon: String, path: String, reads: [Agent]) {
        switch self {
        case .claude: ("Claude Code", "claude", "~/.claude/skills", [])
        case .codex: ("Codex", "codex", "~/.agents/skills", [])
        case .antigravity: ("Antigravity", "agy-template", "~/.gemini/config/skills", [])
        case .opencode: ("OpenCode", "opencode-template", "~/.config/opencode/skills", [.codex, .claude])
        }
    }
}

package enum LinkState: Equatable, Sendable {
    case off, linked, protected
}

package struct Skill: Identifiable, Sendable {
    package let id: String
    package let name: String
    package let description: String
    package let source: String?
    package let installed: Date?
    package var links: [Agent: LinkState]

    package func inherited(_ agent: Agent) -> [Agent] {
        agent.info.reads.filter { links[$0] == .linked }
    }
}

package struct SkillLibrary: Sendable {
    package let root: URL
    package let directories: [Agent: URL]
    package let codexLegacy: URL?

    package init(root: URL, directories: [Agent: URL], codexLegacy: URL? = nil) {
        self.root = root
        self.directories = directories
        self.codexLegacy = codexLegacy
    }

    private var files: FileManager { .default }

    private func entries(_ folder: URL) throws -> [URL] {
        guard files.fileExists(atPath: folder.path) else { return [] }
        return try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            .filter { $0.lastPathComponent != ".DS_Store" }
    }

    private func state(_ link: URL, target: URL) throws -> LinkState {
        let attributes = try files.attributesOfItem(atPath: link.path)
        guard attributes[.type] as? FileAttributeType == .typeSymbolicLink,
              link.resolvingSymlinksInPath().path == target.resolvingSymlinksInPath().path
        else { return .protected }
        return .linked
    }

    package func scan() throws -> (skills: [Skill], readOnly: [String], issues: [String]) {
        let lock = root.appendingPathComponent(".skill-lock.json")
        var issues = [String]()
        var metadata = [String: Any]()
        if files.fileExists(atPath: lock.path) {
            do {
                let json = try JSONSerialization.jsonObject(with: Data(contentsOf: lock)) as? [String: Any]
                guard let items = json?["skills"] as? [String: Any] else { throw ClewlineError("来源信息格式无效。") }
                metadata = items
            } catch { issues.append(".skill-lock.json · \(error.localizedDescription)") }
        }
        var skills = [Skill]()
        var readOnly = [String]()
        var links = [Agent: [String: URL]]()
        for (agent, directory) in directories {
            links[agent] = Dictionary(uniqueKeysWithValues: try entries(directory).map { ($0.lastPathComponent, $0) })
        }
        if let codexLegacy {
            readOnly += try entries(codexLegacy).map { "Codex · \($0.path)" }
        }
        for folder in try entries(root) where !folder.lastPathComponent.hasPrefix(".") {
            let id = folder.lastPathComponent
            let file = folder.appendingPathComponent("SKILL.md")
            guard files.fileExists(atPath: file.path),
                  try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { continue }
            let header: Frontmatter?
            do { header = try Frontmatter(String(contentsOf: file, encoding: .utf8)) }
            catch {
                issues.append("\(id)/SKILL.md · \(error.localizedDescription)")
                header = nil
            }
            let entry = metadata[id] as? [String: Any]
            var states = [Agent: LinkState]()
            for agent in Agent.allCases {
                if let link = links[agent]?[id] {
                    states[agent] = try state(link, target: folder)
                    if states[agent] == .linked { links[agent]?[id] = nil }
                } else { states[agent] = .off }
            }
            skills.append(Skill(id: id, name: header?["name"] ?? id, description: header?["description"] ?? "暂无简介",
                                source: entry?["source"] as? String,
                                installed: parseDate(entry?["installedAt"] as? String), links: states))
        }
        for (agent, paths) in links {
            readOnly += paths.values.map { "\(agent.info.name) · \($0.path)" }
        }
        return (skills.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }, readOnly.sorted(), issues)
    }

    package func set(_ enabled: Bool, skill id: String, agent: Agent) throws {
        guard let directory = directories[agent], !id.isEmpty, !id.hasPrefix("."), !id.contains("/") else {
            throw ClewlineError("Skill 名称或 Agent 文件夹路径无效。")
        }
        let library = root.resolvingSymlinksInPath().path
        let path = directory.resolvingSymlinksInPath().path
        let target = root.appendingPathComponent(id)
        guard path != library, !path.hasPrefix(library + "/"),
              try target.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
              files.fileExists(atPath: target.appendingPathComponent("SKILL.md").path) else {
            throw ClewlineError("Agent 文件夹不能与 Skills 源文件夹重叠，请检查设置。")
        }
        let link = directory.appendingPathComponent(id)
        if enabled {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            try files.createSymbolicLink(at: link, withDestinationURL: target)
        } else {
            guard try state(link, target: target) == .linked else {
                throw ClewlineError("“\(id)”不是由 Clewline 管理的项目，已保留原样。")
            }
            guard unlink(link.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
    }
}
