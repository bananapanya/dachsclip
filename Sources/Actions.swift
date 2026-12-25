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
    case oneLine = "한 줄로 잇기", trimmed = "앞뒤 공백 지우기", noBlanks = "빈 줄 지우기", upper = "대문자로", lower = "소문자로",
         otherKeys = "한영 자판 바꾸기", readable = "주소의 한글 풀기", untracked = "주소의 추적 꼬리표 지우기"
    func apply(_ text: String) -> String {
        switch self {
        case .oneLine:
            return text.split(whereSeparator:\.isNewline).map { $0.trimmingCharacters(in:.whitespaces) }.filter { !$0.isEmpty }.joined(separator:" ")
        case .trimmed: return text.trimmingCharacters(in:.whitespacesAndNewlines)
        case .noBlanks: return text.split(whereSeparator:\.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }.joined(separator:"\n")
        case .upper: return text.uppercased()
        case .lower: return text.lowercased()
        case .otherKeys: return Hangul.swapped(text)
        case .readable: return Address.readable(text)
        case .untracked: return text.components(separatedBy:"\n").map(Address.untracked).joined(separator:"\n")
        }
    }
    /// Whether the menu offers it. The last two are for links, and only for one they would change.
    /// A link is short, so trying costs nothing. The menu is made for every row, and a long text must not be worked through there.
    func fits(_ clips: [Clip]) -> Bool {
        self != .readable && self != .untracked || clips.contains { $0.kind == .link && apply($0.text) != $0.text }
    }
}

/// Two ways to tidy a web address before it is pasted.
enum Address {
    /// Names that only say where a visitor came from.
    private static let trackers: Set<String> = ["fbclid","gclid","gclsrc","dclid","gbraid","wbraid","msclkid","yclid","twclid","ttclid","igshid","igsh",
                                                "mc_cid","mc_eid","_hsenc","_hsmi","mkt_tok","napm"]
    /// On these sites `si` names the person who shared the link.
    private static let sharing = ["youtube.com","youtu.be","spotify.com"]

    /// %EA%B0%80 back to 가. Letters that mean something in an address, such as %20 and %2F, stay as they are.
    static func readable(_ text: String) -> String {
        let bytes = Array(text.utf8)
        func byte(_ at: Int) -> UInt8? {
            guard at+2 < bytes.count, bytes[at] == 0x25, let high = Character(UnicodeScalar(bytes[at+1])).hexDigitValue,
                  let low = Character(UnicodeScalar(bytes[at+2])).hexDigitValue else { return nil }
            return UInt8(high*16+low)
        }
        var out = [UInt8](), i = 0
        out.reserveCapacity(bytes.count)
        while i < bytes.count {
            var run = [UInt8](), next = i
            while let one = byte(next), one >= 0x80 { run.append(one); next += 3 }
            // Bytes that are not letters after all are left encoded.
            if !run.isEmpty, String(bytes:run,encoding:.utf8) != nil { out += run; i = next }
            else { out.append(bytes[i]); i += 1 }
        }
        return String(decoding:out,as:UTF8.self)
    }
    /// One line. Anything that is not a link comes back as it was.
    static func untracked(_ line: String) -> String {
        let one = line.trimmingCharacters(in:.whitespacesAndNewlines)
        guard Board.isLink(one), var parts = URLComponents(string:one), let items = parts.percentEncodedQueryItems else { return line }
        let host = parts.host?.lowercased() ?? ""
        let shared = sharing.contains { host == $0 || host.hasSuffix("." + $0) }
        let kept = items.filter { item in
            let name = item.name.lowercased()
            return !(name.hasPrefix("utm_") || trackers.contains(name) || (shared && name == "si"))
        }
        guard kept.count != items.count else { return line }
        // The rest keeps its own encoding.
        parts.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return parts.string ?? line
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
        // Shown and not taken: the list handles its own keys, and ↩ in an open menu belongs to the line under the pointer.
        if !action.key.isEmpty { badge = NSMenuItemBadge(string:action.key) }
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
