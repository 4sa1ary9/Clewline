import Foundation

package struct ClewlineError: LocalizedError {
    package let errorDescription: String?
    package init(_ message: String) { errorDescription = message }
}

// 只解释约定的顶层标量。改投递字段时保留其他行、注释和正文。
struct Frontmatter {
    var lines: [String]
    let newline: String
    let body: String

    init(_ markdown: String) throws {
        newline = markdown.hasPrefix("---\r\n") ? "\r\n" : "\n"
        guard markdown.hasPrefix("---" + newline),
              let end = markdown.range(of: newline + "---" + newline)
        else { throw ClewlineError("缺少完整的 Markdown frontmatter") }
        lines = Array(markdown[..<end.lowerBound].components(separatedBy: newline).dropFirst())
        body = String(markdown[end.upperBound...])
    }

    subscript(_ key: String) -> String? {
        guard let i = lines.firstIndex(where: { $0.hasPrefix(key + ":") }) else { return nil }
        var value = lines[i].dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces)
        if value.hasPrefix(">") || value.hasPrefix("|") {
            let parts = lines.dropFirst(i + 1).prefix { $0.hasPrefix(" ") || $0.isEmpty }
            value = parts.map { $0.trimmingCharacters(in: .whitespaces) }
                .joined(separator: value.hasPrefix(">") ? " " : "\n")
        } else if let quote = value.first, quote == "\"" || quote == "'" {
            if let end = value.lastIndex(of: quote), end != value.startIndex {
                value = String(value[...end])
                if quote == "'" {
                    value = String(value.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
                } else if let decoded = try? JSONDecoder().decode(String.self, from: Data(value.utf8)) {
                    value = decoded
                }
            }
            return value.isEmpty ? nil : value
        } else if value.hasPrefix("#") || value == "null" || value == "~" {
            return nil
        } else if let comment = value.range(of: " #") {
            value = String(value[..<comment.lowerBound])
        }
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    static func quoted(_ value: String) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    static func deliveryLines(_ delivery: Delivery?) throws -> [String] {
        guard let delivery else { return [] }
        return ["slot: " + (try quoted(delivery.slot)), "process_at: " + timestamp(delivery.date)]
    }

    mutating func schedule(_ delivery: Delivery?) throws -> String {
        guard self["processed_at"] == nil else { throw ClewlineError("Facet 已处理这条记录，无法再修改投递。") }
        lines.removeAll { $0.hasPrefix("slot:") || $0.hasPrefix("process_at:") }
        lines += try Self.deliveryLines(delivery)
        return (["---"] + lines + ["---", body]).joined(separator: newline)
    }
}

func timestamp(_ date: Date) -> String {
    date.ISO8601Format(.init(timeZoneSeparator: .colon, timeZone: .current))
}

func parseDate(_ string: String?) -> Date? {
    guard let string else { return nil }
    return (try? Date(string, strategy: .iso8601)) ??
        (try? Date(string, strategy: .iso8601.time(includingFractionalSeconds: true)))
}
