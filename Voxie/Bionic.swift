import AppKit
import ApplicationServices

private extension AXUIElement {
    func attribute(_ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, name as CFString, &result) == .success else { return nil }
        return result
    }
    var children: [AXUIElement] { attribute("AXChildren") as? [AXUIElement] ?? [] }
    var role: String { attribute("AXRole") as? String ?? "" }
    var label: String {
        for key in ["AXTitle","AXDescription","AXLabel","AXValue"] {
            if let s = attribute(key) as? String, !s.isEmpty { return s }
        }
        return ""
    }
    var text: String { (attribute("AXValue") as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines) }
    func find(_ match: (AXUIElement) -> Bool, depth: Int = 20, fromEnd: Bool = false) -> AXUIElement? {
        if match(self) { return self }
        guard depth > 0 else { return nil }
        let items = children
        for child in (fromEnd ? Array(items.reversed()) : items) {
            if let found = child.find(match, depth:depth-1, fromEnd:fromEnd) { return found }
        }
        return nil
    }
    func action(_ name: String) -> Bool {
        AXUIElementPerformAction(self,name as CFString) == .success
    }
    func set(_ key: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(self,key as CFString,value) == .success
    }
    func prose(depth: Int = 16) -> [String] {
        guard depth > 0 else { return [] }
        switch role {
        case "AXStaticText": return [label]
        case "AXButton","AXCheckBox","AXImage","AXMenuButton": return []
        default: return children.flatMap { $0.prose(depth:depth-1) }
        }
    }
}

@MainActor struct Bionic {
    static var trusted: Bool { AXIsProcessTrusted() }
    static func requestAccess() {
        var options: [String:Any] = ["AXTrustedCheckOptionPrompt":true]
        if #available(macOS 27.3, *) {
            options["AXTrustedCheckOptionTargetBundleIdentifier"] = "ai.elementlabs.bionic"
        }
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    let window: AXUIElement
    let tab: AXUIElement
    let tabGroup: AXUIElement
    var title: String { tab.label == "New tab" ? "New chat" : tab.label }
    let session: AXUIElement

