import AppKit
import Carbon.HIToolbox
import SwiftUI

enum Scope: Hashable, CaseIterable {
    case all, pinned, kind(Kind)
    static var allCases: [Scope] { [.all,.pinned] + Kind.allCases.map(Scope.kind) }
    var name: String {
        switch self {
        case .all: return "전체"
        case .pinned: return "고정"
        case .kind(let kind): return kind.name
        }
    }
    func allows(_ clip: Clip) -> Bool {
        switch self {
        case .all: return true
        case .pinned: return clip.pinned
        case .kind(let kind): return clip.kind == kind
        }
    }
}

final class ClipModel: ObservableObject {
    @Published private(set) var shown = [Clip]()
    @Published private(set) var text = ""
    @Published var scope = Scope.all { didSet { if scope != oldValue { refresh(reset:true) } } }
    @Published var selected: UUID?
    /// Clips chosen together, in the order they were chosen.
    @Published private(set) var marked = [UUID]()
    /// Clips waiting for the open key, one paste each.
    @Published private(set) var queue = [UUID]() { didSet { queueChanged(queue.count) } }
    @Published var message = ""
    @Published var warning: String?
    @Published var access = false
    /// Only chosen apps take a paste, which macOS 27.3 made possible.
    @Published var limited = false
    /// While this is set the list waits and the keys belong to the text.
    @Published var draft: Draft?
    /// Why the key that opens the list may not work.
    @Published var keyNote = ""
    @Published var prefs: Preferences { didSet { if prefs != oldValue { prefs.save(store); changed(oldValue) } } }

    let updater = ClipUpdater()
    let history: History
    let board: NSPasteboard
    private let store: UserDefaults
    private(set) var query = Query("")
    private var undoable = [Captured]()
    let reader = WordReader()
    /// Images whose words are being read.
    private var reading = Set<UUID>()
    /// True while the list is closed. Nobody sees it then, so it is not kept up to date.
    private var asleep = false
    /// What is shown of each clip for this search. Finding the place in a very long text takes a while,
    /// and the list is drawn again with every key, so each is worked out once and kept until the list changes.
    private var drawn = (title:[UUID:String](),content:[UUID:String](),start:[UUID:String]())
    /// How large each clip is, by its content. Counting the letters of a very long text takes a tenth of a second.
    private var sizes = [String:String]()
    /// A clip of the queue is on the pasteboard and ⌘V is still to come.
    private var pressing = false
    /// The warning that was closed by hand.
    private(set) var dismissed: String?

    var close: () -> Void = {}
    var openSettings: () -> Void = {}
    var openUpdates: () -> Void = {}
    /// Gives the keys back to the search once a draft is done.
    var focus: () -> Void = {}
    var openMenu: () -> Void = {}
    var open: ([URL]) -> Void = { _ in }
    var reveal: ([URL]) -> Void = { _ in }
    /// Asks where to put an image. Takes its data and pasteboard type.
    var export: (Data, String) -> Void = { _,_ in }
    var toast: (String) -> Void = { _ in }
    /// Presses ⌘V in the app that was in front all along.
    var press: (@escaping () -> Void) -> Void = { $0() }
    /// The name of the app in front when it is not among the chosen ones.
    var leftOut: () -> String? = { nil }
    var wrote: (Int?) -> Void = { _ in }
    var changed: (Preferences) -> Void = { _ in }
    var queueChanged: (Int) -> Void = { _ in }
    /// Told while a new key is being chosen, so that the old one does not open the list instead.
    var choosingKey: (Bool) -> Void = { _ in }

    init(history: History, board: NSPasteboard, store: UserDefaults) {
        self.history = history
        self.board = board
        self.store = store
        prefs = Preferences.load(store)
        history.failed = { [weak self] in self?.warning = "기록을 저장하지 못했습니다 · " + $0.localizedDescription }
        // Told once and not at every start, unless there are more of them.
        if history.damaged > store.integer(forKey:Self.damaged) { warning = "읽지 못한 기록 \(history.damaged)개가 있습니다" }
        else { store.set(history.damaged,forKey:Self.damaged) }
        history.prune(prefs.keeping)
        refresh(reset:true)
    }

    private static let damaged = "damagedSeen"
    func dismiss() {
        dismissed = warning
        warning = nil
        store.set(history.damaged,forKey:Self.damaged)
    }

