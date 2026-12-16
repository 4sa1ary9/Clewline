import AppKit
import ApplicationServices
import ClewlineCore

enum Capture {
    static func selection(pid: pid_t) -> String {
        guard AXIsProcessTrusted() else { return "" }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        var element: CFTypeRef?
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &element) == .success,
              let element, CFGetTypeID(element) == AXUIElementGetTypeID(),
              AXUIElementCopyAttributeValue(element as! AXUIElement, kAXSelectedTextAttribute as CFString, &value) == .success
        else { return "" }
        return value as? String ?? ""
    }

    static func browser(_ id: String) throws -> (url: String, title: String)? {
        let tab: String
        let title: String
        switch id {
        case "com.apple.Safari", "com.apple.SafariTechnologyPreview":
            tab = "current tab of front window"
            title = "name"
        case "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "org.chromium.Chromium":
            tab = "active tab of front window"
            title = "title"
        default: return nil
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", """
            with timeout of 2 seconds
                tell application id "\(id)"
                    if (count of windows) is 0 then return ""
                    tell \(tab) to return (URL as text) & linefeed & (\(title) as text)
                end tell
            end timeout
            """]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw ClewlineError("无法获取当前网页。请在系统设置的“隐私与安全性”>“自动化”中允许 Clewline，或在设置中关闭此项。")
        }
        let parts = String(decoding: data, as: UTF8.self).split(separator: "\n", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        return (String(parts[0]), parts[1].trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
