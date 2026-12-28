import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI
import UniformTypeIdentifiers

final class ClipPanel: NSPanel {
    private let interactive: Bool
    override var canBecomeKey: Bool { interactive }
    override var canBecomeMain: Bool { false }
    init(_ model: ClipModel, interactive: Bool = true) {
        self.interactive = interactive
        super.init(contentRect:CGRect(origin:.zero,size:RootView.size),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        title = "DachsClip"
        isFloatingPanel = true
        isOpaque = false
        isReleasedWhenClosed = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.transient,.ignoresCycle]
        animationBehavior = .none
        let view = NSHostingView(rootView:RootView(model:model,live:interactive))
        view.sizingOptions = []
        contentView = view
        setContentSize(RootView.size)
    }
    func place() {
        guard let area = Screen.pointer?.visibleFrame else { center(); return }
        setFrameOrigin(CGPoint(x:round(area.midX-frame.width/2),y:round(area.midY-frame.height/2+max(0,area.height-frame.height)*0.07)))
    }
    func focusSearch() {
        func find(_ view: NSView) -> FindField? { view as? FindField ?? view.subviews.lazy.compactMap(find).first }
        guard let contentView, let field = find(contentView), field.currentEditor() == nil else { return }
        makeFirstResponder(field)
        // A field that gets the keys selects all it holds, and the next letter would replace the search.
        if let editor = field.currentEditor() { editor.selectedRange = NSRange(location:(editor.string as NSString).length,length:0) }
    }
    /// Part of a text is selected, in the search or in the preview, and ⌘C means that part.
    var selecting: Bool {
        if let editor = firstResponder as? NSTextView { return editor.selectedRange().length > 0 }
        return (firstResponder as? NSView)?.accessibilitySelectedText()?.isEmpty == false
    }
    /// A click in the preview takes the keys from the search. Typing gives them back.
    func typing(_ flags: NSEvent.ModifierFlags) {
        if flags.isDisjoint(with:[.command,.control]), !(firstResponder is NSTextView) { focusSearch() }
    }
}

enum Screen {
    static var pointer: NSScreen? { NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation,$0.frame,false) } ?? .main }
}

