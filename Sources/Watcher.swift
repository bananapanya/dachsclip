import AppKit

/// macOS can ask before an app reads what another one copied, or refuse. Then copies go missing.
@available(macOS 15.4,*)
enum BoardAccess {
    static func warning(_ behavior: NSPasteboard.AccessBehavior) -> String? {
        switch behavior {
        case .alwaysDeny: return "macOS가 클립보드 읽기를 막고 있어 기록하지 못합니다. 시스템 설정의 ‘다른 앱에서 붙여넣기’에서 DachsClip을 허용하세요"
        // Reported only once macOS has really asked. Until then it is `.default`.
        case .ask: return "macOS가 복사할 때마다 클립보드를 읽어도 되는지 묻습니다. 시스템 설정의 ‘다른 앱에서 붙여넣기’에서 DachsClip을 항상 허용하세요"
        default: return nil
        }
    }
    static let all = [NSPasteboard.AccessBehavior.alwaysDeny,.ask].compactMap(warning)
    static func open() {
        if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard") { NSWorkspace.shared.open(url) }
    }
}

/// macOS sends no notice when something is copied. Every clipboard app compares a counter a few times a second.
final class Watcher {
    let board: NSPasteboard
    private var count: Int
    private var timer: Timer?
    private var left = [(bundle: String, at: Date)]()
    private var token: NSObjectProtocol?
    private let work = DispatchQueue(label:"dachsclip.take",qos:.userInitiated)
    var excluded: () -> Set<String> = { [] }
    var found: (Captured) -> Void = { _ in }
    var refused: () -> Void = {}
    static let interval = 0.4

    init(_ board: NSPasteboard) {
        self.board = board
        count = board.changeCount
    }
    func start() {
        guard timer == nil else { return }
        // What was copied while the app was paused stays out.
        count = board.changeCount
        let timer = Timer(timeInterval:Self.interval,repeats:true) { [weak self] _ in self?.look() }
        timer.tolerance = 0.1
        RunLoop.main.add(timer,forMode:.common)
        self.timer = timer
        token = NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didDeactivateApplicationNotification,object:nil,queue:.main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, let bundle = app.bundleIdentifier else { return }
            self?.left.append((bundle,Date()))
        }
    }
    func stop() {
        timer?.invalidate()
        timer = nil
        if let token { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        token = nil
    }
    /// The app's own writes are not new copies.
    func skip(_ change: Int?) { if let change { count = change } }

    /// Someone may copy in one app and be in the next one before the counter is read.
    static func hidden(_ front: String?, _ left: [(bundle: String, at: Date)], _ source: String?, excluded: Set<String>, now: Date) -> Bool {
        let near = left.filter { now.timeIntervalSince($0.at) < interval*2.5 }.map(\.bundle)
        return !excluded.isDisjoint(with:near + [front,source].compactMap { $0 })
    }
    func look() {
        let now = Date()
        defer { left.removeAll { now.timeIntervalSince($0.at) > 5 } }
        guard board.changeCount != count else { return }
        count = board.changeCount
        let front = NSWorkspace.shared.frontmostApplication
        // macOS can ask about every read. An excluded app is known without one, and most copies do not name their source.
        guard !Self.hidden(front?.bundleIdentifier,left,nil,excluded:excluded(),now:now) else { return }
        let source = board.types?.contains(Board.source) == true ? board.string(forType:Board.source) : nil
        guard !Self.hidden(front?.bundleIdentifier,left,source,excluded:excluded(),now:now) else { return }
        switch Board.read(board) {
        case .nothing: return
        case .tooLarge: refused()
        case .found(var captured):
            if board.types?.contains(Board.remote) == true { captured.clip.app = "다른 기기" }
            else if let source, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:source) {
                captured.clip.bundle = source
                captured.clip.app = FileManager.default.displayName(atPath:url.path).replacingOccurrences(of:".app",with:"")
            } else {
                captured.clip.bundle = front?.bundleIdentifier
                captured.clip.app = front?.localizedName
            }
            work.async { [weak self] in
                let done = Board.finish(captured)
                DispatchQueue.main.async { if let done { self?.found(done) } else { self?.refused() } }
            }
        }
    }
}
