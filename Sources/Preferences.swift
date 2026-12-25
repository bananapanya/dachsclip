import AppKit
import Carbon.HIToolbox
import ServiceManagement

enum OpenKey: String, Codable, CaseIterable, Identifiable {
    case controlOption = "⌃⌥V", shiftCommand = "⇧⌘V", controlCommand = "⌃⌘V", off = "끔"
    var id: String { rawValue }
    var flags: Int {
        switch self {
        case .controlOption: return controlKey | optionKey
        case .shiftCommand: return shiftKey | cmdKey
        case .controlCommand: return controlKey | cmdKey
        case .off: return 0
        }
    }
}

struct Preferences: Codable, Equatable {
    var key = OpenKey.controlOption
    var days = 30
    var megabytes = 1024
    var paste = true
    var readImages = true
    var paused = false
    /// Nil while paused means until it is turned on again.
    var pausedUntil: Date?
    var excluded = Preferences.secrets
    /// Passwords are copied from these. The list can be changed.
    static let secrets = ["com.1password.1password","com.agilebits.onepassword7","com.bitwarden.desktop","org.keepassxc.keepassxc",
                          "com.apple.Passwords","com.apple.keychainaccess","com.dashlane.dashlanephonefinal","com.lastpass.LastPass",
                          "in.sinew.Enpass-Desktop","com.strongbox.mac.strongbox"]
    init() {}
    /// Field by field, so that one unknown value does not reset the rest.
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy:CodingKeys.self)
        func value<T:Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? box.decodeIfPresent(T.self,forKey:key)) ?? fallback }
        key = value(.key,key)
        days = value(.days,days)
        megabytes = value(.megabytes,megabytes)
        paste = value(.paste,paste)
        readImages = value(.readImages,readImages)
        paused = value(.paused,paused)
        pausedUntil = try? box.decodeIfPresent(Date.self,forKey:.pausedUntil)
        excluded = value(.excluded,excluded)
    }
    mutating func pause(until end: Date? = nil) { (paused,pausedUntil) = (true,end) }
    mutating func resume() { (paused,pausedUntil) = (false,nil) }
    func pauseEnded(_ now: Date = Date()) -> Bool { paused && pausedUntil.map { $0 <= now } ?? false }
    static func load(_ store: UserDefaults) -> Preferences {
        store.data(forKey:"preferences").flatMap { try? JSONDecoder().decode(Preferences.self,from:$0) } ?? Preferences()
    }
    func save(_ store: UserDefaults) { store.set(try? JSONEncoder().encode(self),forKey:"preferences") }
    var keeping: Keeping { Keeping(days:days,megabytes:megabytes) }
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
    /// False when another app holds the key.
    func install(_ key: OpenKey) -> Bool {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        guard key != .off else { return true }
        return RegisterEventHotKey(UInt32(kVK_ANSI_V),UInt32(key.flags),EventHotKeyID(signature:Self.signature,id:1),
                                   GetApplicationEventTarget(),0,&ref) == noErr
    }
}

enum LoginItem {
    static var on: Bool { [.enabled,.requiresApproval].contains(SMAppService.mainApp.status) }
    static var note: String {
        switch SMAppService.mainApp.status {
        case .requiresApproval: return "시스템 설정의 로그인 항목에서 허용하세요."
        case .notFound: return "응용 프로그램 폴더로 옮겨 다시 여세요."
        default: return ""
        }
    }
    static func set(_ on: Bool) -> String {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return note
        } catch { return "변경 실패 · " + error.localizedDescription }
    }
}
