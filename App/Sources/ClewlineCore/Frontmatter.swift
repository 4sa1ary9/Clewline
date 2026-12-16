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
        let delimiter = newline + "---"
        guard markdown.hasPrefix("---" + newline),
              let end = markdown.range(of: delimiter + newline) ??
                  markdown.range(of: delimiter, options: [.backwards, .anchored])
        else { throw ClewlineError("记录文件缺少完整的头部属性信息。") }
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

    mutating func schedule(_ delivery: Delivery?, retry: Bool) throws -> String {
        var keys = ["slot:", "process_at:"]
        if retry {
            guard delivery != nil, self["processed_at"] != nil, self["error"] != nil else {
                throw ClewlineError("记录状态已更改，无法重新投递。")
            }
            keys += ["processed_at:", "error:", "result:"]
        } else if self["processed_at"] != nil {
            throw ClewlineError("这条记录已处理，无法更改投递。")
        }
        var removingBlock = false
        lines.removeAll { line in
            if line.isEmpty { return false }
            if line.hasPrefix(" ") { return removingBlock }
            removingBlock = false
            guard let key = keys.first(where: line.hasPrefix) else { return false }
            let value = line.dropFirst(key.count).trimmingCharacters(in: .whitespaces)
            removingBlock = value.hasPrefix("|") || value.hasPrefix(">")
            return true
        }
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
