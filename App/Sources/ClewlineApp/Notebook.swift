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

    func save() throws {
        guard ([vault, library] + Array(agents.values)).allSatisfy({ $0.hasPrefix("~/") || $0.hasPrefix("/") }) else {
            throw ClewlineError("目录请使用以 ~/ 或 / 开头的路径。")
        }
        let targets = ([library] + Array(agents.values)).map { Self.url($0).resolvingSymlinksInPath().path }
        guard Set(targets).count == targets.count else { throw ClewlineError("Skills 目录不能重复。") }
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
    var target = ""
    var message: String?
    var hotKeyError: String?
    var quick = Draft()
    var quickError: String?
    var choosing = false
    var focus = 0
    var showQuick: () -> Void = {}
    var closeQuick: () -> Void = {}
    var showManagement: () -> Void = {}
    var closeMenu: () -> Void = {}
    @ObservationIgnored private var watcher: RecordWatcher?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    func loadSlots() {
        do {
            slots = try Slot.load(Paths.config)
        } catch {
            slots = []
            message = "slots.json · " + error.localizedDescription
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
                if let first = snapshot.issues.first { message = first }
                if watcher == nil, FileManager.default.fileExists(atPath: store.root.path) {
                    watcher = try RecordWatcher(path: store.root.path) { [weak self] in self?.refresh() }
                }
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }

    func apply(_ newPaths: Paths) throws {
        try newPaths.save()
        watcher = nil
        paths = newPaths
        records = []
        payload = nil
        refresh()
    }

    func propose(_ payload: Payload, to slot: Slot) {
        message = nil
        target = slot.id
        self.payload = payload
    }

    func perform(_ action: () throws -> Void) {
        do {
            try action()
            payload = nil
            message = nil
        } catch { message = error.localizedDescription }
        refresh()
    }

    func deliver(_ delivery: Delivery) {
        guard let payload else { return }
        perform {
            switch payload {
            case .record(let record): try paths.records.update(record.id, delivery: delivery)
            case .draft(let draft): try paths.records.save(draft, delivery: delivery)
            }
            filter = nil
        }
    }

    func saveQuick(_ delivery: Delivery? = nil) {
        do {
            try paths.records.save(quick, delivery: delivery)
            closeQuick()
            quick = Draft()
            refresh()
        } catch { quickError = error.localizedDescription }
    }

    func chooseQuick() {
        loadSlots()
        guard !slots.isEmpty else { quickError = message; return }
        choosing = true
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
        }) else { throw ClewlineError("无法监听记录目录。") }
        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            throw ClewlineError("无法启动记录监听。")
        }
        self.stream = stream
    }

    deinit {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