    static func selected() throws -> Bionic {
        guard trusted else { throw Problem("Allow Voxie in Privacy & Security → Accessibility.") }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier:"ai.elementlabs.bionic").first else {
            throw Problem("Open Bionic and select a conversation.")
        }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.8)
        _ = root.set("AXManualAccessibility", kCFBooleanTrue)
        guard let raw = root.attribute("AXFocusedWindow") ?? root.attribute("AXMainWindow"),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { throw Problem("Show the Bionic chat window.") }
        let window = raw as! AXUIElement
        guard let session = window.find({ $0.role == "AXGroup" && $0.label == "Session" }) else {
            throw Problem("Select a chat in Bionic’s main window.")
        }
        guard let tabs = session.find({ $0.role == "AXTabGroup" }),
              let tab = tabs.find({ item in
                  ["AXRadioButton","AXTab","AXButton"].contains(item.role) &&
                  (item.attribute("AXSelected") as? Bool == true || item.attribute("AXValue") as? Int == 1)
              }), !tab.label.isEmpty else {
            throw Problem("Select a chat in Bionic.")
        }
        return Bionic(window:window,tab:tab,tabGroup:tabs,session:session)
    }

    func confirm() throws {
        let current = try Self.selected()
        guard CFEqual(window,current.window), CFEqual(tab,current.tab), CFEqual(session,current.session) else {
            throw Problem("Bionic changed chats. Start again in the selected chat.")
        }
    }

    // Use the composer selector's help text to include quantization when available.
    var modelName: String? {
        guard var node = try? composer() else { return nil }
        for _ in 0..<4 {
            guard let raw = node.attribute("AXParent") else { break }
            node = raw as! AXUIElement
            if CFEqual(node, session) { break }
            guard let selector = node.find({ $0.role == "AXPopUpButton" && $0.label == "Model" }, depth: 7) else { continue }
            if let name = selector.attribute("AXHelp") as? String, !name.isEmpty { return name }
            return selector.children.first(where: { $0.role == "AXStaticText" })?.label
        }
        return nil
    }

    private func composer() throws -> AXUIElement {
        guard let field = session.find({ $0.role == "AXTextArea" && $0.label.hasPrefix("Message draft") }, fromEnd: true) else {
            throw Problem("Can’t find Bionic’s message field. Open a chat.")
        }
        return field
    }

    private func button(_ name: String, near field: AXUIElement) -> AXUIElement? {
        var node = field
        for _ in 0..<4 {
            guard let parent = node.attribute("AXParent") else { break }
            node = parent as! AXUIElement
            if CFEqual(node, session) { break }
            if let result = node.find({ $0.role == "AXButton" && $0.label == name }, depth:7) { return result }
        }
        return nil
    }

    func ensureReady() throws {
        let field = try composer()
        guard field.attribute("AXValue") != nil, field.text.isEmpty else {
            throw Problem("Finish or clear your draft in Bionic first.")
        }
        guard button("Interrupt",near:field) == nil else {
            throw Problem("Bionic is busy. Finish the current turn first.")
        }
    }

    private func latest(firstTurnOnly: Bool = false) -> (String,String,AXUIElement?)? {
        guard let messages = session.find({ $0.role == "AXGroup" && $0.label == "Session messages" }) else { return nil }
        var user = "", answer = ""
        var userCount = 0
        var reply: AXUIElement?
        func visit(_ item: AXUIElement, _ depth: Int) {
            guard depth < 6, item.role == "AXGroup" else { return }
            switch item.label {
            case "You said": userCount += 1; user = item.prose().joined(separator:" "); answer = ""; reply = nil
            case "Bionic said": reply = item; answer = item.prose().joined(separator:" ")
            default: for child in item.children { visit(child, depth+1) }
            }
        }
        visit(messages,0)
        if firstTurnOnly && userCount != 1 { return nil }
        return (user,answer,reply)
    }

    // Bionic can recreate and move the tab during the first send. Never
    // use its index or the number of tabs as an identifier.
    private var otherTabs: [AXUIElement] {
        var result: [AXUIElement] = []
        func visit(_ item: AXUIElement, depth: Int) {
            guard depth < 6, !CFEqual(item, tab) else { return }
            if ["AXRadioButton", "AXTab"].contains(item.role) {
                result.append(item)
            } else {
                for child in item.children { visit(child, depth: depth + 1) }
            }
        }
        visit(tabGroup, depth: 0)
        return result
    }

    private func createdChat(for text: String, excluding others: [AXUIElement]) async throws -> Bionic {
        let deadline = ContinuousClock.now + .seconds(12)
        var candidate: Bionic?
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(200))
            guard let current = try? Self.selected() else { candidate = nil; continue }
            guard CFEqual(window, current.window),
                  !others.contains(where: { CFEqual($0, current.tab) }) else {
                throw Problem("Bionic changed chats. Check your first message before restarting.")
            }
            guard current.tab.label != "New tab",
                  let (question, _, _) = current.latest(firstTurnOnly: true),
                  !question.isEmpty, (try? current.composer()) != nil else {
                candidate = nil
                continue
            }
            guard Self.clean(question) == Self.clean(text) else {
                throw Problem("The selected chat doesn’t match your first message. Check Bionic.")
            }
            // Wait for the newly rendered chat to settle before resuming strict identity checks.
            if let candidate, CFEqual(candidate.tab, current.tab),
               CFEqual(candidate.session, current.session) { return current }
            candidate = current
        }
        throw Problem("Couldn’t confirm your first message. Check Bionic before restarting.")
    }

    func submitDraft(_ text: String) async throws -> Bionic {
        try Task.checkCancellation()
        try confirm()
        let field = try composer()
        guard !text.isEmpty, field.text == text else { throw Problem("Bionic’s draft did not match. Nothing sent.") }
        let previousTabs = tab.label == "New tab" ? otherTabs : nil
        try confirm()
        guard let send = button("Send",near:field),
              send.attribute("AXEnabled") as? Bool == true, field.text == text, send.action("AXPress") else {
            throw Problem("Check the completed draft in Bionic. Its Send button was unavailable.")
        }
        if let previousTabs { return try await createdChat(for: text, excluding: previousTabs) }
        return self
    }

    func completedReply(to text: String) async throws -> String {
        let deadline = ContinuousClock.now + .seconds(240)
        var prior = ""
        while ContinuousClock.now < deadline {
            try await Task.sleep(for:.milliseconds(450))
            try confirm()
            let input = try composer()
            guard button("Interrupt",near:input) == nil, button("Send",near:input) != nil,
                  let (question,answer,_) = latest(), Self.clean(question) == Self.clean(text),
                  !Self.clean(answer).isEmpty else { prior = ""; continue }
            if prior == answer { return Self.clean(answer) }
            prior = answer
        }
        throw Problem("No completed reply detected. Check Bionic for approvals or errors.")
    }

    final class VoiceControl {
        var stopAction: (() -> Void)?
        func stop() {
            stopAction?()
            stopAction = nil
        }
    }

    func dictate(_ control: VoiceControl, monitor: () async throws -> Void) async throws -> String {
        try confirm()
        try ensureReady()
        let field = try composer()
        guard let start = button("Start transcription", near:field), field.text.isEmpty,
              start.action("AXPress") else { throw Problem("Bionic’s microphone is unavailable.") }
        func stopButton() -> AXUIElement? {
            if start.label == "Stop transcription" { return start }
            return button("Stop transcription", near:field)
        }
        control.stopAction = { _ = stopButton()?.action("AXPress") }
        defer { control.stop() }
        let deadline = ContinuousClock.now + .seconds(4)
        while stopButton() == nil {
            guard ContinuousClock.now < deadline else { throw Problem("Check Bionic’s microphone permission.") }
            try await Task.sleep(for:.milliseconds(100))
        }
        try await monitor()
        try Task.checkCancellation()
        try confirm()
        guard let stop = stopButton(), stop.action("AXPress") else {
            throw Problem("Check Bionic’s microphone and draft. Nothing sent.")
        }
        let end = ContinuousClock.now + .seconds(6)
        var previous = ""
        var changed = ContinuousClock.now
        while ContinuousClock.now < end {
            try await Task.sleep(for:.milliseconds(150))
            try confirm()
            guard button("Start transcription", near:field) != nil else { continue }
            control.stopAction = nil
            let draft = field.text
            if draft != previous { previous = draft; changed = .now }
            if !draft.isEmpty, ContinuousClock.now - changed >= .milliseconds(650),
               button("Send", near:field)?.attribute("AXEnabled") as? Bool == true { return draft }
        }
        throw Problem("No stable transcript from Bionic. Check the draft before retrying.")
    }

    func read(_ answer: String, control: VoiceControl) async throws {
        try confirm()
        guard let (_,current,reply) = latest(), Self.clean(current) == answer,
              let reply, let play = reply.find({ $0.label == "Read aloud" }),
              play.action("AXPress") else { throw Problem("Read aloud unavailable on Bionic’s latest reply.") }
        let active = "Stop reading aloud"
        control.stopAction = { _ = reply.find({ $0.label == active })?.action("AXPress") }
        defer { control.stop() }
        let start = ContinuousClock.now
        var playing = false
        while ContinuousClock.now - start < .seconds(600) {
            try await Task.sleep(for:.milliseconds(120))
            try confirm()
            if reply.find({ $0.label == active }) != nil { playing = true }
            else if playing, reply.find({ $0.label == "Read aloud" }) != nil {
                control.stopAction = nil
                try await Task.sleep(for:.milliseconds(400))
                return
            } else if !playing && ContinuousClock.now - start > .seconds(6) {
                throw Problem("Bionic didn’t start reading. Check its voice settings.")
            }
        }
        throw Problem("Bionic playback timed out.")
    }

    private static func clean(_ value: String) -> String {
        value.split(whereSeparator: { $0.isWhitespace }).joined(separator:" ")
    }
}
