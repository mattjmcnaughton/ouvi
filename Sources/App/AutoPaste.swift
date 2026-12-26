import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Why a transcript did not go into the app; the review shows `note`.
public enum PasteRefusal: String, Error, Sendable {
    case accessibility = "accessibility"
    case secureInput = "secure_input"
    case noTextField = "no_text_field"
    case focusMoved = "focus_moved"
    case postFailed = "post_failed"
    case differs = "transcript_differs"

    var note: String {
        switch self {
        case .accessibility: return "Accessibility access is off, so ouvi didn’t paste."
        case .secureInput: return "A password field was active, so ouvi didn’t paste."
        case .noTextField: return "No text field had focus, so ouvi didn’t paste."
        case .focusMoved: return "Focus moved, so ouvi stopped. Anything already typed stays in the app."
        case .postFailed: return "ouvi couldn’t paste."
        case .differs: return "The final transcript differs from what ouvi typed. Check the app."
        }
    }
}

/// The text field that had focus when the into-app shortcut was pressed.
/// Only its process, its app's name and the element's identity: never its text.
public struct PasteTarget {
    public let appName: String
    let pid: pid_t
    let element: AXUIElement
}

/// Delivery into the focused app, through Accessibility. Reads only the
/// frontmost app's focused element, its role, whether it has a text
/// selection range and, for an indicator placed at the text cursor, where
/// that range or the character beside it is on screen; posts ⌘V or typed
/// text, and never Return.
@MainActor
public enum AutoPaste {
    /// Accessibility, and permission to post keyboard events: macOS drops
    /// events silently without the second, so a paste would vanish.
    public static var trusted: Bool { AXIsProcessTrusted() && CGPreflightPostEventAccess() }

    /// Adds ouvi to System Settings › Accessibility (switched off) and shows
    /// macOS's own prompt, which macOS limits to once per launch.
    public static func requestTrust() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        if !AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary) { return }
        _ = CGRequestPostEventAccess()
    }

    /// The permissions guide, which shows the steps for each macOS version.
    public static let guideURL = URL(string: "https://github.com/mattjmcnaughton/ouvi/blob/main/docs/PERMISSIONS.md#accessibility")!

    public static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    /// The frontmost app's focused element, when it takes text.
    public static func focusedTextField() -> Result<PasteTarget, PasteRefusal> {
        guard trusted else { return .failure(.accessibility) }
        guard !IsSecureEventInputEnabled() else { return .failure(.secureInput) }
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != NSRunningApplication.current.processIdentifier,
              let element = focusedElement(of: app.processIdentifier) else { return .failure(.noTextField) }
        if string(element, kAXSubroleAttribute) == kAXSecureTextFieldSubrole { return .failure(.secureInput) }
        var range: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &range) == .success
        else { return .failure(.noTextField) }
        return .success(PasteTarget(appName: app.localizedName ?? "the app", pid: app.processIdentifier, element: element))
    }

    /// Where the target's text cursor is on screen, measured from the top
    /// left of the primary display, or nil when the app does not say. Asks
    /// for the selection's range, for the rectangle of that range or of the
    /// character beside the cursor and, in an empty field, for the field's
    /// own position: numbers and geometry, never the field's text.
    public static func caretRect(_ target: PasteTarget) -> CGRect? {
        var value: CFTypeRef?
        var selection = CFRange()
        guard AXUIElementCopyAttributeValue(target.element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue, .cfRange, &selection), selection.location >= 0 else { return nil }
        func bounds(_ location: Int, _ length: Int) -> CGRect? {
            var range = CFRange(location: location, length: length)
            var result: CFTypeRef?
            var rect = CGRect.zero
            // Apps without the attribute often answer with an empty rectangle at the origin.
            guard let range = AXValueCreate(.cfRange, &range),
                  AXUIElementCopyParameterizedAttributeValue(target.element, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                             range, &result) == .success,
                  let result, CFGetTypeID(result) == AXValueGetTypeID(),
                  AXValueGetValue(result as! AXValue, .cgRect, &rect), rect.height > 0, rect.height < 400,
                  rect.origin.x.isFinite, rect.origin.y.isFinite, rect.width.isFinite else { return nil }
            return rect
        }
        if selection.length > 0 { return bounds(selection.location, selection.length) }
        // AppKit text views place an empty range a line too high, so measure
        // the character after the cursor. At the end of the text there is
        // none, and `IndicatorPlacement.caret(afterLast:)` works it out.
        if let next = bounds(selection.location, 1) {
            return CGRect(x: next.minX, y: next.minY, width: 0, height: next.height)
        }
        let empty = bounds(selection.location, 0)
        if let previous = selection.location > 0 ? bounds(selection.location - 1, 1) : nil {
            return IndicatorPlacement.caret(afterLast: previous, empty: empty, fieldTop: nil)
        }
        var position: CFTypeRef?
        var origin = CGPoint.zero
        guard AXUIElementCopyAttributeValue(target.element, kAXPositionAttribute as CFString, &position) == .success,
              let position, CFGetTypeID(position) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue, .cgPoint, &origin) else {
            return IndicatorPlacement.caret(afterLast: nil, empty: empty, fieldTop: nil)
        }
        if empty != nil { return IndicatorPlacement.caret(afterLast: nil, empty: empty, fieldTop: origin.y) }
        // A web view places neither a line break nor the empty line after it:
        // count the breaks back to the nearest character it does place.
        for back in 2...4 where selection.location >= back {
            if let last = bounds(selection.location - back, 1) {
                return IndicatorPlacement.caret(below: last, breaks: back - 1, fieldLeft: origin.x)
            }
        }
        return nil
    }


    /// Nil while the target still has focus in the frontmost app and no
    /// password field is active.
    public static func check(_ target: PasteTarget) -> PasteRefusal? {
        guard trusted else { return .accessibility }
        guard !IsSecureEventInputEnabled() else { return .secureInput }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid,
              let element = focusedElement(of: target.pid), CFEqual(element, target.element) else { return .focusMoved }
        return nil
    }

    /// Puts `text` on this Mac's clipboard, presses ⌘V, and puts the previous
    /// clipboard back half a second later unless something else wrote to it.
    public static func paste(_ text: String, pasteboard: NSPasteboard = .general) -> PasteRefusal? {
        let swap = ClipboardSwap(text, on: pasteboard)
        let source = CGEventSource(stateID: .privateState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else {
            swap.restore()
            return .postFailed
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            swap.restore()
        }
        return nil
    }

    /// Types `text` as Unicode keyboard events, at most 20 UTF-16 units each.
    /// Line breaks and tabs become spaces, so typing never presses Return.
    public static func type(_ text: String) {
        let source = CGEventSource(stateID: .privateState)
        var chunk: [UniChar] = []
        func post() {
            guard !chunk.isEmpty else { return }
            for keyDown in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: keyDown) else { continue }
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                event.post(tap: .cghidEventTap)
            }
            chunk = []
        }
        for character in text {
            let units = Array((character.isNewline || character == "\t" ? " " : String(character)).utf16)
            if chunk.count + units.count > 20 { post() }
            chunk += units
        }
        post()
    }

    private static func focusedElement(of pid: pid_t) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXFocusedUIElementAttribute as CFString,
                                            &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }
}

