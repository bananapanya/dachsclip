import Foundation

struct Keeping: Equatable {
    /// 0 keeps clips for good.
    var days = 30
    /// 0 sets no limit.
    var megabytes = 1024
}

/// The clips in memory, newest first, in step with the files. Used from the main thread, except where noted. Files are written in order on `disk`.
final class History {
    private(set) var clips = [Clip]()
    private(set) var damaged = 0
    private let vault: Vault?
    private let disk = DispatchQueue(label:"dachsclip.disk",qos:.utility)
    private let index = DispatchQueue(label:"dachsclip.index",qos:.userInitiated)
    /// Guards what other threads read: `words`, `awake` and `loose`.
    private let lock = NSLock()
    /// Each clip as the search reads it. Twice the size of the text itself, so it is kept only while the list is in use.
    private var words = [UUID:[[UInt16]]]()
    private var awake = false
    /// Counts the changes to clips, so that `warm` does not keep what it read from an older one.
    private var changes = 0
    /// Payloads when there is no vault to keep them in.
    private var loose = [UUID:Payload]()
    /// The last write that failed, for example on a full disk.
    var failed: (Error) -> Void = { _ in }

    /// False when the history is gone once the app quits.
    var saved: Bool { vault != nil }

    /// Without a vault nothing is written, and the history lasts until the app quits.
    init(vault: Vault?) {
        self.vault = vault
        guard let vault else { return }
        (clips,damaged) = vault.load()
    }

    /// Gets the search ready while the list opens, oldest first. A search that starts meanwhile works its way from the newest.
    func warm() {
        lock.lock()
        let started = awake, seen = changes
        awake = true
        lock.unlock()
        guard !started else { return }
        let all = clips
        index.async { [weak self] in
            for clip in all.reversed() {
                guard let self else { return }
                self.lock.lock()
                // These clips are as they were when the list opened. Once one has changed, the search reads the rest itself.
                let current = self.awake && self.changes == seen, wanted = self.words[clip.id] == nil
                self.lock.unlock()
                guard current else { return }
                guard wanted else { continue }
                let made = Search.fields(clip)
                self.lock.lock()
                if self.awake && self.changes == seen { self.words[clip.id] = made }
                self.lock.unlock()
            }
        }
    }
    /// Lets go of what only the search needs. It is made again when the list opens.
    func rest() {
        lock.lock()
        awake = false
        words.removeAll()
        lock.unlock()
    }
    var indexed: Int { lock.lock(); defer { lock.unlock() }; return words.count }

    func fields(_ clip: Clip) -> [[UInt16]] {
        lock.lock()
        if let known = words[clip.id] { lock.unlock(); return known }
        lock.unlock()
        let made = Search.fields(clip)
        lock.lock()
        words[clip.id] = made
        lock.unlock()
        return made
    }
    private func forget(_ id: UUID) { lock.lock(); words[id] = nil; changes += 1; lock.unlock() }

    private func write(_ clip: Clip, _ payload: Payload? = nil) {
        guard let vault else {
            if let payload { lock.lock(); loose[clip.id] = payload; lock.unlock() }
            return
        }
        disk.async { [weak self] in
            do { try vault.save(clip,payload) }
            catch { DispatchQueue.main.async { self?.failed(error) } }
        }
    }
    /// Waits for earlier writes, so a clip that was just taken can be pasted at once.
    func payload(_ clip: Clip) -> Payload? { clip.kind == .file ? [] : payload(clip.id) }
    /// From any thread.
    func payload(_ id: UUID) -> Payload? {
        guard let vault else { lock.lock(); defer { lock.unlock() }; return loose[id] }
        return disk.sync { try? vault.payload(id) }
    }
    func settle() { disk.sync { } }

