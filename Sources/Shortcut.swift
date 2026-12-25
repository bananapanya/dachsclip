import AppKit
import Carbon.HIToolbox
import SwiftUI

/// What the keys type on the keyboard layout in use. A key code names a place on the keyboard, not a letter.
/// Called on the main thread, like every input source call.
enum Keyboard {
    static func letter(_ code: Int, command: Bool = false) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source,kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let layout = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0
        var units = [UniChar](repeating:0,count:4)
        let status = layout.withUnsafeBytes {
            UCKeyTranslate($0.bindMemory(to:UCKeyboardLayout.self).baseAddress,UInt16(code),UInt16(kUCKeyActionDisplay),UInt32(command ? cmdKey >> 8 : 0),
                           UInt32(LMGetKbdType()),OptionBits(1 << kUCKeyTranslateNoDeadKeysBit),&dead,units.count,&length,&units)
        }
        guard status == noErr, length > 0, units[0] > 32, units[0] != 127 else { return nil }
        return String(utf16CodeUnits:units,count:length)
    }
    /// The key that types this letter while ⌘ is down. On Dvorak, ⌘V is not where it is on other keyboards.
    static func code(typing wanted: String) -> Int? {
        (0..<64).first { letter($0,command:true)?.lowercased() == wanted }
    }
    private static let places: [String:Int] = [
        "a":kVK_ANSI_A,"b":kVK_ANSI_B,"c":kVK_ANSI_C,"d":kVK_ANSI_D,"e":kVK_ANSI_E,"f":kVK_ANSI_F,"g":kVK_ANSI_G,"h":kVK_ANSI_H,"i":kVK_ANSI_I,
        "j":kVK_ANSI_J,"k":kVK_ANSI_K,"l":kVK_ANSI_L,"m":kVK_ANSI_M,"n":kVK_ANSI_N,"o":kVK_ANSI_O,"p":kVK_ANSI_P,"q":kVK_ANSI_Q,"r":kVK_ANSI_R,
        "s":kVK_ANSI_S,"t":kVK_ANSI_T,"u":kVK_ANSI_U,"v":kVK_ANSI_V,"w":kVK_ANSI_W,"x":kVK_ANSI_X,"y":kVK_ANSI_Y,"z":kVK_ANSI_Z,",":kVK_ANSI_Comma]
    private static let lettered = Set(places.values)
    /// The list names its keys by their place on a US keyboard. This finds that place for the letter a key types here.
    /// Where a US keyboard has a letter and this one has none, no key of the list is meant.
    static func place(_ code: Int, typing typed: String?) -> Int {
        guard let typed else { return code }
        return places[typed.lowercased()] ?? (lettered.contains(code) ? -1 : code)
    }
    static func place(_ code: Int, _ flags: NSEvent.ModifierFlags) -> Int {
        flags.isDisjoint(with:[.command,.control]) ? code : place(code,typing:letter(code,command:flags.contains(.command)))
    }
}

/// The key that opens the list from any app.
struct Shortcut: Codable, Equatable {
    /// A place on the keyboard. Negative when no key is set.
    var code: Int
    /// Carbon modifiers.
    var flags: Int

    /// ⇧⌘V, as in most clipboard tools.
    static let standard = Shortcut(code:kVK_ANSI_V,flags:shiftKey | cmdKey)
    static let off = Shortcut(code:-1,flags:0)
    var isOff: Bool { code < 0 }

    private static let held: [(Int,NSEvent.ModifierFlags,String)] = [(controlKey,.control,"⌃"),(optionKey,.option,"⌥"),(shiftKey,.shift,"⇧"),(cmdKey,.command,"⌘")]
    private static let functions = [kVK_F1,kVK_F2,kVK_F3,kVK_F4,kVK_F5,kVK_F6,kVK_F7,kVK_F8,kVK_F9,kVK_F10,kVK_F11,kVK_F12,kVK_F13,kVK_F14,kVK_F15,
                                    kVK_F16,kVK_F17,kVK_F18,kVK_F19,kVK_F20]
    private static let named: [Int:String] = [kVK_Space:"Space",kVK_Return:"↩",kVK_ANSI_KeypadEnter:"⌤",kVK_Tab:"⇥",kVK_Delete:"⌫",kVK_ForwardDelete:"⌦",
                                              kVK_Escape:"esc",kVK_LeftArrow:"←",kVK_RightArrow:"→",kVK_UpArrow:"↑",kVK_DownArrow:"↓",
                                              kVK_Home:"↖",kVK_End:"↘",kVK_PageUp:"⇞",kVK_PageDown:"⇟"]
    /// The four choices that settings held before any key could be chosen.
    private static let earlier = ["⌃⌥V":Shortcut(code:kVK_ANSI_V,flags:controlKey | optionKey),"⇧⌘V":standard,
                                  "⌃⌘V":Shortcut(code:kVK_ANSI_V,flags:controlKey | cmdKey),"끔":off]

    init(code: Int, flags: Int) {
        self.code = code
        self.flags = flags
    }
    init(code: Int, _ pressed: NSEvent.ModifierFlags) {
        self.init(code:code,flags:Self.held.reduce(0) { pressed.contains($1.1) ? $0 | $1.0 : $0 })
    }
    init(from decoder: Decoder) throws {
        if let name = try? decoder.singleValueContainer().decode(String.self) {
            guard let known = Self.earlier[name] else {
                throw DecodingError.dataCorrupted(DecodingError.Context(codingPath:decoder.codingPath,debugDescription:"Not a key"))
            }
            self = known
            return
        }
        let box = try decoder.container(keyedBy:CodingKeys.self)
        code = min(127,max(-1,try box.decode(Int.self,forKey:.code)))
        flags = try box.decode(Int.self,forKey:.flags) & (controlKey | optionKey | shiftKey | cmdKey)
    }