    /// Nothing is lost when the app quits now: no text half written, no queue, and a history that is on disk.
    var restartsQuietly: Bool { draft == nil && queue.isEmpty && history.saved }
    var current: Clip? { shown.first { $0.id == selected } }
    /// What ↩ acts on.
    var subjects: [Clip] {
        marked.isEmpty ? [current].compactMap { $0 } : marked.compactMap { id in history.clips.first { $0.id == id } }
    }

    // MARK: - List

    func show() {
        asleep = false
        history.warm()
        if draft != nil { refresh(); return }
        text = ""
        query = Query("")
        message = ""
        marked = []
        scope = .all
        history.prune(prefs.keeping)
        refresh(reset:true)
    }
    func hidden() {
        undoable = []
        asleep = true
        drawn = ([:],[:],[:])
        sizes = [:]
    }
    /// Lets go of what only an open list needs: small pictures and the search's copy of every text.
    func rest() {
        guard asleep else { return }
        Pictures.shared.rest()
        history.rest()
    }
    func search(_ value: String) {
        guard value != text else { return }
        text = value
        query = Query(value)
        message = ""
        refresh(reset:true)
    }
    func refresh(reset: Bool = false) {
        drawn = ([:],[:],[:])
        // Opening the list refreshes it. Until then a search left in the field would run again for every copy.
        guard !asleep else { return }
        let place = shown.firstIndex { $0.id == selected } ?? 0
        shown = history.find(query,where:scope.allows)
        marked.removeAll { id in !history.clips.contains { $0.id == id } }
        if reset { selected = shown.first?.id }
        else if !shown.contains(where:{ $0.id == selected }) { selected = shown.isEmpty ? nil : shown[min(place,shown.count-1)].id }
    }
    /// The text as the search has read it already, when this is the clip's own text and not its name.
    private func units(_ clip: Clip, _ text: String) -> [UInt16]? { query.isEmpty || text != clip.text ? nil : history.fields(clip)[0] }
    /// One line for the list: of the title, or of the content when a name stands above it.
    func line(_ clip: Clip, content: Bool = false) -> String {
        if let known = (content ? drawn.content : drawn.title)[clip.id] { return known }
        let text = content ? clip.content : clip.title, made = Search.line(text,query,units:units(clip,text))
        if content { drawn.content[clip.id] = made } else { drawn.title[clip.id] = made }
        return made
    }
    /// The part of a text that the preview shows.
    func start(_ clip: Clip) -> String {
        if let known = drawn.start[clip.id] { return known }
        let made = Search.excerpt(clip.text,query,units:units(clip,clip.text))
        drawn.start[clip.id] = made
        return made
    }
    func size(_ clip: Clip) -> String {
        if let known = sizes[clip.digest] { return known }
        let made = clip.size
        sizes[clip.digest] = made
        return made
    }
    func step(_ delta: Int, marking: Bool = false) {
        guard !shown.isEmpty else { return }
        let now = shown.firstIndex { $0.id == selected } ?? 0
        let next = marking ? min(shown.count-1,max(0,now+delta)) : (now+delta+shown.count)%shown.count
        if marking {
            if marked.isEmpty { marked = [shown[now].id] }
            let id = shown[next].id
            // Going back over the last one takes it out again.
            if marked.last == shown[now].id, marked.dropLast().last == id, next != now { marked.removeLast() }
            else if !marked.contains(id) { marked.append(id) }
        }
        selected = shown[next].id
        dropLoneMark()
    }
    /// Moves without going around, for Page Up, Page Down and the two ends.
    func move(to index: Int) {
        guard !shown.isEmpty else { return }
        selected = shown[min(shown.count-1,max(0,index))].id
        dropLoneMark()
    }
    func move(by rows: Int) { move(to:(shown.firstIndex { $0.id == selected } ?? 0)+rows) }
    /// A click without ⌘.
    func choose(_ clip: Clip) {
        selected = clip.id
        dropLoneMark()
    }
    func unmark() { marked = [] }
    /// One chosen clip is the highlighted one. Once the highlight moves on, its number would name a clip that ↩ no longer means.
    private func dropLoneMark() { if marked.count == 1, marked[0] != selected { marked = [] } }
    func toggle(_ clip: Clip) {
        if let index = marked.firstIndex(of:clip.id) {
            marked.remove(at:index)
            // The highlight stays on a clip that ↩ acts on.
            selected = marked.last ?? clip.id
            return
        }
        if marked.isEmpty, let selected, selected != clip.id { marked = [selected] }
        marked.append(clip.id)
        selected = clip.id
    }