    /// The same content moves to the top instead of appearing twice.
    @discardableResult
    func add(_ captured: Captured) -> Clip {
        var clip = captured.clip
        if let index = clips.firstIndex(where:{ $0.digest == clip.digest }) {
            let old = clips.remove(at:index)
            clip.id = old.id
            clip.created = old.created
            clip.copies = old.copies+1
            clip.pinned = old.pinned
            clip.name = old.name
            clip.scanned = old.scanned
            if clip.kind == .image { clip.text = old.text }
            forget(clip.id)
        }
        clips.insert(clip,at:0)
        write(clip,captured.payload)
        return clip
    }
    func update(_ id: UUID, _ change: (inout Clip) -> Void) {
        guard let index = clips.firstIndex(where:{ $0.id == id }) else { return }
        change(&clips[index])
        forget(id)
        write(clips[index])
    }
    /// Changes the text of a clip in place. Its formatting belonged to the old text and goes.
    /// When another clip already holds the new text, the two become one.
    func rewrite(_ id: UUID, _ text: String) -> Bool {
        guard var clip = clips.first(where:{ $0.id == id }) else { return false }
        let made = Board.capture(text)
        clip.kind = made.clip.kind
        clip.text = text
        clip.digest = made.clip.digest
        clip.bytes = made.clip.bytes
        if let twin = clips.first(where:{ $0.id != id && $0.digest == clip.digest }) {
            clip.pinned = clip.pinned || twin.pinned
            clip.name = clip.name ?? twin.name
            drop([twin.id])
        }
        guard let index = clips.firstIndex(where:{ $0.id == id }) else { return false }
        clips[index] = clip
        forget(id)
        write(clip,made.payload)
        return true
    }
    func touch(_ id: UUID, _ now: Date = Date()) {
        guard let index = clips.firstIndex(where:{ $0.id == id }) else { return }
        var clip = clips.remove(at:index)
        clip.used = now
        clips.insert(clip,at:0)
        write(clip)
    }
    /// Removes the files right away. The caller may keep the returned data to undo.
    @discardableResult
    func remove(_ id: UUID) -> Captured? {
        guard let index = clips.firstIndex(where:{ $0.id == id }) else { return nil }
        let clip = clips[index]
        let kept = payload(clip)
        drop([id])
        return Captured(clip:clip,payload:kept ?? [])
    }
    func restore(_ removed: Captured) {
        guard !clips.contains(where:{ $0.digest == removed.clip.digest }) else { return }
        let index = clips.firstIndex { $0.used < removed.clip.used } ?? clips.count
        clips.insert(removed.clip,at:index)
        write(removed.clip,removed.payload)
    }
    private func drop(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        clips.removeAll { ids.contains($0.id) }
        lock.lock()
        for id in ids { words[id] = nil; loose[id] = nil }
        changes += 1
        lock.unlock()
        guard let vault else { return }
        disk.async { ids.forEach(vault.remove) }
    }
    func clear(pinned: Bool) { drop(Set(clips.filter { pinned || !$0.pinned }.map(\.id))) }

    var bytes: Int { clips.reduce(0) { $0 + $1.bytes } }
    /// Pinned clips never leave on their own.
    @discardableResult
    func prune(_ keeping: Keeping, now: Date = Date()) -> Int {
        var gone = Set<UUID>()
        if keeping.days > 0 {
            let edge = now.addingTimeInterval(-Double(keeping.days)*86400)
            for clip in clips where !clip.pinned && clip.used < edge { gone.insert(clip.id) }
        }
        if keeping.megabytes > 0 {
            var total = clips.filter { !gone.contains($0.id) }.reduce(0) { $0 + $1.bytes }
            for clip in clips.reversed() where total > keeping.megabytes << 20 {
                guard !clip.pinned, gone.insert(clip.id).inserted else { continue }
                total -= clip.bytes
            }
        }
        drop(gone)
        return gone.count
    }

    /// Newest first. The other keyboard layout is tried only when the words as typed find nothing.
    func find(_ query: Query, where allowed: (Clip) -> Bool = { _ in true }) -> [Clip] {
        let shown = clips.filter(allowed)
        guard !query.isEmpty else { return shown }
        let direct = shown.filter { Search.matches(query,fields($0)) }
        return direct.isEmpty ? shown.filter { Search.matches(query,fields($0),other:true) } : direct
    }
}
