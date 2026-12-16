import Foundation

private let reviewFormat = Date.ISO8601FormatStyle(timeZone: .current).year().month().day()

package struct Draft: Sendable, Codable {
    private enum CodingKeys: CodingKey {
        case text, type, options, conclusion, reason, review, images
    }
    package var images = [Data]()
    package var text = ""
    package var type = ""
    package var source = ""
    package var url = ""
    package var title = ""
    package var selection = ""
    package var options = ""
    package var conclusion = ""
    package var reason = ""
    package var review: Date?
    package var file: URL?
    package init() {}

    package var hasDecision: Bool {
        review != nil || [options, conclusion, reason].contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    package var hasInput: Bool {
        file != nil || !images.isEmpty || hasDecision || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    package var hasContent: Bool {
        hasInput || !selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !url.isEmpty
    }

    package mutating func clearContext() {
        source = ""
        url = ""
        title = ""
        selection = ""
    }

    func markdown(created: Date, delivery: Delivery?, attachments: [String]) throws -> String {
        var fields = ["---", "created: " + timestamp(created)]
        for (key, value) in [("type", type), ("source", source), ("url", url), ("title", title)] where !value.isEmpty {
            fields.append(key + ": " + (try Frontmatter.quoted(value)))
        }
        if hasDecision {
            for (key, value) in [("options", options), ("conclusion", conclusion), ("reason", reason)] where !value.isEmpty {
                fields.append(key + ": " + (try Frontmatter.quoted(value)))
            }
            if let review { fields.append("review_at: " + review.formatted(reviewFormat)) }
        }
        fields += try Frontmatter.deliveryLines(delivery)
        var parts = [text]
        if !selection.isEmpty { parts.append("> " + selection.replacingOccurrences(of: "\n", with: "\n> ")) }
        for attachment in attachments { parts.append("![[\(attachment)]]") }
        return (fields + ["---", parts.filter { !$0.isEmpty }.joined(separator: "\n\n")]).joined(separator: "\n") + "\n"
    }
}

package struct Record: Identifiable, Sendable {
    package enum State: Sendable { case saved, pending, processed, failed }
    package let id: URL
    package let created: Date
    package let title: String
    package let type: String?
    package let review: Date?
    package let slot: String?
    package let processAt: Date?
    package let result: String?
    package let error: String?
    package let state: State

    init(file: URL, header: Frontmatter) throws {
        guard let created = parseDate(header["created"]) else { throw ClewlineError("记录文件缺少有效的创建时间。") }
        self.created = created
        id = file
        type = header["type"]
        let reviewAt = header["review_at"]
        review = parseDate(reviewAt) ?? reviewAt.flatMap { try? reviewFormat.parse($0) }
        title = Self.displayTitle(header, file: file)
        slot = header["slot"]
        processAt = parseDate(header["process_at"])
        result = header["result"]
        error = header["error"]
        if header["processed_at"] != nil { state = error == nil ? .processed : .failed }
        else { state = slot == nil ? .saved : .pending }
    }

    private static func displayTitle(_ header: Frontmatter, file: URL) -> String {
        if let conclusion = header["conclusion"] { return conclusion }
        var quote: String?
        var attachment: String?
        for raw in header.body.lazy.split(whereSeparator: \.isNewline) {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix(">") {
                let text = line.dropFirst().trimmingCharacters(in: .whitespaces)
                if quote == nil, !text.isEmpty {
                    quote = text.firstMatch(of: /^.*?(?:[。！？!?]|\.(?=\s|$))/).map { String($0.output) } ?? text
                }
            } else if line.hasPrefix("![["), line.hasSuffix("]]") {
                attachment = attachment ?? line.dropFirst(3).dropLast(2).split(separator: "/").last.map(String.init)
            } else {
                return line
            }
        }
        if let label = quote ?? header["title"] ?? attachment ?? header["url"] { return label }
        let stem = file.deletingPathExtension().lastPathComponent
        guard let match = stem.prefixMatch(of: /^[0-9]{8}-[0-9]{6}-(.+)/) else { return stem }
        return match.1.replacingOccurrences(of: "-", with: " ")
    }

    package func resultFile(in vault: URL) throws -> URL {
        guard var path = result, !path.isEmpty else { throw ClewlineError("尚未生成对应的笔记路径。") }
        if path.hasPrefix("[["), path.hasSuffix("]]") { path = String(path.dropFirst(2).dropLast(2)) }
        path = String(path.prefix { $0 != "|" && $0 != "#" })
        guard !path.isEmpty, !path.hasPrefix("/"), !path.components(separatedBy: "/").contains("..")
        else { throw ClewlineError("结果笔记必须位于知识库文件夹内。") }
        if !path.lowercased().hasSuffix(".md") { path += ".md" }
        let file = vault.appendingPathComponent(path).resolvingSymlinksInPath()
        guard file.path.hasPrefix(vault.resolvingSymlinksInPath().path + "/"), file.pathExtension.lowercased() == "md",
              (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        else { throw ClewlineError("找不到对应的结果笔记，可能已被移动或删除。") }
        return file
    }
}

package struct RecordStore: Sendable {
    package let vault: URL
    package var root: URL { vault.appendingPathComponent("records") }
    package init(vault: URL) { self.vault = vault.standardizedFileURL }
    private var files: FileManager { .default }

    private func month(_ date: Date) -> URL {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
        return root.appendingPathComponent(String(format: "%04d/%02d", parts.year!, parts.month!))
    }

    private func check(_ path: URL) throws {
        let base = vault.resolvingSymlinksInPath().appendingPathComponent("records").path
        guard root.resolvingSymlinksInPath().path == base,
              path.resolvingSymlinksInPath().path.hasPrefix(base + "/") else {
            throw ClewlineError("目标路径超出了记录文件夹范围。")
        }
    }

    @discardableResult
    package func save(_ draft: Draft, delivery: Delivery? = nil, now: Date = .now) throws -> URL {
        guard draft.hasContent else { throw ClewlineError("请先输入内容。") }
        let folder = month(now)
        try check(folder)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let preview = [draft.conclusion, draft.text, draft.selection, draft.title, draft.url]
            .first { !$0.isEmpty } ?? ""
        let slug = preview.prefix(80).split { !$0.isLetter && !$0.isNumber }.joined(separator: "-").prefix(30)
        let name = formatter.string(from: now) + "-" + (slug.isEmpty ? "note" : String(slug))
        var base = folder.appendingPathComponent(name)
        var suffix = 1
        while files.fileExists(atPath: base.path) || files.fileExists(atPath: base.appendingPathExtension("md").path) {
            suffix += 1
            base = folder.appendingPathComponent("\(name)-\(suffix)")
        }
        let file = base.appendingPathExtension("md")
        let images = draft.images.indices.map { "截图-\($0 + 1).png" }
        let names = [draft.file?.lastPathComponent].compactMap { $0 } + images
        let markdown = try draft.markdown(created: now, delivery: delivery,
                                          attachments: names.map { base.lastPathComponent + "/" + $0 })
        if let source = draft.file {
            guard try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw ClewlineError("暂不支持拖入文件夹，请拖入单个文件。")
            }
        }
        if !names.isEmpty {
            try files.createDirectory(at: base, withIntermediateDirectories: false)
        }
        do {
            if let source = draft.file {
                try files.copyItem(at: source, to: base.appendingPathComponent(source.lastPathComponent))
            }
            for (name, data) in zip(images, draft.images) {
                try data.write(to: base.appendingPathComponent(name), options: .withoutOverwriting)
            }
            try Data(markdown.utf8).write(to: file, options: .withoutOverwriting)
        } catch {
            if !names.isEmpty { try files.removeItem(at: base) }
            throw error
        }
        return file
    }

    package func update(_ file: URL, delivery: Delivery?, retry: Bool = false) throws {
        try check(file)
        var header = try Frontmatter(String(contentsOf: file, encoding: .utf8))
        let markdown = try header.schedule(delivery, retry: retry)
        try markdown.write(to: file, atomically: true, encoding: .utf8)
    }

    package func trash(_ file: URL) throws {
        try check(file)
        guard file.pathExtension.lowercased() == "md",
              try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { throw ClewlineError("只能移除 Markdown 格式的记录文件。") }
        try files.trashItem(at: file, resultingItemURL: nil)
    }

    package func recent(now: Date = .now) throws -> (records: [Record], issues: [String]) {
        var records = [Record]()
        var issues = [String]()
        let previous = Calendar(identifier: .gregorian).date(byAdding: .month, value: -1, to: now)!
        for folder in [month(now), month(previous)] where files.fileExists(atPath: folder.path) {
            try check(folder)
            let entries = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                        options: .skipsHiddenFiles)
            for file in entries where file.pathExtension.lowercased() == "md" {
                do {
                    guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
                    let header = try Frontmatter(String(contentsOf: file, encoding: .utf8))
                    records.append(try Record(file: file, header: header))
                } catch { issues.append("\(file.lastPathComponent) · \(error.localizedDescription)") }
            }
        }
        return (records.sorted { $0.created == $1.created ? $0.id.path > $1.id.path : $0.created > $1.created }, issues)
    }
}