@main
final class DachsClip: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private var model: ClipModel!
    private var watcher: Watcher!
    private var panel: ClipPanel!
    private var settings: NSWindow?
    private var item: NSStatusItem?
    private let hotkey = Hotkey()
    private var monitor: Any?
    private var toastPanel: NSPanel?
    private var timers = [Timer]()
    private var rest: DispatchWorkItem?
    private var pressure: DispatchSourceMemoryPressure?
    private var updates: AnyCancellable?
    private var updateDot: UpdateDot?
    private var idle: Timer?
    /// A closed list keeps its pictures and its search this long, for when it is opened again right away.
    private static let grace = 90.0

    static func main() {
        // Writing to a helper that has quit must fail, not end the app.
        signal(SIGPIPE,SIG_IGN)
        if CommandLine.arguments.contains(WordReader.flag) { WordReader.serve() }
        let app = NSApplication.shared, delegate = DachsClip()
        app.setActivationPolicy(.accessory)
        app.mainMenu = editingMenu()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
    /// Never shown. Text fields and file dialogs take their editing keys from here.
    static func editingMenu() -> NSMenu {
        let menu = NSMenu(), edit = NSMenu(title:"편집"), window = NSMenu(title:"윈도우")
        for (title,action,key) in [("실행 취소",Selector(("undo:")),"z"),("실행 복귀",Selector(("redo:")),"Z"),("오려두기",#selector(NSText.cut(_:)),"x"),
                                   ("복사하기",#selector(NSText.copy(_:)),"c"),("붙여넣기",#selector(NSText.paste(_:)),"v"),("전체 선택",#selector(NSText.selectAll(_:)),"a")] {
            edit.addItem(withTitle:title,action:action,keyEquivalent:key)
        }
        window.addItem(withTitle:"닫기",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        for part in [edit,window] { menu.addItem(withTitle:part.title,action:nil,keyEquivalent:"").submenu = part }
        return menu
    }
    private static func argument(_ name: String) -> String? {
        let all = CommandLine.arguments
        return all.firstIndex(of:name).flatMap { $0+1 < all.count ? all[$0+1] : nil }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--check") { Checks.run(Self.argument("--check")); exit(0) }
        if let out = Self.argument("--render-demo") { Demo.render(URL(fileURLWithPath:out,isDirectory:true)); return }
        // A trial run has its own folder, key, settings and pasteboard, and never touches the real ones.
        let trial = Self.argument("--trial")
        if trial == nil, !makeRoom() { NSApp.terminate(nil); return }
        let id = VaultKey.service + (trial == nil ? "" : ".trial")
        let store = trial == nil ? UserDefaults.standard : UserDefaults(suiteName:id) ?? .standard
        let board = trial.map { NSPasteboard(name:NSPasteboard.Name("dachsclip.trial." + ($0 as NSString).lastPathComponent)) } ?? .general
        let folder = trial.map { URL(fileURLWithPath:$0,isDirectory:true) }
            ?? URL.applicationSupportDirectory.appendingPathComponent("DachsClip",isDirectory:true)
        var problem: String?
        var vault: Vault?
        do { vault = try Vault.open(folder.appendingPathComponent("history",isDirectory:true),service:id) }
        catch VaultKey.Failure.keychain(let status) {
            problem = "키체인을 열지 못해 저장한 기록을 불러오지 못했습니다(오류 \(status)). 지금부터 복사한 것은 앱을 끌 때까지만 남습니다"
        } catch { problem = "기록 폴더를 열지 못했습니다. 지금부터 복사한 것은 앱을 끌 때까지만 남습니다 · " + error.localizedDescription }

        model = ClipModel(history:History(vault:vault),board:board,store:store)
        if let problem { model.warning = problem }
        panel = ClipPanel(model)
        panel.delegate = self
        watcher = Watcher(board)
        watcher.excluded = { [weak self] in Set(self?.model.prefs.excluded ?? []) }
        watcher.found = { [weak self] in self?.model.take($0) }
        watcher.refused = { [weak self] in self?.toast("50MB보다 크거나 읽지 못한 항목이라 기록하지 않았습니다") }
        model.wrote = { [weak self] in self?.watcher.skip($0) }
        model.close = { [weak self] in self?.hide() }
        model.toast = { [weak self] in self?.toast($0) }
        model.openSettings = { [weak self] in self?.showSettings() }
        model.openUpdates = { [weak self] in self?.showSettings(updates:true) }
        model.focus = { [weak self] in DispatchQueue.main.async { self?.panel.focusSearch() } }
        model.openMenu = { [weak self] in DispatchQueue.main.async { self?.popMenu() } }
        model.open = { $0.forEach { NSWorkspace.shared.open($0) } }
        model.reveal = { NSWorkspace.shared.activateFileViewerSelecting($0) }
        model.export = { [weak self] in self?.export($0,$1) }
        model.press = { done in
            // Give the app underneath a moment to become the key window again.
            DispatchQueue.main.asyncAfter(deadline:.now()+0.06) { Paster.press(done) }
        }
        model.leftOut = {
            guard let app = NSWorkspace.shared.frontmostApplication, app != .current, ControlPermission.leavesOut(app.bundleIdentifier) else { return nil }
            return app.localizedName ?? app.bundleIdentifier
        }
        model.changed = { [weak self] old in self?.apply(old) }
        model.queueChanged = { [weak self] _ in DispatchQueue.main.async { self?.markItem() } }
        model.choosingKey = { [weak self] choosing in
            guard let self else { return }
            if choosing { _ = self.hotkey.install(.off) } else { self.installKey() }
        }
        hotkey.pressed = { [weak self] in self?.open() }
        monitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            guard let self, self.panel.isVisible, event.window === self.panel else { return event }
            let editor = self.panel.firstResponder as? NSTextView
            let used = self.model.key(Keyboard.place(Int(event.keyCode),event.modifierFlags),event.modifierFlags,composing:editor?.hasMarkedText() == true,
                                      editing:self.panel.selecting,repeated:event.isARepeat)
            if !used, self.model.draft == nil { self.panel.typing(event.modifierFlags) }
            return used ? nil : event
        }
        NSApp.appearance = model.prefs.look.appearance
        makeItem()
        checkAccess()
        installKey()
        if model.prefs.pauseEnded() { model.prefs.resume() }
        if !model.prefs.paused { watcher.start() }
        checkBoard()
        model.readMissing()
        let permission = Timer.scheduledTimer(withTimeInterval:3,repeats:true) { [weak self] _ in
            guard let self, self.panel.isVisible || self.settings?.isVisible == true || !self.model.access else { return }
            self.checkAccess()
            self.checkBoard()
        }
        permission.tolerance = 1
        let prune = Timer.scheduledTimer(withTimeInterval:3600,repeats:true) { [weak self] _ in
            guard let self, self.model.history.prune(self.model.prefs.keeping) > 0 else { return }
            self.model.refresh()
        }
        prune.tolerance = 600
        // Checked against the clock, because a timer stands still while the Mac sleeps.
        let resume = Timer.scheduledTimer(withTimeInterval:15,repeats:true) { [weak self] _ in self?.resumeIfDue() }
        resume.tolerance = 5
        timers = [permission,prune,resume]
        // When the Mac runs short of memory, a closed list gives up at once what it would have kept for a while.
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask:[.warning,.critical],queue:.main)
        pressure.setEventHandler { [weak self] in self?.model.rest() }
        pressure.resume()
        self.pressure = pressure
        if let problem = UserDefaults.standard.string(forKey:"lastUpdateError") {
            // Shown apart from the status, which the first automatic check replaces.
            model.updater.lastFailure = "지난 업데이트 실패 · " + problem
            UserDefaults.standard.removeObject(forKey:"lastUpdateError")
        }
        updates = model.updater.$available.combineLatest(model.updater.$staged).receive(on:RunLoop.main).sink { [weak self] available,staged in
            self?.markUpdate(available != nil || staged)
            self?.waitForIdle(staged)
        }
        model.updater.probe()
        model.updater.schedule(model.prefs.autoUpdate)
        let first = !store.bool(forKey:"launched")
        store.set(true,forKey:"launched")
        // After an update the app comes back the way it was: in the menu bar, with no window in the way.
        if CommandLine.arguments.contains(UpdatePackage.relaunchFlag) { toast("DachsClip \(UpdatePackage.current) 업데이트 완료") }
        else if first && trial == nil { open() }
    }
    /// Two copies would record everything twice and write over each other's files.
    private func makeRoom() -> Bool {
        let others = NSRunningApplication.runningApplications(withBundleIdentifier:VaultKey.service).filter { $0 != .current && !$0.isTerminated }
        guard let other = others.first else { return true }
        let alert = NSAlert()
        alert.messageText = "DachsClip이 이미 실행 중입니다"
        alert.informativeText = "둘을 함께 켜면 같은 기록을 두 번 남깁니다. 실행 중인 것은 여기에 있습니다.\n" + ((other.bundleURL?.path ?? "") as NSString).abbreviatingWithTildeInPath
        alert.addButton(withTitle:"그것을 끝내고 열기")
        alert.addButton(withTitle:"취소")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        others.forEach { $0.terminate() }
        let end = Date()+10
        while others.contains(where:{ !$0.isTerminated }), Date() < end { RunLoop.main.run(until:Date()+0.05) }
        return others.allSatisfy(\.isTerminated)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { if model != nil { show() }; return true }
    func applicationWillTerminate(_ notification: Notification) {
        guard let model else { return }
        // What was just copied is on disk before the app is gone.
        model.history.settle()
        model.updater.installOnQuit()
    }

    private func checkAccess() {
        let access = ControlPermission.granted, limited = access && ControlPermission.limited
        if model.access != access { model.access = access }
        if model.limited != limited { model.limited = limited }
    }
    private func checkBoard() {
        guard #available(macOS 15.4,*) else { return }
        let text = BoardAccess.warning(watcher.board.accessBehavior)
        if let text { if model.warning != text, model.dismissed != text { model.warning = text } }
        else if let old = model.warning, BoardAccess.all.contains(old) { model.warning = nil }
    }
    private func apply(_ old: Preferences) {
        let now = model.prefs
        if now.key != old.key { installKey() }
        if now.look != old.look { NSApp.appearance = now.look.appearance }
        if now.readImages && !old.readImages { model.readMissing() }
        if now.paused != old.paused { if now.paused { watcher.stop() } else { watcher.start() } }
        if now.autoUpdate != old.autoUpdate { model.updater.schedule(now.autoUpdate) }
        if now.keeping != old.keeping, model.history.prune(now.keeping) > 0 { model.refresh() }
        markItem()
    }

    private func installKey() {
        let key = model.prefs.key
        let note = !hotkey.install(key) ? "\(key.label)를 쓸 수 없습니다. 다른 앱이 쓰고 있을 수 있습니다. 다른 키를 고르세요."
            : key.system ? "macOS가 \(key.label)를 쓰고 있습니다. 시스템 설정의 키보드 단축키에서 끄거나 다른 키를 고르세요." : ""
        if model.keyNote != note { model.keyNote = note }
    }

    // MARK: - Windows

    private func open() {
        if !model.queue.isEmpty { model.pasteNext(); return }
        if panel.isVisible { hide() } else { show() }
    }
    private func show() {
        rest?.cancel()
        rest = nil
        checkAccess()
        model.show()
        panel.place()
        panel.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self] in if self?.model.draft == nil { self?.panel.focusSearch() } }
    }
    private func popMenu() {
        guard panel.isVisible, model.draft == nil, let view = panel.contentView else { return }
        let height = view.bounds.height, down = min(110,height)
        ActionItem.menu(model.actions(model.subjects)).popUp(positioning:nil,at:CGPoint(x:380,y:view.isFlipped ? down : height-down),in:view)
    }
    private func export(_ data: Data, _ type: String) {
        let before = NSWorkspace.shared.frontmostApplication, panel = NSSavePanel()
        if let type = UTType(type) { panel.allowedContentTypes = [type] }
        let time = DateFormatter()
        time.locale = Locale(identifier:"en_US_POSIX")
        time.dateFormat = "yyyy-MM-dd HH.mm.ss"
        panel.nameFieldStringValue = "DachsClip " + time.string(from:Date())
        NSApp.activate()
        let chosen = panel.runModal() == .OK ? panel.url : nil
        before?.activate()
        guard let chosen else { return }
        do { try data.write(to:chosen,options:.atomic); toast("저장했습니다") }
        catch { toast("저장하지 못했습니다 · " + error.localizedDescription) }
    }
    private func hide() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        model.hidden()
        let later = DispatchWorkItem { [weak self] in self?.model.rest() }
        rest = later
        DispatchQueue.main.asyncAfter(deadline:.now()+Self.grace,execute:later)
    }
    func windowDidResignKey(_ notification: Notification) {
        if notification.object as? NSWindow === panel { hide() }
    }
    private func showSettings(updates: Bool = false) {
        if settings == nil {
            let window = NSWindow(contentRect:CGRect(origin:.zero,size:SettingsView.size),styleMask:[.titled,.closable],backing:.buffered,defer:false)
            window.title = "DachsClip 설정"
            window.isReleasedWhenClosed = false
            settings = window
        }
        // Made again each time, so that counts and the login item are current.
        settings?.contentView = NSHostingView(rootView:SettingsView(model:model,updates:updates))
        if settings?.isVisible != true { settings?.center() }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }
    private func toast(_ text: String) {
        toastPanel?.orderOut(nil)
        let label = Text(text).font(.system(size:13)).lineLimit(2).multilineTextAlignment(.center).padding(.horizontal,16).padding(.vertical,10)
            .background(Color.paper,in:RoundedRectangle(cornerRadius:10)).overlay(RoundedRectangle(cornerRadius:10).strokeBorder(Color.line))
        let size = NSHostingController(rootView:label).sizeThatFits(in:CGSize(width:492,height:200))
        let hud = NSPanel(contentRect:CGRect(x:0,y:0,width:size.width.rounded(.up),height:size.height.rounded(.up)),
                          styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        hud.backgroundColor = .clear
        hud.isOpaque = false
        hud.level = .popUpMenu
        hud.ignoresMouseEvents = true
        hud.hidesOnDeactivate = false
        hud.isReleasedWhenClosed = false
        hud.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.transient,.ignoresCycle]
        let view = NSHostingView(rootView:label)
        view.sizingOptions = []
        hud.contentView = view
        if let area = Screen.pointer?.visibleFrame { hud.setFrameOrigin(CGPoint(x:area.midX-hud.frame.width/2,y:area.maxY-100)) }
        hud.orderFrontRegardless()
        NSAccessibility.post(element:NSApp as Any,notification:.announcementRequested,userInfo:[.announcement:text,.priority:NSAccessibilityPriorityLevel.medium.rawValue])
        toastPanel = hud
        DispatchQueue.main.asyncAfter(deadline:.now()+2.8) { hud.orderOut(nil) }
    }

    // MARK: - Menu bar

    private func makeItem() {
        let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(pressItem(_:))
        item.button?.sendAction(on:[.leftMouseUp,.rightMouseUp])
        self.item = item
        markItem()
    }
    private func markItem() {
        guard let button = item?.button else { return }
        let paused = model.prefs.paused, left = model.queue.count
        button.image = NSImage(systemSymbolName:"doc.on.clipboard",accessibilityDescription:"DachsClip")
        button.appearsDisabled = paused
        button.imagePosition = .imageLeading
        button.title = left > 0 ? " \(left)" : ""
        button.toolTip = "DachsClip" + (paused ? " · 기록 멈춤" + (model.prefs.pausedUntil.map { "(\($0.formatted(date:.omitted,time:.shortened))까지)" } ?? "") : "") + (model.prefs.key.isOff ? "" : " · \(model.prefs.key.label)") + " · 우클릭으로 메뉴 열기"
    }
    @objc private func pressItem(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        guard event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true else {
            if panel.isVisible { hide() } else { show() }
            return
        }
        hide()
        item?.menu = makeMenu()
        sender.performClick(nil)
        item?.menu = nil
    }
    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, _ object: Any? = nil, to target: NSMenu? = nil) {
            let entry = (target ?? menu).addItem(withTitle:title,action:action,keyEquivalent:"")
            entry.target = self
            entry.representedObject = object
        }
        if let version = model.updater.pendingVersion {
            add("새 버전 \(version) 설치 후 재시작",#selector(installUpdate))
            menu.items.last?.isEnabled = !model.updater.installing
            menu.addItem(.separator())
        }
        if !model.queue.isEmpty {
            add("다음 항목 붙여넣기 (\(model.queue.count)개 남음)",#selector(nextItem))
            add("하나씩 붙여넣기 끝내기",#selector(endQueue))
            menu.addItem(.separator())
        }
        add("기록 열기",#selector(openList))
        add("새 글 쓰기",#selector(composeText))
        // For the hand that is on the mouse: the latest clips and the kept ones, without opening the list.
        let clips = model.history.clips
        for (title,some) in [("최근 기록",Array(clips.prefix(10))),("고정한 기록",Array(clips.filter(\.pinned).prefix(20)))] where !some.isEmpty {
            let list = NSMenu(title:title)
            for clip in some {
                add(clip.brief(),#selector(pasteClip(_:)),clip.id,to:list)
                list.items.last?.image = NSImage(systemSymbolName:clip.kind.symbol,accessibilityDescription:clip.kind.name)
                // macOS 27 hides symbols in menus. These tell an image from a text of the same name.
                if #available(macOS 27,*) { list.items.last?.preferredImageVisibility = .visible }
            }
            menu.addItem(withTitle:title,action:nil,keyEquivalent:"").submenu = list
        }
        menu.addItem(.separator())
        add(model.prefs.paused ? "기록 다시 시작" : "기록 멈추기",#selector(togglePause))
        if !model.prefs.paused { add("1시간만 멈추기",#selector(pauseHour)) }
        menu.addItem(.separator())
        add("설정…",#selector(openSettings))
        menu.addItem(.separator())
        let help = NSMenu(title:"도움말")
        add("DachsClip 사용 설명서",#selector(openLink(_:)),ProjectLink.repository.appendingPathComponent("blob/main/README.md"),to:help)
        add("웹사이트",#selector(openLink(_:)),ProjectLink.website,to:help)
        add("GitHub",#selector(openLink(_:)),ProjectLink.repository,to:help)
        help.addItem(.separator())
        add("문제 신고 및 기능 제안",#selector(openLink(_:)),ProjectLink.issues,to:help)
        add("후원하기",#selector(openLink(_:)),ProjectLink.sponsor,to:help)
        menu.addItem(withTitle:"도움말",action:nil,keyEquivalent:"").submenu = help
        add("DachsClip에 관하여",#selector(about))
        add("업데이트 확인…",#selector(checkUpdates))
        menu.addItem(.separator())
        add("DachsClip 종료",#selector(quit))
        return menu
    }
    @objc private func nextItem() { model.pasteNext() }
    @objc private func pasteClip(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let clip = model.history.clips.first(where:{ $0.id == id }) else { return }
        model.paste([clip])
    }
    @objc private func endQueue() { model.endQueue() }
    @objc private func openList() { show() }
    @objc private func composeText() { if model.draft == nil { model.compose() }; show() }
    @objc private func togglePause() {
        if model.prefs.paused { model.prefs.resume() } else { model.prefs.pause() }
        toast(model.prefs.paused ? "기록을 멈췄습니다" : "다시 기록합니다")
    }
    @objc private func pauseHour() {
        model.prefs.pause(until:Date()+3600)
        toast("1시간 동안 기록하지 않습니다")
    }
    private func resumeIfDue() {
        guard model.prefs.pauseEnded() else { return }
        model.prefs.resume()
        toast("다시 기록합니다")
    }
    @objc private func openSettings() { showSettings() }
    @objc private func openLink(_ sender: NSMenuItem) { if let url = sender.representedObject as? URL { NSWorkspace.shared.open(url) } }
    @objc private func about() { AboutPanel.show() }
    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: - Updates

    @objc private func checkUpdates() {
        showSettings(updates:true)
        model.updater.check()
    }
    /// The settings show the progress, and the reason when this copy cannot be replaced.
    @objc private func installUpdate() {
        showSettings(updates:true)
        model.updater.update()
    }
    private func markUpdate(_ known: Bool) {
        guard let button = item?.button, known != (updateDot != nil) else { return }
        if !known { updateDot?.removeFromSuperview(); updateDot = nil; return }
        let dot = UpdateDot()
        dot.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(dot)
        NSLayoutConstraint.activate([dot.widthAnchor.constraint(equalToConstant:6),dot.heightAnchor.constraint(equalToConstant:6),
                                     dot.topAnchor.constraint(equalTo:button.topAnchor,constant:3),dot.trailingAnchor.constraint(equalTo:button.trailingAnchor,constant:-2)])
        updateDot = dot
    }
    /// An update found by the automatic check is put in place when nobody is at the Mac and a restart loses nothing.
    private func waitForIdle(_ waiting: Bool) {
        guard waiting != (idle != nil) else { return }
        idle?.invalidate()
        idle = nil
        guard waiting else { return }
        let timer = Timer(timeInterval:30,repeats:true) { [weak self] _ in
            guard let self, self.model.updater.waitingForIdle, self.model.restartsQuietly, !self.panel.isVisible, self.settings?.isVisible != true,
                  Self.idleTime() >= 300 else { return }
            self.model.updater.install()
        }
        timer.tolerance = 10
        RunLoop.main.add(timer,forMode:.common)
        idle = timer
    }
    private static func idleTime() -> TimeInterval {
        guard let any = CGEventType(rawValue:~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:any)
    }
}

/// On the menu bar icon while a newer version is known.
private final class UpdateDot: NSView {
    override init(frame: NSRect) { super.init(frame:frame); wantsLayer = true }
    required init?(coder: NSCoder) { nil }
    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func updateLayer() {
        layer?.cornerRadius = 3
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = NSColor.controlAccentColor.cgColor }
    }
}