    // MARK: - Taking

    func take(_ captured: Captured) {
        let clip = history.add(captured)
        history.prune(prefs.keeping)
        refresh()
        if clip.kind == .image, clip.scanned != true, prefs.readImages { read(clip.id) }
    }
    /// Images whose words were not read yet: the app quit first, or reading was turned off.
    func readMissing() {
        guard prefs.readImages else { return }
        for clip in history.clips where clip.kind == .image && clip.scanned != true { read(clip.id) }
    }
    /// The image is taken from the history only when its turn comes, so a long line of images does not wait in memory.
    private func read(_ id: UUID) {
        guard reading.insert(id).inserted else { return }
        reader.read({ [history] in history.payload(id)?.first?.values.first }) { [weak self] words in
            guard let self else { return }
            self.reading.remove(id)
            guard let words else { return }
            self.history.update(id) { $0.text = words; $0.scanned = true }
            self.refresh()
        }
    }

    // MARK: - Pasting

    @discardableResult
    private func put(_ clip: Clip, plain: Bool) -> Bool {
        // Words in an image are there for the search. Without formatting an image is still an image.
        // The words of a text are at hand even when its file cannot be read.
        guard let payload = history.payload(clip) ?? (clip.isWords ? [] : nil), let change = Board.write(clip,payload,plain:plain && clip.kind != .image,to:board) else {
            fail(clip)
            return false
        }
        wrote(change)
        return true
    }
    private func fail(_ clip: Clip) {
        let reason = clip.kind == .file ? "파일이 옮겨졌거나 지워졌습니다" : "이 기록을 읽지 못했습니다"
        message = reason
        toast(reason)
    }
    /// Closes the list and presses ⌘V, or says how to go on when that is not possible.
    private func deliver(_ done: @escaping () -> Void = {}) {
        close()
        if prefs.paste && access {
            if let note = leftOutNote { toast(note) }
            press(done)
        } else { toast(prefs.paste ? "복사했습니다 · 바로 붙여넣으려면 설정에서 권한을 허용하세요" : "복사했습니다"); done() }
    }
    /// ⌘V is still sent, because macOS may ask about the app at that moment or let the key through.
    private var leftOutNote: String? { leftOut().map { "‘\($0)’ 앱은 허용한 앱이 아닙니다 · 붙지 않으면 ⌘V를 직접 누르세요" } }
    func paste(plain: Bool = false) { paste(subjects,plain:plain) }
    func paste(_ clips: [Clip], plain: Bool = false) {
        switch PastePlan.make(clips) {
        case nil: return
        case .one(let clip):
            guard put(clip,plain:plain) else { return }
        case .text(let text):
            guard let change = Board.write(text:text,to:board) else { message = "클립보드에 쓰지 못했습니다"; return }
            wrote(change)
        case .files(let paths):
            guard let change = Board.write(files:paths,to:board) else { fail(clips[0]); return }
            wrote(change)
        case .series(let clips):
            guard prefs.paste && access else {
                message = "종류가 다른 항목을 한 번에 붙여넣으려면 권한이 필요합니다"
                return
            }
            clips.reversed().forEach { history.touch($0.id) }
            close()
            if let name = leftOut() { toast("‘\(name)’ 앱은 허용한 앱이 아닙니다 · 붙지 않으면 설정에서 권한을 확인하세요") }
            series(clips[...],plain:plain)
            return
        }
        clips.reversed().forEach { history.touch($0.id) }
        refresh()
        deliver()
    }
    private func series(_ rest: ArraySlice<Clip>, plain: Bool) {
        guard let clip = rest.first else { refresh(); return }
        guard put(clip,plain:plain) else { return }
        press { [weak self] in
            // The app reads the pasteboard when it handles the key, not when the key is sent.
            DispatchQueue.main.asyncAfter(deadline:.now()+0.3) { self?.series(rest.dropFirst(),plain:plain) }
        }
    }
    func copy() {
        let clips = subjects
        guard let plan = PastePlan.make(clips) else { return }
        switch plan {
        case .one(let clip): guard put(clip,plain:false) else { return }
        case .text(let text):
            guard let change = Board.write(text:text,to:board) else { message = "클립보드에 쓰지 못했습니다"; return }
            wrote(change)
        case .files(let paths):
            guard let change = Board.write(files:paths,to:board) else { fail(clips[0]); return }
            wrote(change)
        case .series: message = "종류가 다른 항목은 한 번에 복사하지 못합니다"; return
        }
        close()
        toast("복사했습니다")
    }

