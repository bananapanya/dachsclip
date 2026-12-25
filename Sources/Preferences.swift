import AppKit
import ServiceManagement

/// Light or dark, whatever the Mac is set to.
enum Look: String, Codable, CaseIterable {
    case system, light, dark
    var name: String {
        switch self {
        case .system: return "시스템 설정대로"
        case .light: return "밝게"
        case .dark: return "어둡게"
        }
    }
    var appearance: NSAppearance? { self == .system ? nil : NSAppearance(named:self == .dark ? .darkAqua : .aqua) }
}

struct Preferences: Codable, Equatable {
    var key = Shortcut.standard
    var look = Look.system
    var days = 30
    var megabytes = 1024
    var paste = true
    var readImages = true
    var paused = false
    /// Nil while paused means until it is turned on again.
    var pausedUntil: Date?
    var excluded = Preferences.secrets
    /// Off until someone turns it on. Nothing is fetched unasked.
    var autoUpdate = false
    /// Passwords are copied from these. The list can be changed.
    static let secrets = ["com.1password.1password","com.agilebits.onepassword7","com.bitwarden.desktop","org.keepassxc.keepassxc",
                          "com.apple.Passwords","com.apple.keychainaccess","com.dashlane.dashlanephonefinal","com.lastpass.LastPass",
                          "in.sinew.Enpass-Desktop","com.strongbox.mac.strongbox","me.proton.pass.electron","com.nordsec.nordpass",
                          "com.callpod.keepermac.lite","com.outercorner.Secrets"]
    init() {}
    /// Field by field, so that one unknown value does not reset the rest.
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy:CodingKeys.self)
        func value<T:Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? box.decodeIfPresent(T.self,forKey:key)) ?? fallback }
        key = value(.key,key)
        look = value(.look,look)
        days = value(.days,days)
        megabytes = value(.megabytes,megabytes)
        paste = value(.paste,paste)
        readImages = value(.readImages,readImages)
        paused = value(.paused,paused)
        pausedUntil = try? box.decodeIfPresent(Date.self,forKey:.pausedUntil)
        excluded = value(.excluded,excluded)
        autoUpdate = value(.autoUpdate,autoUpdate)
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
