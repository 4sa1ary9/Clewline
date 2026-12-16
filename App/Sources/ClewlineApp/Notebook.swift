import ClewlineCore
import CoreServices
import SwiftUI

struct Paths: Equatable {
    static let home = ProcessInfo.processInfo.environment["CLEWLINE_HOME"] ?? NSHomeDirectory()
    var vault = "~/Documents/Vault"
    var library = "~/.skills"
    var agents = Dictionary(uniqueKeysWithValues: Agent.allCases.map { ($0, $0.info.path) })

    static func url(_ path: String) -> URL {
        URL(fileURLWithPath: path.hasPrefix("~/") ? home + String(path.dropFirst()) : path).standardizedFileURL
    }

    static let config = url("~/Library/Application Support/Clewline/slots.json")
    var records: RecordStore { RecordStore(vault: Self.url(vault)) }
    var skills: SkillLibrary {
        SkillLibrary(root: Self.url(library), directories: agents.mapValues(Self.url),
                     codexLegacy: agents[.codex] == Agent.codex.info.path ? Self.url("~/.codex/skills") : nil)
    }

    static func load() -> Paths {
        var paths = Paths()
        guard ProcessInfo.processInfo.environment["CLEWLINE_HOME"] == nil else { return paths }
        let settings = UserDefaults.standard
        paths.vault = settings.string(forKey: "vault") ?? paths.vault
        paths.library = settings.string(forKey: "library") ?? paths.library
        for agent in Agent.allCases {
            paths.agents[agent] = settings.string(forKey: agent.id) ?? agent.info.path
        }
        return paths
    }

    mutating func save() throws {
        vault = vault.trimmingCharacters(in: .whitespacesAndNewlines)
        library = library.trimmingCharacters(in: .whitespacesAndNewlines)
        agents = agents.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard ([vault, library] + Array(agents.values)).allSatisfy({ $0.hasPrefix("~/") || $0.hasPrefix("/") }) else {
            throw ClewlineError("路径须以 ~/ 或 / 开头。")
        }
        let targets = ([library] + Array(agents.values)).map { Self.url($0).resolvingSymlinksInPath().path }
        guard Set(targets).count == targets.count else { throw ClewlineError("Skills 源文件夹与各 Agent 文件夹不能重复。") }
        guard ProcessInfo.processInfo.environment["CLEWLINE_HOME"] == nil else { return }
        let settings = UserDefaults.standard
        settings.set(vault, forKey: "vault")
        settings.set(library, forKey: "library")
        for agent in Agent.allCases { settings.set(agents[agent], forKey: agent.id) }
    }
}

enum Payload {
    case record(Record)
    case draft(Draft)
}

@MainActor @Observable
final class Notebook {
    var paths = Paths.load()
    var slots = Slot.defaults
    var records = [Record]()
    var filter: String?
    var payload: Payload?
    var menuChoice = DeliveryChoice(slot: Slot.defaults[0])
    var issues = [String]()
    var message: String?
    var hotKeyError: String?
    var quick = Draft()
    var quickError: String?
    var quickChoice: DeliveryChoice?
    var capture: Task<Void, Never>?
    var writing: Task<Void, Never>?
    var savingQuick = false
    var canSave: Bool { writing == nil && (quick.hasContent || capture != nil) }
    var saved: () -> Void = {}
    var showSettings: () -> Void = {}
    var focus = 0
    var showQuick: () -> Void = {}
    var closeQuick: () -> Void = {}
    var showManagement: () -> Void = {}
    var closeMenu: () -> Void = {}
    @ObservationIgnored private var watcher: RecordWatcher?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    private static let draftFile = Paths.config.deletingLastPathComponent().appendingPathComponent("draft.plist")
    private var draftWrite: Task<Void, Error>?
    private var draftLoaded = false

    init() {
        if FileManager.default.fileExists(atPath: Self.draftFile.path) {
            do {
                quick = try PropertyListDecoder().decode(Draft.self, from: Data(contentsOf: Self.draftFile))
                draftLoaded = true
            } catch { quickError = "无法读取草稿。\(error.localizedDescription)" }
        }
    }

