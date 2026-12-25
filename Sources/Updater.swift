import AppKit

// The same updater as DachsDeck has, under this app's names, so that every Dachs app updates alike. Keep the two in step.
// The release pipeline already signs and notarizes both the DMG and the app.
// Never execute a URL from release metadata or mount an unverified disk image.
enum UpdatePackage {
    static let repository = "bananapanya/dachsclip"
    static let identity = "com.bananapanya.dachsclip"
    static let current = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "0.0.0"
    static let developer = "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"G7SMGDV27G\""
    struct Release:Decodable {
        let tag_name:String
        let draft:Bool
        let prerelease:Bool
        let assets:[Asset]
        struct Asset:Decodable { let name:String; let size:Int }
        func newer(than current:String) throws -> String? {
            guard tag_name.first == "v", !draft, !prerelease else { throw Failure.metadata }
            let version = String(tag_name.dropFirst())
            guard UpdatePackage.valid(version) else { throw Failure.metadata }
            guard version.compare(current,options:.numeric) == .orderedDescending else { return nil }
            guard assets.contains(where:{ $0.name == "DachsClip-\(version).dmg" && (1...104_857_600).contains($0.size) }) else {
                throw Failure.metadata
            }
            return version
        }
    }
    enum Failure:LocalizedError {
        case metadata, signed, mount, location, version
        var errorDescription:String? {
            switch self {
            case .metadata: return "정식 릴리스 정보를 확인할 수 없습니다."
            case .signed: return "개발자 서명 또는 macOS 검증을 통과하지 못했습니다."
            case .mount: return "다운로드한 디스크 이미지를 열 수 없습니다."
            case .location: return "서명된 정식 앱을 쓰기 가능한 응용 프로그램 폴더에서 실행하세요."
            case .version: return "업데이트 버전 또는 macOS 요구 사항을 확인하세요."
            }
        }
    }
    static func valid(_ version:String) -> Bool {
        let parts = version.components(separatedBy:".")
        return parts.count == 3 && parts.allSatisfy { part in
            (1...6).contains(part.count) && part.utf8.allSatisfy { (48...57).contains($0) }
        }
    }
    static func run(_ path:String, _ args:[String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath:path)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }
    static func trusted(_ file:URL, image:Bool = false) -> Bool {
        let requirement = developer + (image ? "" : " and identifier \"\(identity)\"")
        return run("/usr/bin/codesign",["--verify","--strict","--all-architectures","-R","="+requirement,file.path])
    }
    static func validate(_ app:URL, version:String) throws {
        guard valid(version), version.compare(current,options:.numeric) == .orderedDescending,
              (try app.resourceValues(forKeys:[.isSymbolicLinkKey])).isSymbolicLink == false,
              trusted(app), run("/usr/sbin/spctl",["--assess","--type","execute",app.path]) else { throw Failure.signed }
        let plist = try Data(contentsOf:app.appendingPathComponent("Contents/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from:plist,format:nil) as? [String:Any]
        let os = ProcessInfo.processInfo.operatingSystemVersion
        guard info?["CFBundleIdentifier"] as? String == identity,
              info?["CFBundleShortVersionString"] as? String == version,
              let minimum = info?["LSMinimumSystemVersion"] as? String,
              minimum.compare("\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",options:.numeric) != .orderedDescending else {
            throw Failure.version
        }
    }
    // Checked before downloading too, so a copy that can never be replaced does not download every day.
    static func installable(_ app:URL = Bundle.main.bundleURL) -> Bool {
        let fm = FileManager.default
        let apps = fm.urls(for:.applicationDirectory,in:[.localDomainMask,.userDomainMask])
        return apps.contains(where:{ $0.standardizedFileURL.path == app.deletingLastPathComponent().standardizedFileURL.path })
            && fm.isWritableFile(atPath:app.deletingLastPathComponent().path) && trusted(app)
    }
    static func stage(_ download:URL, version:String) throws -> URL {
        let app = Bundle.main.bundleURL
        guard installable(app) else { throw Failure.location }
        return try unpack(download,version:version,near:app)
    }

    static func unpack(_ download:URL, version:String, near app:URL) throws -> URL {
        let fm = FileManager.default
        let folder = try fm.url(for:.itemReplacementDirectory,in:.userDomainMask,appropriateFor:app,create:true)
        let image = folder.appendingPathComponent("release.dmg")
        let mount = folder.appendingPathComponent("volume")
        let staged = folder.appendingPathComponent("DachsClip.app")
        var ready = false
        defer {
            try? fm.removeItem(at:image)
            if !ready { try? fm.removeItem(at:staged) }
            // Never remove a mount point recursively.
            _ = rmdir(mount.path)
            if !ready { _ = rmdir(folder.path) }
        }
        try fm.moveItem(at:download,to:image)
        guard trusted(image,image:true),
              run("/usr/sbin/spctl",["--assess","--type","open","--context","context:primary-signature",image.path]) else {
            throw Failure.signed
        }
        try fm.createDirectory(at:mount,withIntermediateDirectories:false)
        guard run("/usr/bin/hdiutil",["attach","-readonly","-nobrowse","-noautoopen","-mountpoint",mount.path,image.path]) else {
            throw Failure.mount
        }
        defer { _ = run("/usr/bin/hdiutil",["detach",mount.path]) }
        let source = mount.appendingPathComponent("DachsClip.app")
        guard try source.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink == false else { throw Failure.signed }
        try fm.copyItem(at:source,to:staged)
        try validate(staged,version:version)
        ready = true
        return staged
    }

    // Exchange names on the same volume in one operation. Failure keeps the current app intact.
    static func exchange(_ app:URL, staged:URL, version:String) throws {
        try validate(staged,version:version)
        // The bundle on disk may have been replaced by a newer version while this one was running.
        let plist = try Data(contentsOf:app.appendingPathComponent("Contents/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from:plist,format:nil) as? [String:Any]
        guard let installed = info?["CFBundleShortVersionString"] as? String,
              installed.compare(version,options:.numeric) != .orderedDescending else { throw Failure.version }
        guard trusted(app), renamex_np(app.path,staged.path,UInt32(RENAME_SWAP)) == 0 else { throw Failure.location }
    }

    static let relaunchFlag = "--updated"
    // Opens the app again once this process is gone. Two copies at once would compete for the same keys.
    // The path and process number are passed as arguments and never become part of the script.
    static func relaunch(_ app:URL, after pid:pid_t = getpid()) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath:"/bin/sh")
        p.arguments = ["-c","n=0; while kill -0 \"$1\" 2>/dev/null; do n=$((n+1)); [ $n -gt 150 ] && exit 1; sleep 0.2; done; exec /usr/bin/open -g \"$2\" --args \"$3\"",
                       "sh",String(pid),app.path,relaunchFlag]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        return true
    }
}

final class ClipUpdater:ObservableObject {
    // Result shown after "현재 버전 {v}"; empty until the first check.
    @Published var status = ""
    @Published var checking = false
    @Published var available:String?
    @Published var staged = false
    @Published var lastFailure:String?
    @Published private(set) var verifying = false
    /// Percent of the download, or nil while the size is unknown.
    @Published private(set) var progress:Int?
    @Published private(set) var installing = false
    // Set when this copy can never replace itself, such as a source build.
    @Published private(set) var blocked:String?
    private var pending:(URL,String)?
    private var replacing:String?
    private var watch:NSKeyValueObservation?
    private var timer:Timer?
    private var retry:Timer?
    private var automatic = false
    private var generation = UUID()
    // Set when someone asked for this update, so it installs as soon as it is verified.
    private var restartWhenReady = false
    private let installer = DispatchQueue(label:"DachsClip.update",qos:.userInitiated)
    private let network = URLSession(configuration:.ephemeral)

    func schedule(_ enabled:Bool) {
        guard enabled != automatic else { return }
        automatic = enabled
        timer?.invalidate()
        retry?.invalidate()
        // Switching automatic checks off keeps an update that is already verified and scheduled.
        if !enabled { if !staged { cancel() }; return }
        let now = Date()
        let last = UserDefaults.standard.object(forKey:"lastUpdateCheck") as? Date ?? .distantPast
        if now.timeIntervalSince(last) >= 86_400 || last > now { check() }
        let first = last > now || now.timeIntervalSince(last) >= 86_400 ? now : last
        timer = Timer(fire:first.addingTimeInterval(86_400),interval:86_400,repeats:true) { [weak self] _ in self?.check() }
        if let timer { RunLoop.main.add(timer,forMode:.common) }
    }
    func cancel() {
        guard !installing else { return }
        generation = UUID()
        restartWhenReady = false
        if let (url,_) = pending { discard(url) }
        checking = false
        pending = nil
        staged = false
        verifying = false
        stopWatching()
        available = nil
        status = ""
    }
    var stagedVersion:String? { staged ? pending?.1 : nil }
    // The version the new-version badge and menu notice refer to.
    var pendingVersion:String? { replacing ?? stagedVersion ?? available }
    // An update found by the automatic check waits for a moment when a restart disturbs nothing.
    var waitingForIdle:Bool { automatic && staged && !installing }
    var badge:String? {
        if replacing != nil { return "설치 중" }
        if let version = stagedVersion { return "\(version) 설치 준비됨" }
        guard let version = available else { return nil }
        return checking ? (verifying ? "검증 중" : downloading) : "새 버전 \(version)"
    }
    private var downloading:String { "다운로드 중" + (progress.map { " \($0)%" } ?? "") }
    /// The result line in the settings. It follows the download and says more than the badge has room for.
    var summary:String {
        guard checking, let version = available else { return status }
        return "새 버전 \(version) " + (verifying ? "검증 중…" : downloading + (progress == nil ? "…" : ""))
    }
    static func percent(_ done:Int64,of total:Int64) -> Int? {
        total > 0 ? Int(min(max(done,0),total) * 100 / total) : nil
    }
    private func stopWatching() {
        watch?.invalidate()
        watch = nil
        progress = nil
    }
    func probe() {
        DispatchQueue.global(qos:.utility).async {
            let reason = UpdatePackage.installable() ? nil : UpdatePackage.Failure.location.localizedDescription
            DispatchQueue.main.async { self.blocked = reason }
        }
    }
    private func discard(_ url:URL) {
        try? FileManager.default.removeItem(at:url)
        _ = rmdir(url.deletingLastPathComponent().path)
    }
    func check() {
        guard !checking, !staged, !installing else { return }
        checking = true
        available = nil
        status = "확인 중…"
        let token = generation
        let endpoint = URL(string:"https://api.github.com/repos/\(UpdatePackage.repository)/releases/latest")!
        network.dataTask(with:endpoint) { data,response,error in
            let result = Result<String?,Error> {
                if let error { throw error }
                guard (response as? HTTPURLResponse)?.statusCode == 200, let data else { throw UpdatePackage.Failure.metadata }
                return try JSONDecoder().decode(UpdatePackage.Release.self,from:data).newer(than:UpdatePackage.current)
            }
            DispatchQueue.main.async {
                guard self.generation == token else { return }
                self.checking = false
                if self.automatic {
                    if case .failure = result { self.retrySoon() }
                    else { UserDefaults.standard.set(Date(),forKey:"lastUpdateCheck") }
                }
                switch result {
                case .success(let version?):
                    self.available = version
                    self.status = "새 버전 \(version)"
                    if self.automatic { self.prepare(version) }
                case .success(nil): self.status = "최신 버전"
                case .failure(let error): self.status = error.localizedDescription
                }
            }
        }.resume()
    }
    // A check that fails at login, before the network is up, is retried within the hour, not the next day.
    private func retrySoon() {
        guard retry?.isValid != true else { return }
        let next = Timer(timeInterval:3600,repeats:false) { [weak self] _ in
            guard let self, self.automatic else { return }
            self.check()
        }
        RunLoop.main.add(next,forMode:.common)
        retry = next
    }
    // One press: download, verify, replace the app and open it again.
    func update() {
        if staged { install(); return }
        guard let version = available, blocked == nil else { return }
        restartWhenReady = true
        // The automatic check may already be downloading it. Then only the restart is added.
        prepare(version)
    }
    // Replaces the app while it runs and restarts only if that worked, so a failure costs nothing.
    func install() {
        guard !installing, let (url,version) = pending else { return }
        installing = true
        pending = nil
        replacing = version
        restartWhenReady = false
        lastFailure = nil
        status = "새 버전 \(version) 설치 중…"
        let app = Bundle.main.bundleURL
        installer.async {
            let result = Result<Void,Error> { try self.replace(app,with:url,version:version) }
            DispatchQueue.main.async {
                self.staged = false
                switch result {
                case .success:
                    // Still marked as installing: nothing else may start before the app quits.
                    if UpdatePackage.relaunch(app) { NSApp.terminate(nil) }
                    else { self.replacing = nil; self.status = "새 버전 \(version) 설치 완료 · DachsClip을 종료한 뒤 다시 여세요" }
                case .failure(let error):
                    self.installing = false
                    self.replacing = nil
                    self.status = ""
                    self.lastFailure = "업데이트 실패 · " + error.localizedDescription
                }
            }
        }
    }
    func prepare(_ version:String) {
        guard !checking, !staged, version == available, UpdatePackage.valid(version) else { return }
        let token = generation
        checking = true
        status = "새 버전 \(version) 다운로드 및 검증 중…"
        let url = URL(string:"https://github.com/\(UpdatePackage.repository)/releases/download/v\(version)/DachsClip-\(version).dmg")!
        let network = self.network
        DispatchQueue.global(qos:.utility).async {
            guard UpdatePackage.installable() else {
                DispatchQueue.main.async {
                    guard self.generation == token else { return }
                    self.checking = false
                    self.restartWhenReady = false
                    self.status = UpdatePackage.Failure.location.localizedDescription
                }
                return
            }
            self.download(url,version:version,token:token,network:network)
        }
    }
    private func download(_ url:URL, version:String, token:UUID, network:URLSession) {
        let task = network.downloadTask(with:url) { file,response,error in
            let result = Result<URL,Error> {
                if let error { throw error }
                guard (response as? HTTPURLResponse)?.statusCode == 200, let file,
                      let size = try file.resourceValues(forKeys:[.fileSizeKey]).fileSize, size <= 104_857_600 else {
                    throw UpdatePackage.Failure.metadata
                }
                DispatchQueue.main.async { if self.generation == token { self.verifying = true } }
                return try UpdatePackage.stage(file,version:version)
            }
            DispatchQueue.main.async {
                guard self.generation == token else {
                    if case .success(let url) = result { self.discard(url) }
                    return
                }
                self.checking = false
                self.verifying = false
                self.stopWatching()
                switch result {
                case .failure(let error):
                    self.restartWhenReady = false
                    self.status = error.localizedDescription
                    if self.automatic && error is URLError { self.retrySoon() }
                case .success(let app):
                    self.pending = (app,version)
                    self.staged = true
                    self.available = nil
                    self.status = "새 버전 \(version) 설치 준비 완료"
                    if self.restartWhenReady { self.install() }
                }
            }
        }
        // Only whole percents reach the interface, however often bytes arrive.
        var shown:Int?
        let watch = task.observe(\.countOfBytesReceived) { [weak self] task,_ in
            let value = Self.percent(task.countOfBytesReceived,of:task.countOfBytesExpectedToReceive)
            DispatchQueue.main.async {
                guard let self, value != shown, self.generation == token, self.checking, !self.verifying else { return }
                shown = value
                self.progress = value
            }
        }
        DispatchQueue.main.async {
            guard self.generation == token, self.checking else { watch.invalidate(); return }
            self.watch = watch
        }
        task.resume()
    }
    func installOnQuit() {
        // Quitting in the middle of an exchange waits for it to end.
        installer.sync {}
        guard let (url,version) = pending else { return }
        do { try replace(Bundle.main.bundleURL,with:url,version:version) }
        catch { UserDefaults.standard.set(error.localizedDescription,forKey:"lastUpdateError") }
    }
    // The old version goes to the Trash. A new version that could not be put in place is deleted.
    private func replace(_ app:URL, with url:URL, version:String) throws {
        do { try UpdatePackage.exchange(app,staged:url,version:version) }
        catch { discard(url); throw error }
        try? FileManager.default.trashItem(at:url,resultingItemURL:nil)
        _ = rmdir(url.deletingLastPathComponent().path)
    }
}
