import Foundation

package struct Draft: Sendable {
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

    package var hasContent: Bool {
        let fields = [text, selection, url] + (type == "decision" ? [options, conclusion, reason] : [])
        return file != nil || fields.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    func markdown(created: Date, delivery: Delivery?, attachment: String?) throws -> String {
        var fields = ["---", "created: " + timestamp(created)]
        for (key, value) in [("type", type), ("source", source), ("url", url), ("title", title)] where !value.isEmpty {
            fields.append(key + ": " + (try Frontmatter.quoted(value)))
        }
        if type == "decision" {
            for (key, value) in [("options", options), ("conclusion", conclusion), ("reason", reason)] where !value.isEmpty {
                fields.append(key + ": " + (try Frontmatter.quoted(value)))
            }
            if let review { fields.append("review_at: " + timestamp(review)) }
        }
        fields += try Frontmatter.deliveryLines(delivery)
        var parts = [text]
        if !selection.isEmpty { parts.append("> " + selection.replacingOccurrences(of: "\n", with: "\n> ")) }
        if let attachment { parts.append("![[\(attachment)]]") }
        return (fields + ["---", parts.filter { !$0.isEmpty }.joined(separator: "\n\n")]).joined(separator: "\n") + "\n"
    }
}

package struct Record: Identifiable, Sendable {
    package enum State: Sendable { case saved, pending, processed, failed }
    package let id: URL
    package let created: Date
    package let title: String
    package let slot: String?
    package let processAt: Date?
    package let result: String?
    package let error: String?
    package let state: State

    init(file: URL, header: Frontmatter) throws {
        guard let created = parseDate(header["created"]) else { throw ClewlineError("缺少有效的 created 时间") }
        self.created = created
        id = file
        let slug = file.deletingPathExtension().lastPathComponent.dropFirst(16)
        title = header["title"] ?? header["conclusion"] ?? header["url"] ??
            (slug.isEmpty ? file.lastPathComponent : slug.replacingOccurrences(of: "-", with: " "))
        slot = header["slot"]
        processAt = parseDate(header["process_at"])
        result = header["result"]
        error = header["error"]
        if header["processed_at"] != nil { state = error == nil ? .processed : .failed }
        else { state = slot == nil ? .saved : .pending }
    }

    package func resultFile(in vault: URL) throws -> URL {
        guard var path = result, !path.isEmpty else { throw ClewlineError("Facet 尚未写入结果路径。") }
        if path.hasPrefix("[["), path.hasSuffix("]]") { path = String(path.dropFirst(2).dropLast(2)) }
        path = String(path.prefix { $0 != "|" && $0 != "#" })
        guard !path.isEmpty, !path.hasPrefix("/"), !path.components(separatedBy: "/").contains("..")
        else { throw ClewlineError("结果路径必须位于 Vault 内。") }
        if !path.lowercased().hasSuffix(".md") { path += ".md" }
        let file = vault.appendingPathComponent(path).resolvingSymlinksInPath()
        guard file.path.hasPrefix(vault.resolvingSymlinksInPath().path + "/"), file.pathExtension.lowercased() == "md",
              try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { throw ClewlineError("找不到 Vault 内的结果笔记。") }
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
            throw ClewlineError("路径超出 records 目录。")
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
        let preview = [draft.title, draft.text, draft.conclusion, draft.selection, draft.url]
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
        let attachment = draft.file.map { base.lastPathComponent + "/" + $0.lastPathComponent }
        let markdown = try draft.markdown(created: now, delivery: delivery, attachment: attachment)
        if let source = draft.file {
            guard try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw ClewlineError("仅支持拖入普通文件。")
            }
            try files.createDirectory(at: base, withIntermediateDirectories: false)
        }
        do {
            if let source = draft.file {
                try files.copyItem(at: source, to: base.appendingPathComponent(source.lastPathComponent))
            }
            try Data(markdown.utf8).write(to: file, options: .withoutOverwriting)
        } catch {
            if attachment != nil { try files.removeItem(at: base) }
            throw error
        }
        return file
    }

    package func update(_ file: URL, delivery: Delivery?) throws {
        try check(file)
        var header = try Frontmatter(String(contentsOf: file, encoding: .utf8))
        let markdown = try header.schedule(delivery)
        try markdown.write(to: file, atomically: true, encoding: .utf8)
    }

    package func trash(_ file: URL) throws {
        try check(file)
        guard file.pathExtension.lowercased() == "md",
              try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { throw ClewlineError("只能删除 Markdown 记录。") }
        try files.trashItem(at: file, resultingItemURL: nil)
    }

    private func read(_ file: URL) throws -> Record {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var data = Data()
        while let chunk = try handle.read(upToCount: 4096), !chunk.isEmpty {
            data.append(chunk)
            guard data.starts(with: "---".utf8) else { break }
            let delimiter = Data((data.starts(with: "---\r".utf8) ? "\r\n---\r\n" : "\n---\n").utf8)
            let offset = max(0, data.count - chunk.count - delimiter.count)
            if let end = data.range(of: delimiter, in: offset..<data.count) {
                let markdown = String(decoding: data[..<end.upperBound], as: UTF8.self)
                return try Record(file: file, header: Frontmatter(markdown))
            }
        }
        throw ClewlineError("缺少 frontmatter")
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
                    records.append(try read(file))
                } catch { issues.append("\(file.lastPathComponent) · \(error.localizedDescription)") }
            }
        }
        return (records.sorted { $0.created == $1.created ? $0.id.path > $1.id.path : $0.created > $1.created }, issues)
    }
}
