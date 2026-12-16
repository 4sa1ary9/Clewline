import Foundation
import Testing
@testable import ClewlineCore

private func temporary(_ run: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try run(folder)
}

private func fixture(_ filename: String) throws -> URL {
    try #require(Bundle.module.url(forResource: filename, withExtension: nil, subdirectory: "Fixtures"))
}

@Test func scheduleAcrossYear() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
    let early = try #require(parseDate("2026-12-31T19:30:00+08:00"))
    let late = early.addingTimeInterval(3600)
    #expect(Timing.tonight.date(now: early, custom: late, calendar: calendar) == early.addingTimeInterval(1800))
    #expect(Timing.tonight.date(now: late, custom: early, calendar: calendar) == late)
    #expect(Timing.tomorrow.date(now: late, custom: early, calendar: calendar) == parseDate("2027-01-01T09:00:00+08:00"))
    #expect(Timing.custom.date(now: late, custom: early) == early)
}

@Test func decisionRoundTrip() throws {
    try temporary { vault in
        let store = RecordStore(vault: vault)
        var draft = Draft()
        draft.type = "decision"
        draft.text = "保留原文\n---\n第二段"
        draft.selection = "引用\n文字"
        draft.reason = "方案 A: \"快\"\n# 成本低"
        let review = try #require(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 9)))
        draft.review = review
        let now = try #require(parseDate("2026-12-16T09:00:00+08:00"))
        let file = try store.save(draft, now: now)
        let second = try store.save(draft, now: now)
        #expect(file != second)
        #expect(file.path.contains("/records/2026/12/"))
        let header = try Frontmatter(String(contentsOf: file, encoding: .utf8))
        #expect(header["reason"] == draft.reason)
        #expect(header["slot"] == nil)
        #expect(header["review_at"] == "2027-01-01")
        #expect(try store.recent(now: now).records.first?.review == Calendar.current.startOfDay(for: review))
        #expect(header.body == draft.text + "\n\n> 引用\n> 文字\n")
        let january = try #require(parseDate("2027-01-15T09:00:00Z"))
        let records = try store.recent(now: january).records
        #expect(records.count == 2)
        #expect(records.first?.state == .saved)
        #expect(try store.recent(now: january.addingTimeInterval(32 * 86400)).records.isEmpty)
    }
}