    static func marks(_ flags: Int) -> String { held.filter { flags & $0.0 != 0 }.map(\.2).joined() }
    static func marks(_ pressed: NSEvent.ModifierFlags) -> String { held.filter { pressed.contains($0.1) }.map(\.2).joined() }
    var label: String {
        guard !isOff else { return "끔" }
        let key = Self.named[code] ?? Self.functions.firstIndex(of:code).map { "F\($0+1)" } ?? Keyboard.letter(code)?.uppercased() ?? "키 \(code)"
        return Self.marks(flags) + key
    }
    /// Why this key should not open the list, or nil when it may.
    var refusal: String? {
        if isOff || Self.functions.contains(code) { return nil }
        let strong = flags & (cmdKey | controlKey | optionKey)
        // ⇧ and ⌥ type letters, and macOS 15 gives such keys to no app.
        if strong == 0 || strong == optionKey { return "⌘나 ⌃와 함께 누르세요." }
        if flags == cmdKey { return "⌘와 키 하나는 앱마다 쓰는 단축키입니다. ⇧, ⌥, ⌃ 가운데 하나를 더하세요." }
        return nil
    }
    /// macOS itself uses this key, for a screenshot or Spotlight for example, and gets it first.
    var system: Bool {
        var list: Unmanaged<CFArray>?
        guard !isOff, CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String:Any]] else { return false }
        return keys.contains {
            $0[kHISymbolicHotKeyEnabled as String] as? Bool == true && $0[kHISymbolicHotKeyCode as String] as? Int == code
                && $0[kHISymbolicHotKeyModifiers as String] as? Int == flags
        }
    }
}

final class Hotkey {
    private static let signature: OSType = 0x44434C50
    private var handler: EventHandlerRef?
    private var ref: EventHotKeyRef?
    var pressed: () -> Void = {}
    init() {
        var kind = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(),{ _,event,pointer in
            guard let event, let pointer else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),nil,
                                    MemoryLayout<EventHotKeyID>.size,nil,&id) == noErr, id.signature == Hotkey.signature else { return OSStatus(eventNotHandledErr) }
            Unmanaged<Hotkey>.fromOpaque(pointer).takeUnretainedValue().pressed()
            return noErr
        },1,&kind,Unmanaged.passUnretained(self).toOpaque(),&handler)
    }
    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
    /// False when the key could not be taken.
    func install(_ key: Shortcut) -> Bool {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        guard !key.isOff else { return true }
        return RegisterEventHotKey(UInt32(key.code),UInt32(key.flags),EventHotKeyID(signature:Self.signature,id:1),
                                   GetApplicationEventTarget(),0,&ref) == noErr
    }
}

/// A button that takes the next keys pressed as the shortcut. ⌫ turns the shortcut off and esc leaves it as it was.
final class KeyButton: NSButton {
    var key = Shortcut.off { didSet { show() } }
    var chosen: (Shortcut) -> Void = { _ in }
    var refused: (String) -> Void = { _ in }
    /// The old key must not open the list while a new one is being pressed.
    var waits: (Bool) -> Void = { _ in }
    private(set) var waiting = false {
        didSet {
            guard waiting != oldValue else { return }
            waits(waiting)
            show()
        }
    }

    override var acceptsFirstResponder: Bool { true }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self,name:NSWindow.didResignKeyNotification,object:nil)
        if let window { NotificationCenter.default.addObserver(self,selector:#selector(stop),name:NSWindow.didResignKeyNotification,object:window) }
        else { waiting = false }
    }
    override func resignFirstResponder() -> Bool {
        waiting = false
        return super.resignFirstResponder()
    }
    @objc func toggle() {
        waiting.toggle()
        if waiting { window?.makeFirstResponder(self) }
    }
    @objc private func stop() { waiting = false }
    private func show(_ pressed: NSEvent.ModifierFlags = []) {
        title = waiting ? (Shortcut.marks(pressed).isEmpty ? "키를 누르세요" : Shortcut.marks(pressed) + "…") : key.label
        setAccessibilityLabel("기록 여는 단축키, " + title)
    }
    // ⌘ keys come here before the menus see them.
    override func performKeyEquivalent(with event: NSEvent) -> Bool { waiting ? take(event) : super.performKeyEquivalent(with:event) }
    override func keyDown(with event: NSEvent) { if !waiting || !take(event) { super.keyDown(with:event) } }
    override func flagsChanged(with event: NSEvent) {
        if waiting { show(event.modifierFlags) }
        super.flagsChanged(with:event)
    }
    private func take(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        let made = Shortcut(code:Int(event.keyCode),event.modifierFlags)
        if made.flags == 0, made.code == kVK_Escape { waiting = false; return true }
        if made.flags == 0, made.code == kVK_Delete || made.code == kVK_ForwardDelete {
            waiting = false
            chosen(.off)
            return true
        }
        if let reason = made.refusal { refused(reason); return true }
        waiting = false
        chosen(made)
        return true
    }
}

struct KeyField: NSViewRepresentable {
    @Binding var key: Shortcut
    var refused: (String) -> Void = { _ in }
    var waits: (Bool) -> Void = { _ in }
    func makeNSView(context: Context) -> KeyButton {
        let button = KeyButton(title:"",target:nil,action:#selector(KeyButton.toggle))
        button.target = button
        button.bezelStyle = .rounded
        button.toolTip = "눌러서 바꾸기 · ⌫로 끄기 · esc로 취소"
        button.key = key
        return button
    }
    func updateNSView(_ button: KeyButton, context: Context) {
        button.chosen = { key = $0 }
        button.refused = refused
        button.waits = waits
        if button.key != key { button.key = key }
    }
}
