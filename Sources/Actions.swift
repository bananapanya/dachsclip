import AppKit

/// A clip being changed, or a new one being written. It outlives the list, so looking something up elsewhere loses nothing.
struct Draft: Equatable {
    /// The longest text that can be changed here. A longer one can still be given a name.
    static let limit = 200_000
    /// Nil for a new clip.
    var id: UUID?
    var name = ""
    /// Nil when only the name can be changed.
    var text: String?
    private let oldName: String
    private let oldText: String?

    init() { text = ""; oldName = ""; oldText = nil }
    init(_ clip: Clip) {
        id = clip.id
        name = clip.name ?? ""
        oldName = name
        text = clip.isWords && clip.text.utf16.count <= Self.limit ? clip.text : nil
        oldText = text
    }
    var ready: Bool { text.map { !$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty } ?? true }
    /// Nil when it was left alone, so that a clip keeps its formatting.
    var newText: String? { text == oldText ? nil : text }
    var renamed: Bool { name != oldName }
    var cleanName: String? {
        let one = name.split(whereSeparator:\.isWhitespace).joined(separator:" ")
        return one.isEmpty ? nil : one
    }
}

/// Changes made to a text on its way out. The clip itself stays as it was copied.
enum Recast: String, CaseIterable {
    case oneLine = "한 줄로 잇기", trimmed = "앞뒤 공백 지우기", upper = "대문자로", lower = "소문자로"
    func apply(_ text: String) -> String {
        switch self {
        case .oneLine:
            return text.split(whereSeparator:\.isNewline).map { $0.trimmingCharacters(in:.whitespaces) }.filter { !$0.isEmpty }.joined(separator:" ")
        case .trimmed: return text.trimmingCharacters(in:.whitespacesAndNewlines)
        case .upper: return text.uppercased()
        case .lower: return text.lowercased()
        }
    }
}

/// A color code such as #2A64DB, when that is all a text holds.
struct Swatch: Equatable {
    let red, green, blue, alpha: Int
    init?(_ text: String) {
        guard text.utf8.count <= 64 else { return nil }
        let one = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard one.hasPrefix("#") else { return nil }
        var digits = one.dropFirst().compactMap(\.hexDigitValue)
        guard digits.count == one.count-1, [3,4,6,8].contains(digits.count) else { return nil }
        if digits.count < 6 { digits = digits.flatMap { [$0,$0] } }
        let parts = stride(from:0,to:digits.count,by:2).map { digits[$0]*16+digits[$0+1] }
        (red,green,blue,alpha) = (parts[0],parts[1],parts[2],parts.count > 3 ? parts[3] : 255)
    }
    var name: String {
        let base = "\(red), \(green), \(blue)"
        return alpha == 255 ? "RGB \(base)" : "RGBA \(base), \(Int((Double(alpha)/2.55).rounded()))%"
    }
}

/// One line of the menu that opens with ⌘K or a right click.
struct ClipAction {
    let title: String
    var key = ""
    var more = [ClipAction]()
    var run: () -> Void = {}
}

final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(_ action: ClipAction) {
        run = action.run
        super.init(title:action.title,action:action.more.isEmpty ? #selector(go) : nil,keyEquivalent:"")
        target = self
        if !action.more.isEmpty {
            let menu = NSMenu()
            action.more.forEach { menu.addItem(ActionItem($0)) }
            submenu = menu
        }
    }
    required init(coder: NSCoder) { fatalError("not used") }
    @objc private func go() { run() }

    static func menu(_ groups: [[ClipAction]]) -> NSMenu {
        let menu = NSMenu()
        for (index,group) in groups.enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            group.forEach { menu.addItem(ActionItem($0)) }
        }
        return menu
    }
}
