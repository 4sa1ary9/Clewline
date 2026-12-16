import Foundation

package struct Delivery: Sendable {
    package let slot: String
    package let date: Date
    package init(slot: String, date: Date) {
        self.slot = slot
        self.date = date
    }
}

package enum Timing: String, Codable, CaseIterable, Sendable {
    case now, tonight, tomorrow, custom

    package func date(now: Date = .now, custom: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .now: now
        case .tonight: max(now, calendar.date(bySettingHour: 20, minute: 0, second: 0, of: now)!)
        case .tomorrow: calendar.date(bySettingHour: 9, minute: 0, second: 0,
                                     of: calendar.date(byAdding: .day, value: 1, to: now)!)!
        case .custom: custom
        }
    }
}

package struct Slot: Codable, Identifiable, Hashable, Sendable {
    package let id: String
    package let name: String
    package var defaultTime: Timing?

    package static let defaults = [
        Slot(id: "knowledge", name: "融入知识库"),
        Slot(id: "memory", name: "存入全局记忆"),
        Slot(id: "later", name: "稍后读", defaultTime: .tonight),
    ]

    package static func load(_ file: URL) throws -> [Slot] {
        if !FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(defaults).write(to: file, options: .withoutOverwriting)
        }
        let data = try Data(contentsOf: file)
        guard let slots = try? JSONDecoder().decode([Slot].self, from: data),
              !slots.isEmpty, Set(slots.map(\.id)).count == slots.count,
              slots.allSatisfy({ !$0.id.isEmpty && !$0.name.isEmpty && $0.defaultTime != .custom })
        else { throw ClewlineError("投递队列配置无效，请检查 slots.json 中的名称、唯一 ID 和默认时间。") }
        return slots
    }
}
