import AppKit
import ApplicationServices
import AlienCore

enum ComposerFocus {
    static func afterOpening(_ entry: InboxEntry, in app: NSRunningApplication) {
        guard AXIsProcessTrusted(), let id = entry.chatID else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let root = AXUIElementCreateApplication(app.processIdentifier)
            for _ in 0..<8 {
                Thread.sleep(forTimeInterval: 0.25)
                guard app.isActive else { return }
                let deadline = Date().addingTimeInterval(0.25)
                func read(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
                    guard Date() < deadline else { return nil }
                    AXUIElementSetMessagingTimeout(node, 0.025)
                    var value: CFTypeRef?
                    return AXUIElementCopyAttributeValue(node, key as CFString, &value) == .success ? value : nil
                }
                guard let raw = read(root, kAXFocusedWindowAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else { continue }
                let window = unsafeBitCast(raw, to: AXUIElement.self)
                var identified = FocusedChat(source: entry.source, titles: [read(window, kAXTitleAttribute) as? String ?? ""])
                    .matches(source: entry.source, title: entry.title, body: "", minimumTitleLength: 3)
                var candidates: [AXUIElement] = []
                var queue = [window], offset = 0
                while offset < queue.count && offset < 650 && Date() < deadline {
                    let node = queue[offset]
                    offset += 1
                    let role = read(node, kAXRoleAttribute) as? String
                    if role == "AXWebArea", let url = read(node, kAXURLAttribute) as? URL {
                        identified = identified || url.absoluteString.lowercased().contains(id.uuidString.lowercased())
                    }
                    if role == "AXTextArea" || role == "AXTextField" {
                        let label = [kAXPlaceholderValueAttribute, kAXDescriptionAttribute, kAXTitleAttribute, kAXIdentifierAttribute]
                            .compactMap { read(node, $0) as? String }.joined(separator: " ").lowercased()
                        if ["message", "reply", "ask anything", "ask codex", "follow-up", "follow up", "prompt-textarea", "chat input", "what should we"].contains(where: label.contains) {
                            candidates.append(node)
                        }
                    }
                    queue.append(contentsOf: read(node, kAXChildrenAttribute) as? [AXUIElement] ?? [])
                }
                guard identified, candidates.count == 1, app.isActive,
                      let current = read(root, kAXFocusedWindowAttribute), CFEqual(current, window) else { continue }
                if AXUIElementSetAttributeValue(candidates[0], kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success { return }
            }
        }
    }
}