    /// The first clip is pasted now. Each press of the open key pastes the next one.
    func startQueue() {
        let clips = subjects
        guard clips.count > 1 else { message = "⇧↑↓로 두 개 이상 고르세요"; return }
        queue = clips.map(\.id)
        pasteNext()
    }
    func pasteNext() {
        // With ⇧⌘ still held the last clip is not pasted yet. The next one would take its place and go in twice.
        guard !pressing, let id = queue.first else { return }
        queue.removeFirst()
        guard let clip = history.clips.first(where:{ $0.id == id }) else { pasteNext(); return }
        guard put(clip,plain:false) else { return }
        history.touch(id)
        refresh()
        let left = queue.count
        close()
        if prefs.paste && access {
            pressing = true
            press { [weak self] in self?.pressing = false }
        }
        if prefs.paste && access, let note = leftOutNote { toast(note + (left > 0 ? " · \(left)개 남음" : "")) }
        else if left > 0 {
            let how = prefs.key.isOff ? "메뉴 막대에서 다음 항목을 붙여넣으세요" : "\(prefs.key.label)로 다음 항목"
            toast((prefs.paste && access ? "" : "⌘V로 붙여넣으세요 · ") + "\(left)개 남음 · \(how)")
        } else { toast(prefs.paste && access ? "모두 붙여넣었습니다" : "마지막 항목입니다 · ⌘V로 붙여넣으세요") }
    }
    func endQueue() { queue = [] }

    // MARK: - Using

    /// Pastes words that are not a clip of their own.
    private func paste(words: String, from clips: [Clip]) {
        guard !words.isEmpty else { message = "붙여넣을 글자가 없습니다"; return }
        guard let change = Board.write(text:words,to:board) else { message = "클립보드에 쓰지 못했습니다"; return }
        wrote(change)
        clips.reversed().forEach { history.touch($0.id) }
        refresh()
        deliver()
    }
    func paste(as recast: Recast) {
        let clips = subjects.filter(\.isWords)
        paste(words:recast.apply(clips.map(\.text).joined(separator:"\n")),from:clips)
    }
    /// Only the words that were read from an image.
    func pasteWords() {
        let clips = subjects.filter { $0.kind == .image && !$0.text.isEmpty }
        guard !clips.isEmpty else {
            let waiting = prefs.readImages && subjects.contains { $0.kind == .image && $0.scanned != true }
            message = waiting ? "이미지 속 글자를 아직 읽고 있습니다" : "이미지에서 읽은 글자가 없습니다"
            return
        }
        paste(words:clips.map(\.text).joined(separator:"\n"),from:clips)
    }
    /// Opens links in the browser and files in their app, or shows the files in Finder.
    func openClips(inFinder: Bool = false) {
        let clips = subjects, paths = clips.flatMap(\.files)
        let files = paths.filter { FileManager.default.fileExists(atPath:$0) }.map { URL(fileURLWithPath:$0) }
        let links = inFinder ? [] : clips.filter { $0.kind == .link }.compactMap { URL(string:$0.text.trimmingCharacters(in:.whitespacesAndNewlines)) }
        guard !(files + links).isEmpty else {
            message = !paths.isEmpty ? "파일이 옮겨졌거나 지워졌습니다" : inFinder ? "파일만 Finder에서 볼 수 있습니다" : "링크와 파일만 열 수 있습니다"
            return
        }
        close()
        if inFinder { reveal(files) } else { open(links + files) }
    }
    func saveImage() {
        guard let clip = current, clip.kind == .image else { message = "이미지만 파일로 저장합니다"; return }
        guard let item = history.payload(clip)?.first?.first else { fail(clip); return }
        close()
        export(item.value,item.key)
    }