/// The transcript on the clipboard for one paste, and what was there before.
/// Writes with `currentHostOnly` and marks the transcript transient, so
/// Universal Clipboard and well-behaved clipboard managers skip it.
@MainActor
struct ClipboardSwap {
    static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private let pasteboard: NSPasteboard
    private let saved: [[NSPasteboard.PasteboardType: Data]]
    private let written: Int

    init(_ text: String, on pasteboard: NSPasteboard) {
        self.pasteboard = pasteboard
        let items = pasteboard.pasteboardItems ?? []
        // A password manager's copy is never held or written back past its own timer.
        saved = items.contains { $0.types.contains(Self.concealed) } ? [] : items.map { item in
            Dictionary(item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }) { first, _ in first }
        }
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: Self.transient)
        pasteboard.writeObjects([item])
        written = pasteboard.changeCount
    }

    /// Puts the previous contents back, unless something wrote since.
    func restore() {
        guard pasteboard.changeCount == written else { return }
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        pasteboard.writeObjects(saved.map { types in
            let item = NSPasteboardItem()
            for (type, data) in types { item.setData(data, forType: type) }
            return item
        })
    }
}

/// One into-app dictation: types streamed text as it arrives, then delivers
/// the final transcript. Effects are closures so tests need no Accessibility.
@MainActor
final class AppDelivery {
    /// The app's name, or nil when no text field had focus at the start.
    let appName: String?
    private let check: () -> PasteRefusal?
    private let type: (String) -> Void
    private let paste: (String) -> PasteRefusal?
    private var typed = ""
    private var stopped: PasteRefusal?
    /// Whether any streamed text went into the app.
    var typedAny: Bool { !typed.isEmpty }
    /// Set by `finish`: text streamed later is part of the final transcript.
    private var closed = false

    init(appName: String?, check: @escaping () -> PasteRefusal?, type: @escaping (String) -> Void,
         paste: @escaping (String) -> PasteRefusal?) {
        self.appName = appName; self.check = check; self.type = type; self.paste = paste
    }

    convenience init(_ target: Result<PasteTarget, PasteRefusal>) {
        switch target {
        case .success(let target):
            self.init(appName: target.appName, check: { AutoPaste.check(target) },
                      type: { AutoPaste.type($0) }, paste: { AutoPaste.paste($0) })
        case .failure(let refusal):
            self.init(appName: nil, check: { refusal }, type: { _ in }, paste: { _ in refusal })
        }
    }

    /// Streamed text appended to the transcript so far. Once focus moves,
    /// nothing more is typed for this dictation.
    func append(_ text: String) {
        guard stopped == nil, !closed else { return }
        if let refusal = check() { stopped = refusal; return }
        type(text)
        typed += text
    }

    /// Nil when the whole transcript is in the app; otherwise why not.
    func finish(_ text: String) -> PasteRefusal? {
        closed = true
        if let stopped { return stopped }
        if let refusal = check() { return refusal }
        guard !typed.isEmpty else { return paste(text) }
        let done = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let final = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard final.hasPrefix(done) else { return .differs }
        let rest = String(final.dropFirst(done.count))
        if !rest.isEmpty { type(typed.last?.isWhitespace == true ? String(rest.drop { $0 == " " }) : rest) }
        return nil
    }
}
