import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Pressing ⌘V in another app needs a permission. macOS 27 renamed it, and from 27.3 people add the app to a list.
struct ControlPermission: Equatable {
    let name: String
    let perApp: Bool
    init(_ major: Int, _ minor: Int = 0) {
        perApp = (major,minor) >= (27,3)
        name = perApp ? "시스템 및 앱 보호 기능 오버라이드" : major >= 27 ? "기기 제어 및 데이터 접근" : "손쉬운 사용"
    }
    static let current: ControlPermission = {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        return ControlPermission(system.majorVersion,system.minorVersion)
    }()
    static var granted: Bool { AXIsProcessTrusted() }
    static func request() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary)
        if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(url) }
    }
}

enum Paster {
    /// Presses ⌘V once the keys that chose the clip are up. Held keys would turn it into another shortcut.
    static func press(tries: Int = 40, _ done: @escaping () -> Void = {}) {
        let held = CGEventSource.flagsState(.combinedSessionState).intersection([.maskCommand,.maskShift,.maskAlternate,.maskControl])
        guard held.isEmpty || tries == 0 else {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.025) { press(tries:tries-1,done) }
            return
        }
        let source = CGEventSource(stateID:.combinedSessionState), key = Keyboard.code(typing:"v") ?? kVK_ANSI_V
        for down in [true,false] {
            let event = CGEvent(keyboardEventSource:source,virtualKey:CGKeyCode(key),keyDown:down)
            event?.flags = .maskCommand
            event?.post(tap:.cgSessionEventTap)
        }
        done()
    }
}

/// What one ↩ does with the chosen clips.
enum PastePlan: Equatable {
    case one(Clip)
    case text(String)
    case files([String])
    /// Kinds that do not fit in one paste go in one after another.
    case series([Clip])

    static func make(_ clips: [Clip]) -> PastePlan? {
        guard let first = clips.first else { return nil }
        if clips.count == 1 { return .one(first) }
        if clips.allSatisfy({ $0.kind == .text || $0.kind == .link }) { return .text(clips.map(\.text).joined(separator:"\n")) }
        if clips.allSatisfy({ $0.kind == .file }) { return .files(clips.flatMap(\.files)) }
        return .series(clips)
    }
}