    /// The clips that a right click on this one acts on.
    func targets(_ clip: Clip) -> [Clip] { marked.contains(clip.id) ? subjects : [clip] }
    func aim(_ clip: Clip) {
        if !marked.contains(clip.id) { marked = [] }
        selected = clip.id
    }
    /// What can be done with these clips. Each action works on `subjects`.
    func actions(_ clips: [Clip]) -> [[ClipAction]] {
        guard let first = clips.first else { return [] }
        let one = clips.count == 1, words = clips.allSatisfy(\.isWords), pasting = prefs.paste && access
        var send = [ClipAction(title:pasting ? "붙여넣기" : "복사",key:"↩") { [weak self] in self?.paste() }]
        if words { send.append(ClipAction(title:pasting ? "서식 없이 붙여넣기" : "서식 없이 복사",key:"⇧↩") { [weak self] in self?.paste(plain:true) }) }
        if clips.contains(where:{ $0.kind == .image && !$0.text.isEmpty }) {
            send.append(ClipAction(title:pasting ? "이미지 속 글자 붙여넣기" : "이미지 속 글자 복사",key:"⌘T") { [weak self] in self?.pasteWords() })
        }
        if words {
            send.append(ClipAction(title:pasting ? "바꿔서 붙여넣기" : "바꿔서 복사",more:Recast.allCases.filter { $0.fits(clips) }.map { recast in
                ClipAction(title:recast.rawValue) { [weak self] in self?.paste(as:recast) }
            }))
        }
        if pasting { send.append(ClipAction(title:"복사만 하기",key:"⌘C") { [weak self] in self?.copy() }) }
        var use = [ClipAction]()
        if clips.contains(where:{ $0.kind == .link || $0.kind == .file }) { use.append(ClipAction(title:"열기",key:"⌘O") { [weak self] in self?.openClips() }) }
        if clips.contains(where:{ $0.kind == .file }) { use.append(ClipAction(title:"Finder에서 보기",key:"⇧⌘O") { [weak self] in self?.openClips(inFinder:true) }) }
        if one, first.kind == .image { use.append(ClipAction(title:"파일로 저장…",key:"⌘S") { [weak self] in self?.saveImage() }) }
        var change = [ClipAction]()
        if one { change.append(ClipAction(title:first.isWords ? "고치기…" : "이름 붙이기…",key:"⌘E") { [weak self] in self?.edit() }) }
        else if words { change.append(ClipAction(title:"하나로 합치기",key:"⌘J") { [weak self] in self?.merge() }) }
        change.append(ClipAction(title:clips.contains { !$0.pinned } ? "고정" : "고정 풀기",key:"⌘P") { [weak self] in self?.pin() })
        change.append(ClipAction(title:"지우기",key:"⌘⌫") { [weak self] in self?.remove() })
        return [send,use,change].filter { !$0.isEmpty }
    }

    // MARK: - Writing

    func edit() {
        guard let clip = current else { return }
        marked = []
        message = ""
        draft = Draft(clip)
    }
    func compose() {
        marked = []
        message = ""
        draft = Draft()
    }
    func endDraft() {
        draft = nil
        focus()
    }
    func saveDraft() {
        guard let draft, draft.ready else { return }
        if let id = draft.id, history.clips.contains(where:{ $0.id == id }) {
            if let text = draft.newText { _ = history.rewrite(id,text) }
            if draft.renamed { history.update(id) { $0.name = draft.cleanName } }
            refresh()
            if shown.contains(where:{ $0.id == id }) { selected = id }
            message = "저장했습니다"
        } else if let text = draft.text {
            // New, or the clip expired in the meantime. Something written by hand is there to stay.
            let clip = history.add(Board.capture(text))
            history.update(clip.id) { $0.pinned = true; if draft.renamed { $0.name = draft.cleanName } }
            search("")
            scope = .all
            refresh(reset:true)
            message = "저장하고 고정했습니다"
        } else { message = "그 사이에 지워진 기록입니다" }
        endDraft()
    }

    /// Makes one new text of the chosen ones, in the order they were chosen. They stay as they are.
    func merge() {
        let clips = subjects
        guard clips.count > 1, clips.allSatisfy(\.isWords) else { message = "⇧↑↓로 글을 두 개 이상 고르세요"; return }
        let joined = clips.map(\.text).joined(separator:"\n")
        guard joined.utf8.count <= Board.limit else { message = "하나로 합치기에는 너무 큽니다"; return }
        let made = history.add(Board.capture(joined))
        marked = []
        refresh()
        if !shown.contains(where:{ $0.id == made.id }) {
            search("")
            scope = .all
            refresh(reset:true)
        }
        selected = made.id
        message = "\(clips.count)개를 새 글 하나로 합쳤습니다 · 원래 글은 그대로 있습니다"
    }

