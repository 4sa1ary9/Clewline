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
    package let links: [Agent: LinkState]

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

    private struct Lock: Decodable {
        struct Entry: Decodable { let source: String?; let installedAt: String? }
        let skills: [String: Entry]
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

    package func scan() throws -> (skills: [Skill], readOnly: [String]) {
        let lock = root.appendingPathComponent(".skill-lock.json")
        let metadata = files.fileExists(atPath: lock.path) ?
            try JSONDecoder().decode(Lock.self, from: Data(contentsOf: lock)).skills : [:]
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
            let markdown = try String(contentsOf: file, encoding: .utf8)
            let header = try? Frontmatter(markdown)
            var states = [Agent: LinkState]()
            for agent in Agent.allCases {
                if let link = links[agent]?[id] {
                    states[agent] = try state(link, target: folder)
                    if states[agent] == .linked { links[agent]?[id] = nil }
                } else { states[agent] = .off }
            }
            skills.append(Skill(id: id, name: header?["name"] ?? id, description: header?["description"] ?? "缺少描述",
                                source: metadata[id]?.source, installed: parseDate(metadata[id]?.installedAt), links: states))
        }
        for (agent, paths) in links {
            readOnly += paths.values.map { "\(agent.info.name) · \($0.path)" }
        }
        return (skills.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }, readOnly.sorted())
    }

    package func set(_ enabled: Bool, skill id: String, agent: Agent) throws {
        guard let directory = directories[agent], !id.isEmpty, !id.hasPrefix("."), !id.contains("/") else {
            throw ClewlineError("无效的 Skill 或 Agent 目录。")
        }
        let library = root.resolvingSymlinksInPath().path
        let path = directory.resolvingSymlinksInPath().path
        let target = root.appendingPathComponent(id)
        guard path != library, !path.hasPrefix(library + "/"),
              try target.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
              files.fileExists(atPath: target.appendingPathComponent("SKILL.md").path) else {
            throw ClewlineError("请检查 Skills 正本和 Agent 目录，不能修改正本。")
        }
        let link = directory.appendingPathComponent(id)
        if enabled {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            try files.createSymbolicLink(at: link, withDestinationURL: target)
        } else {
            guard try state(link, target: target) == .linked else {
                throw ClewlineError("\(id) 不是指向该 Skill 正本的软链接，已保留。")
            }
            guard unlink(link.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
    }
}