@Test func facetWritebackAndWithdrawal() throws {
    try temporary { vault in
        let store = RecordStore(vault: vault)
        let month = vault.appendingPathComponent("records/2026/01")
        try FileManager.default.createDirectory(at: month, withIntermediateDirectories: true)
        let file = month.appendingPathComponent("record.md")
        try FileManager.default.copyItem(at: fixture("record.md"), to: file)
        let now = try #require(parseDate("2026-01-10T10:00:00Z"))
        func current() throws -> Record { try #require(store.recent(now: now).records.first) }
        #expect(try current().state == .pending)
        try store.update(file, delivery: nil)
        let withdrawn = try String(contentsOf: file, encoding: .utf8)
        #expect(!withdrawn.contains("slot:") && !withdrawn.contains("process_at:"))
        #expect(withdrawn.contains("extra: keep # 原样保留"))
        #expect(withdrawn.hasSuffix("第一行\n---\n正文\n"))
        try store.update(file, delivery: Delivery(slot: "later", date: now))
        #expect(try current().processAt == now)
        #expect(try current().slot == "later")
        let scheduled = try String(contentsOf: file, encoding: .utf8)
        func writeback(_ field: String) throws {
            let updated = scheduled.replacingOccurrences(of: "\n---\n第一行",
                with: "\nprocessed_at: 2026-01-11T00:00:00Z\n\(field)\n---\n第一行")
            try updated.write(to: file, atomically: true, encoding: .utf8)
        }
        let note = vault.appendingPathComponent("成果.md")
        try Data().write(to: note)
        try writeback("result: \"[[成果#标题]]\" # Facet 写回")
        #expect(try current().state == .processed)
        #expect(try current().resultFile(in: vault).path == note.resolvingSymlinksInPath().path)
        #expect(throws: ClewlineError.self) { try store.update(file, delivery: nil) }
        try writeback("result: \"[[../外部]]\"")
        #expect(throws: ClewlineError.self) { try current().resultFile(in: vault) }
        let retry = Delivery(slot: "knowledge", date: now.addingTimeInterval(600))
        #expect(throws: ClewlineError.self) { try store.update(file, delivery: retry, retry: true) }
        try writeback("error: |\n  处理失败\n  详情\nresult: 旧结果")
        #expect(try current().state == .failed)
        #expect(throws: ClewlineError.self) { try store.update(file, delivery: nil) }
        #expect(throws: ClewlineError.self) { try store.update(file, delivery: retry) }
        try store.update(file, delivery: retry, retry: true)
        let retried = try current()
        #expect(retried.state == .pending)
        #expect(retried.slot == retry.slot)
        #expect(retried.processAt == retry.date)
        #expect(retried.error == nil && retried.result == nil)
        let content = try String(contentsOf: file, encoding: .utf8)
        #expect(!content.contains("processed_at:") && !content.contains("详情"))
        #expect(content.contains("extra: keep # 原样保留"))
        #expect(throws: ClewlineError.self) { try store.update(file, delivery: retry, retry: true) }
    }
}

@Test func vaultBoundaryAndUnreadableRecord() throws {
    try temporary { home in
        let vault = home.appendingPathComponent("Vault")
        let outside = home.appendingPathComponent("external")
        let store = RecordStore(vault: vault)
        let files = FileManager.default
        try files.createDirectory(at: vault, withIntermediateDirectories: true)
        try files.createDirectory(at: outside, withIntermediateDirectories: true)
        try files.createSymbolicLink(at: store.root, withDestinationURL: outside)
        var draft = Draft()
        draft.text = "不能写出记录库"
        #expect(throws: ClewlineError.self) { try store.save(draft) }
        #expect(try files.contentsOfDirectory(atPath: outside.path).isEmpty)
        try files.removeItem(at: store.root)
        let file = try store.save(draft)
        let broken = file.deletingLastPathComponent().appendingPathComponent("broken.md")
        try Data("没有 frontmatter".utf8).write(to: broken)
        let result = try store.recent()
        #expect(result.records.count == 1)
        #expect(result.issues.first?.contains("broken.md") == true)
    }
}

@Test func attachmentAndSlotConfiguration() throws {
    try temporary { vault in
        let config = vault.appendingPathComponent("config/slots.json")
        let slots = try Slot.load(config)
        #expect(slots.last?.defaultTime == .tonight)
        let store = RecordStore(vault: vault)
        var draft = Draft()
        draft.file = try fixture("record.md")
        draft.type = "file"
        let file = try store.save(draft, delivery: Delivery(slot: "knowledge", date: .now))
        let copy = file.deletingPathExtension().appendingPathComponent("record.md")
        #expect(try Data(contentsOf: copy) == Data(contentsOf: fixture("record.md")))
        #expect(try String(contentsOf: file, encoding: .utf8).contains("![[\(file.deletingPathExtension().lastPathComponent)/record.md]]"))
    }
}

@Test func linkDeliveryPreservesQuotedScalarsAndLineEndings() throws {
    try temporary { vault in
        let store = RecordStore(vault: vault)
        var draft = Draft()
        draft.type = "link"
        draft.source = "Safari"
        draft.title = "Swift: \"标题\" #1"
        draft.url = "https://example.org/doc?q=1#section"
        draft.text = draft.url
        let file = try store.save(draft, delivery: Delivery(slot: "knowledge", date: .now))
        let original = try String(contentsOf: file, encoding: .utf8)
        let header = try Frontmatter(original)
        #expect(header["url"] == draft.url)
        #expect(header["title"] == draft.title)
        #expect(header["source"] == "Safari")
        #expect(header["slot"] == "knowledge")
        #expect(parseDate(header["process_at"]) != nil)
        try original.replacingOccurrences(of: "\n", with: "\r\n").write(to: file, atomically: true, encoding: .utf8)
        try store.update(file, delivery: nil)
        let updated = try String(contentsOf: file, encoding: .utf8)
        #expect(updated.hasSuffix("---\r\n" + draft.text + "\r\n"))
        #expect(try store.recent().records.first?.title == draft.text)
    }
}

@Test func managedLinksAndCompatibility() throws {
    try temporary { home in
        let files = FileManager.default
        let root = home.appendingPathComponent(".skills")
        let target = root.appendingPathComponent("note")
        try files.createDirectory(at: target, withIntermediateDirectories: true)
        try files.copyItem(at: fixture("SKILL.md"), to: target.appendingPathComponent("SKILL.md"))
        try files.copyItem(at: fixture("lock.json"), to: root.appendingPathComponent(".skill-lock.json"))
        let dirs = Dictionary(uniqueKeysWithValues: Agent.allCases.map { ($0, home.appendingPathComponent($0.rawValue)) })
        let library = SkillLibrary(root: root, directories: dirs)
        func skill() throws -> Skill { try #require(library.scan().skills.first) }
        let original = try skill()
        #expect(original.name == "Quick Note")
        #expect(original.description == "One click: send to Facet.")
        #expect(original.source == "example/tools")
        #expect(original.installed != nil)
        try library.set(true, skill: "note", agent: .codex)
        #expect(try skill().links[.codex] == .linked)
        #expect(try skill().links[.claude] == .off)
        #expect(try skill().links[.opencode] == .off)
        #expect(try skill().inherited(.opencode) == [.codex])
        try library.set(false, skill: "note", agent: .codex)
        let link = try #require(dirs[.codex]).appendingPathComponent("note")
        try files.createSymbolicLink(atPath: link.path, withDestinationPath: "../.skills/note")
        #expect(try skill().links[.codex] == .linked)
        try library.set(false, skill: "note", agent: .codex)
        try files.createDirectory(at: link, withIntermediateDirectories: false)
        #expect(try skill().links[.codex] == .protected)
        #expect(throws: ClewlineError.self) { try library.set(false, skill: "note", agent: .codex) }
        try files.removeItem(at: link)
        try files.createSymbolicLink(atPath: link.path, withDestinationPath: "../elsewhere")
        #expect(throws: ClewlineError.self) { try library.set(false, skill: "note", agent: .codex) }
        #expect(try files.destinationOfSymbolicLink(atPath: link.path) == "../elsewhere")
        let nested = SkillLibrary(root: root, directories: [.codex: target])
        #expect(throws: ClewlineError.self) { try nested.set(true, skill: "note", agent: .codex) }
        #expect(files.fileExists(atPath: target.appendingPathComponent("SKILL.md").path))
    }
}

@Test func recordTitlesAndLegacyReview() throws {
    let created = "2026-01-01T08:00:00+08:00"
    func read(_ body: String, fields: String = "", name: String = "my-awesome-article") throws -> Record {
        let header = try Frontmatter("---\ncreated: \(created)\n\(fields)---" + body)
        return try Record(file: URL(fileURLWithPath: "/\(name).md"), header: header)
    }
    let page = "title: 网页\n"
    #expect(try read("\n正文", fields: page + "conclusion: 决定\n").title == "决定")
    #expect(try read("\n\n 我的想法！\n第二行\n> 引用", fields: page).title == "我的想法！")
    #expect(try read("\n> 第一句。第二句", fields: page).title == "第一句。")
    #expect(try read("", fields: page).title == "网页")
    #expect(try Frontmatter("---\r\nname: no-newline\r\n---")["name"] == "no-newline")
    #expect(try Frontmatter("---\nkey: value\n---\n正文\n---").body == "正文\n---")
    #expect(try read("\n![[dir/报告.pdf]]").title == "报告.pdf")
    #expect(try read("").title == "my-awesome-article")
    #expect(try read("", name: "20261216-123456-my-note").title == "my note")
    #expect(try read("", fields: "review_at: \(created)\n").review == parseDate(created))
}

@Test func draftExcludesCaptureAndKeepsDecisionAndImages() throws {
    try temporary { vault in
        var draft = Draft()
        draft.source = "Safari"
        draft.url = "https://example.org"
        draft.title = "网页"
        #expect(draft.hasContent && !draft.hasInput)
        let store = RecordStore(vault: vault)
        let link = try store.save(draft)
        #expect(try Frontmatter(String(contentsOf: link, encoding: .utf8))["url"] == draft.url)
        draft.url = ""
        draft.selection = "引用"
        #expect(draft.hasContent && !draft.hasInput)
        let quote = try store.save(draft)
        #expect(try Frontmatter(String(contentsOf: quote, encoding: .utf8)).body == "> 引用\n")
        draft.url = "https://example.org"
        draft.conclusion = "保留"
        draft.type = "idea"
        #expect(draft.hasInput)
        draft.images = [Data([1, 2]), Data([3])]
        let restored = try PropertyListDecoder().decode(Draft.self, from: PropertyListEncoder().encode(draft))
        #expect(restored.source.isEmpty && restored.url.isEmpty && restored.title.isEmpty && restored.selection.isEmpty)
        let file = try store.save(restored)
        let snapshot = try store.recent()
        #expect(snapshot.issues.isEmpty)
        #expect(snapshot.records.count == 3)
        let saved = try #require(snapshot.records.first { $0.id.resolvingSymlinksInPath() == file.resolvingSymlinksInPath() })
        #expect(saved.title == draft.conclusion)
        for (index, data) in draft.images.enumerated() {
            let image = file.deletingPathExtension().appendingPathComponent("截图-\(index + 1).png")
            #expect(try Data(contentsOf: image) == data)
            #expect(try String(contentsOf: file, encoding: .utf8).contains("![[\(image.deletingLastPathComponent().lastPathComponent)/\(image.lastPathComponent)]]"))
        }
    }
}

@Test func skillScanIsolatesBrokenFiles() throws {
    try temporary { root in
        let library = SkillLibrary(root: root, directories: [:])
        for id in ["note", "broken"] {
            let folder = root.appendingPathComponent(id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let data = id == "note" ? try Data(contentsOf: fixture("SKILL.md")) : Data([0xff])
            try data.write(to: folder.appendingPathComponent("SKILL.md"))
        }
        let lock = root.appendingPathComponent(".skill-lock.json")
        try Data(#"{"skills":{"note":{"source":"example/tools"},"broken":1}}"#.utf8).write(to: lock)
        let partial = try library.scan()
        #expect(partial.skills.first { $0.name == "Quick Note" }?.source == "example/tools")
        #expect(partial.issues.count == 1)
        try Data("{".utf8).write(to: lock)
        let snapshot = try library.scan()
        #expect(snapshot.skills.map(\.name) == ["broken", "Quick Note"])
        #expect(snapshot.issues.count == 2)
    }
}
