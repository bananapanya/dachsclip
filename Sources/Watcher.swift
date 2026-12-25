import AppKit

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
        let source = board.string(forType:Board.source)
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
