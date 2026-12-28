import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Pressing ⌘V in another app needs a permission. macOS 27 renamed it. From 27.3 people add the app to a list
/// and can let it into chosen apps only.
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
    /// How to allow it, for the settings. The list of macOS 27.3 starts empty and does not say what to do.
    var steps: String {
        perApp ? "시스템 설정의 ‘\(name)’에서 목록 아래 ＋를 눌러 DachsClip을 고르고 ‘시스템 보호 기능 오버라이드’를 누르세요. ‘앱 선택’을 누르면 고른 앱에만 붙여넣습니다. ⌘V를 대신 누르는 데만 씁니다."
            : "시스템 설정의 ‘\(name)’에서 DachsClip을 허용하세요. ⌘V를 대신 누르는 데만 씁니다."
    }

    /// From macOS 27.3 this is true as soon as one app was chosen.
    static var granted: Bool { AXIsProcessTrusted() }
    // New in the macOS 27.3 SDK. Looking them up at run time keeps older SDKs building.
    static func constant(_ name: String) -> CFString? { dlsym(UnsafeMutableRawPointer(bitPattern:-2),name)?.load(as:CFString.self) }
    private static let target = constant("kAXTrustedCheckOptionTargetBundleIdentifier")
    private static let everyApp = constant("kAXTrustedCheckTargetAllApplications")
    /// Asks about one app, or about all of them with nil.
    private static func allows(_ bundle: String?) -> Bool {
        guard let target, let everyApp else { return granted }
        return AXIsProcessTrustedWithOptions([target:bundle.map { $0 as CFString } ?? everyApp] as CFDictionary)
    }
    /// Only chosen apps were allowed.
    static var limited: Bool { limited(granted,allows) }
    static func limited(_ granted: Bool, _ allows: (String?) -> Bool) -> Bool { granted && !allows(nil) }
    /// This app was left out, so ⌘V may not arrive there.
    static func leavesOut(_ bundle: String?) -> Bool { leavesOut(bundle,granted,allows) }
    static func leavesOut(_ bundle: String?, _ granted: Bool, _ allows: (String?) -> Bool) -> Bool {
        guard let bundle, limited(granted,allows) else { return false }
        return !allows(bundle)
    }

    static func request() {
        var ask: [CFString:Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue():true]
        // Without this nothing is asked once a single app is allowed.
        if let target, let everyApp { ask[target] = everyApp }
        _ = AXIsProcessTrustedWithOptions(ask as CFDictionary)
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