    // MARK: - Changing

    func pin() {
        let clips = subjects
        guard !clips.isEmpty else { return }
        let on = clips.contains { !$0.pinned }
        for clip in clips { history.update(clip.id) { $0.pinned = on } }
        refresh()
        message = on ? "고정했습니다 · 기간이 지나도 남습니다" : "고정을 풀었습니다"
    }
    func remove() {
        let clips = subjects
        guard !clips.isEmpty else { return }
        undoable = clips.compactMap { history.remove($0.id) }
        queue.removeAll { id in clips.contains { $0.id == id } }
        marked = []
        refresh()
        message = "\(clips.count)개를 지웠습니다 · ⌘Z로 되돌리기"
    }
    func undo() -> Bool {
        guard !undoable.isEmpty else { return false }
        undoable.forEach(history.restore)
        selected = undoable.first?.clip.id
        undoable = []
        refresh()
        message = "되돌렸습니다"
        return true
    }
    func clear() {
        history.clear(pinned:false)
        undoable = []
        queue = queue.filter { id in history.clips.contains { $0.id == id } }
        refresh(reset:true)
    }

    // MARK: - Keys

    /// The rows that fit in the list.
    private static let page = 8
    private static let digits = [kVK_ANSI_1,kVK_ANSI_2,kVK_ANSI_3,kVK_ANSI_4,kVK_ANSI_5,kVK_ANSI_6,kVK_ANSI_7,kVK_ANSI_8,kVK_ANSI_9]
    /// True when the key was used. `editing` means that part of the search text is selected, so ⌘C belongs to it.
    func key(_ code: Int, _ flags: NSEvent.ModifierFlags, composing: Bool = false, editing: Bool = false, repeated: Bool = false) -> Bool {
        let command = flags.contains(.command), shift = flags.contains(.shift), option = flags.contains(.option), control = flags.contains(.control)
        // An open Korean syllable belongs to the input method until it passes the key on.
        if composing && !command { return false }
        if draft != nil {
            switch code {
            case kVK_Return where command, kVK_ANSI_KeypadEnter where command, kVK_ANSI_S where command: if !repeated { saveDraft() }
            case kVK_ANSI_W where command: close()
            case kVK_Escape where !command: endDraft()
            default: return false
            }
            return true
        }
        if command {
            if let index = Self.digits.firstIndex(of:code) {
                if index < shown.count, !repeated { paste([shown[index]],plain:shift) }
                return true
            }
            switch code {
            case kVK_ANSI_C where !editing: if !repeated { copy() }
            case kVK_ANSI_P: if !repeated { pin() }
            case kVK_Delete: if !repeated { remove() }
            case kVK_ANSI_Z where !shift: return undo()
            case kVK_ANSI_Comma: close(); openSettings()
            case kVK_ANSI_W: close()
            case kVK_ANSI_E: if !repeated { edit() }
            case kVK_ANSI_N: if !repeated { compose() }
            case kVK_ANSI_J: if !repeated { merge() }
            case kVK_ANSI_K: if !repeated, current != nil { openMenu() }
            case kVK_ANSI_O: if !repeated { openClips(inFinder:shift) }
            case kVK_ANSI_S: if !repeated { saveImage() }
            case kVK_ANSI_T: if !repeated { pasteWords() }
            case kVK_UpArrow: move(to:0)
            case kVK_DownArrow: move(to:shown.count-1)
            // The search already has the keys. Taken so that the habit does not end in a beep.
            case kVK_ANSI_F: focus()
            default: return false
            }
            return true
        }
        switch code {
        case kVK_UpArrow: step(-1,marking:shift)
        case kVK_DownArrow: step(1,marking:shift)
        // As in Spotlight and most launchers.
        case kVK_ANSI_P where control: step(-1)
        case kVK_ANSI_N where control: step(1)
        case kVK_PageUp: move(by:-Self.page)
        case kVK_PageDown: move(by:Self.page)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            guard !repeated else { return true }
            if option { startQueue() } else { paste(plain:shift) }
        case kVK_Tab:
            let all = Scope.allCases, now = all.firstIndex(of:scope) ?? 0
            scope = all[(now+(shift ? -1 : 1)+all.count)%all.count]
        case kVK_Escape:
            if !marked.isEmpty { marked = [] }
            else if !text.isEmpty { search("") }
            else { close() }
        default: return false
        }
        return true
    }
}