    func persistDraft() async throws {
        guard quick.hasInput || draftLoaded || draftWrite != nil else { return }
        let task = Task.detached { [previous = draftWrite, draft = quick, file = Self.draftFile] in
            _ = await previous?.result
            if draft.hasInput {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try PropertyListEncoder().encode(draft).write(to: file, options: .atomic)
            } else if FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.removeItem(at: file)
            }
        }
        draftWrite = task
        try await task.value
    }

    func removeContext() {
        capture?.cancel()
        capture = nil
        quick.clearContext()
    }

    func loadSlots() {
        do {
            slots = try Slot.load(Paths.config)
        } catch {
            slots = []
            message = "无法读取投递队列配置：" + error.localizedDescription
        }
    }

    func refresh() {
        refreshTask?.cancel()
        let store = paths.records
        refreshTask = Task { [self] in
            do {
                let snapshot = try await Task.detached { try store.recent() }.value
                guard !Task.isCancelled else { return }
                records = snapshot.records
                issues = snapshot.issues
                if watcher == nil, FileManager.default.fileExists(atPath: store.root.path) {
                    watcher = try RecordWatcher(path: store.root.path) { [weak self] in self?.refresh() }
                }
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }

    func apply(_ newPaths: Paths) throws {
        var newPaths = newPaths
        try newPaths.save()
        watcher = nil
        paths = newPaths
        records = []
        issues = []
        if case .record = payload { payload = nil }
        refresh()
    }

    func propose(_ payload: Payload, to slot: Slot) {
        message = nil
        let date: Date?
        if case .record(let record) = payload, record.state == .pending { date = record.processAt }
        else { date = nil }
        menuChoice = DeliveryChoice(slot: slot, date: date)
        self.payload = payload
    }

    func perform(_ action: @escaping @Sendable (RecordStore) throws -> Void) {
        guard writing == nil else { return }
        let store = paths.records
        writing = Task {
            defer { writing = nil }
            do {
                try await Task.detached { try action(store) }.value
                if payload != nil {
                    saved()
                    filter = nil
                }
                payload = nil
                message = nil
            } catch { message = error.localizedDescription }
            refresh()
        }
    }

    func deliver(_ delivery: Delivery) {
        guard let payload else { return }
        perform { store in
            switch payload {
            case .record(let record): try store.update(record.id, delivery: delivery, retry: record.state == .failed)
            case .draft(let draft): try store.save(draft, delivery: delivery)
            }
        }
    }

    func saveQuick(_ delivery: Delivery? = nil) {
        guard writing == nil else { return }
        let store = paths.records
        savingQuick = true
        writing = Task {
            await capture?.value
            defer { writing = nil; savingQuick = false }
            guard quick.hasContent else {
                quickChoice = nil
                quickError = quickError ?? "请先输入内容。"
                return
            }
            do {
                _ = try await Task.detached { [draft = quick] in try store.save(draft, delivery: delivery) }.value
                quick = Draft()
                saved()
                closeQuick()
                refresh()
            } catch { quickError = error.localizedDescription }
        }
    }

    func chooseQuick() {
        guard canSave else { return }
        loadSlots()
        guard let first = slots.first else { quickError = message; return }
        quickChoice = DeliveryChoice(slot: first)
    }
}

private final class RecordWatcher {
    private let stream: FSEventStreamRef
    private final class Handler {
        let action: @MainActor () -> Void
        init(_ action: @escaping @MainActor () -> Void) { self.action = action }
    }

    init(path: String, change: @escaping @MainActor () -> Void) throws {
        let handler = Handler(change)
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(handler).toOpaque(),
            retain: { $0.map { UnsafeRawPointer(Unmanaged<Handler>.fromOpaque($0).retain().toOpaque()) } },
            release: { if let info = $0 { Unmanaged<Handler>.fromOpaque(info).release() } },
            copyDescription: nil
        )
        guard let stream = withExtendedLifetime(handler, {
            FSEventStreamCreate(nil, { _, info, _, _, _, _ in
                guard let info else { return }
                let action = Unmanaged<Handler>.fromOpaque(info).takeUnretainedValue().action
                MainActor.assumeIsolated { action() }
            }, &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.4, 0)
        }) else { throw ClewlineError("无法自动监测记录文件夹变化。") }
        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            throw ClewlineError("无法自动监测记录文件夹变化。")
        }
        self.stream = stream
    }

    deinit {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
