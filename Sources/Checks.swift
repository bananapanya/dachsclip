import AppKit
import Carbon.HIToolbox
import CryptoKit

/// Run with `--check`. Uses made-up clips, private pasteboards and a temporary folder. The real clipboard is not read.
enum Checks {
    private static var count = 0
    private static func check(_ value: Bool, _ label: String) {
        guard value else { print("FAIL: " + label); exit(1) }
        count += 1
    }
    private static func wait(_ seconds: Double = 5, _ done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !done() { if Date() > end { return false }; RunLoop.main.run(until:Date()+0.02) }
        return true
    }
    private static let parts: [(String,() -> Void)] = [
        ("search",search),("reading",reading),("vault",vault),("history",history),("pasting",pasting),
        ("keys",keys),("typing",typing),("watching",watching),("words",words),("writing",writing),("using",using),("update",update),("speed",speed),
    ]
    /// All parts, or only the named one. They share nothing, so `test.sh` runs them side by side.
    static func run(_ name: String?) {
        let chosen = parts.filter { name == nil || $0.0 == name }
        guard !chosen.isEmpty else { print("No such part"); exit(2) }
        chosen.forEach { $0.1() }
        print("\(name ?? "all"): \(count) checks passed")
    }

    private static func finds(_ query: String, _ text: String, other: Bool = false) -> Bool {
        Search.matches(Query(query),[Search.normalize(text)],other:other)
    }
    private static func search() {
        for typed in ["ㄱㅎㅇ","ㄱ","기","깋","기호","기회","기획","기획ㅇ","기획아","기획안","신제품기획안","제품 기획","ㅅㅈㅍ 기획","ㅅ제ㅍ"] {
            check(finds(typed,"신제품 기획안"),"\(typed) finds 신제품 기획안")
        }
        for typed in ["ㄱㅎㅂ","기훅","획기","가획","신제품 회의"] { check(!finds(typed,"신제품 기획안"),"\(typed) does not find 신제품 기획안") }
        check(finds("갃","각서") && finds("달","닭") && finds("ㄳ","검색"),"finals of two letters")
        check(!finds("기획안","신제품 기호"),"only the last syllable is open")
        check(finds("HELLO w","Hello, World") && !finds("hellp","Hello"),"Latin letters")
        check(finds("기획안","신제품 기획안".decomposedStringWithCanonicalMapping),"decomposed file names")
        check(Hangul.fromKeys("rlghlrdks") == "기획안" && Hangul.fromKeys("ekfr") == "닭" && Hangul.fromKeys("rkqtdl") == "값이" && Hangul.fromKeys("rkrk") == "가가","keys to Hangul")
        check(Hangul.fromKeys("hello") == nil,"keys that make no syllables")
        check(Hangul.toKeys("ㅗ디ㅣㅐ") == "hello" && Hangul.toKeys("값이") == "rkqtdl" && Hangul.toKeys("와") == "dhk","Hangul to keys")
        check(finds("rlghlr","신제품 기획안",other:true) && !finds("rlghlr","신제품 기획안") && finds("ㅗ디ㅣㅐ","Hello",other:true),"the other input source")
        let long = String(repeating:"가나다 ",count:3000) + "여기에 숨은 기획안이 있다"
        check(finds("ㄱㅎㅇ",long),"a match far into the text")
        let line = Search.line(long,Query("기획안"))
        check(line.hasPrefix("…") && line.contains("기획안") && line.count <= 181,"the line starts near the match")
        check(Search.line("  첫 줄\n\n둘째\t줄 ",Query("")) == "첫 줄 둘째 줄","one line")
        check(Search.marks(Query("ㄱㅎㅇ"),in:"신제품 기획안") == [4..<7] && Search.marks(Query("제품기"),in:"신제품 기획안") == [1..<5],"marks")
        check(Search.marks(Query("신제 제품"),in:"신제품") == [0..<3],"overlapping marks join")
        check(Search.marks(Query("기"),in:"긴 기 기획") == [0..<1,2..<3,4..<5] && Search.marks(Query("lo"),in:"Hello, look") == [3..<5,7..<9]
              && Search.marks(Query("rlghlr"),in:"기획 기획") == [0..<2,3..<5],"every match is marked")
        for count in [0,1,511,512,513,2000,8999,9100] {
            var seen = 0, index = long.startIndex
            while index < long.endIndex, seen < count { seen += Search.normalize(String(long[index])).count; index = long.index(after:index) }
            check(Search.index(in:long,after:count) == index,"the place after \(count) letters")
        }
        let part = Search.excerpt(long,Query("기획안")), whole = Search.excerpt(long,Query(""))
        check(part.hasPrefix("…\n") && part.hasSuffix("여기에 숨은 기획안이 있다") && part.count < 300,"the preview starts near a match far into the text")
        check(whole.count == 4002 && whole.hasPrefix("가나다") && whole.hasSuffix("\n…") && Search.excerpt(long,Query("가나다")) == whole
              && Search.excerpt("짧은 글",Query("글")) == "짧은 글","and from the start otherwise")
        check(Query("  ").isEmpty && finds("",""),"empty search")
        // A match must start on a whole letter: 0x4100 0x0041 holds the bytes of 0x0041 at an odd place.
        check(Term("A").find(in:[0x6100,0x0161]) == nil,"no match between two letters")
    }

    private static func reading() {
        let board = NSPasteboard.withUniqueName()
        func read() -> Captured? { if case .found(let c) = Board.read(board) { return c }; return nil }
        func put(_ values: [NSPasteboard.PasteboardType:Data]) {
            let item = NSPasteboardItem()
            for (type,data) in values { item.setData(data,forType:type) }
            board.clearContents()
            board.writeObjects([item])
        }
        put([.string:Data("안녕".utf8),.rtf:Data("{\\rtf1 hi}".utf8),NSPasteboard.PasteboardType("com.example.private"):Data([1])])
        let text = read()
        check(text?.clip.kind == .text && text?.clip.text == "안녕" && text?.payload.first?.count == 2,"text keeps its formatting and nothing else")
        if let text {
            let other = NSPasteboard.withUniqueName()
            Board.write(text.clip,text.payload,plain:false,to:other)
            check(other.string(forType:.string) == "안녕" && other.data(forType:.rtf) != nil,"written with formatting")
            Board.write(text.clip,text.payload,plain:true,to:other)
            check(other.string(forType:.string) == "안녕" && other.data(forType:.rtf) == nil,"written without formatting")
            other.releaseGlobally()
        }
        for type in ["org.nspasteboard.ConcealedType","org.nspasteboard.TransientType"] {
            put([.string:Data("secret".utf8),NSPasteboard.PasteboardType(type):Data()])
            check(read() == nil,"\(type) is left out")
        }
        put([.string:Data(" \n".utf8)])
        check(read() == nil,"blank text is left out")
        put([.string:Data("https://example.com/a?b=1".utf8)])
        check(read()?.clip.kind == .link,"link")
        check(!Board.isLink("https://example.com 참고") && !Board.isLink("a:b") && !Board.isLink("http://") && Board.isLink("mailto:a@example.com"),"what a link is")
        put([.string:Data(count:Board.limit+1)])
        if case .tooLarge = Board.read(board) { check(true,"large") } else { check(false,"a very large copy is refused") }

        let png = Demo.picture(64,40), tiff = NSBitmapImageRep(data:png)!.tiffRepresentation!
        put([.tiff:tiff])
        let image = read().flatMap(Board.finish)
        check(image?.clip.kind == .image && image?.clip.width == 64 && image?.clip.height == 40,"image size")
        check(image?.payload.first?[NSPasteboard.PasteboardType.png.rawValue] != nil && image?.payload.first?.count == 1,"TIFF is kept as PNG")
        put([.tiff:tiff,.string:Data("표".utf8)])
        check(read()?.clip.kind == .text,"cells with a picture of themselves are text")
        let address = Data("https://example.com/a.png".utf8)
        put([.tiff:tiff,.string:address])
        check(read()?.clip.kind == .image,"an image copied in a browser is an image, not its address")
        put([.tiff:tiff,.string:address,.rtf:Data("{\\rtf1 hi}".utf8)])
        check(read()?.clip.kind == .link,"a cell that holds an address is a link")
        put([.png:Data(),.string:address])
        check(read()?.clip.kind == .link,"an address is kept when its image cannot be read")
        put([.png:Data([1,2,3])])
        check(read().flatMap(Board.finish) == nil,"a broken image is left out")
        if let image {
            Board.write(image.clip,image.payload,plain:false,to:board)
            check(NSImage(pasteboard:board) != nil && board.data(forType:.tiff) != nil && board.data(forType:.png) != nil,"image for old and new apps")
        }
        board.clearContents()
        board.writeObjects([URL(fileURLWithPath:"/Applications") as NSURL,URL(fileURLWithPath:"/System") as NSURL])
        let files = read()
        check(files?.clip.kind == .file && files?.clip.files == ["/Applications","/System"],"files")
        check(Board.write(files:["/nowhere/a"],to:board) == nil && read()?.clip.files.count == 2,"missing files leave the pasteboard alone")
        check(Board.write(files:["/nowhere/a","/System"],to:board) != nil && read()?.clip.files == ["/System"],"files that remain")
        board.releaseGlobally()
    }

    private static func vault() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dachsclip-check-\(UUID().uuidString)",isDirectory:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let home = folder.appendingPathComponent("history",isDirectory:true), key = SymmetricKey(size:.bits256)
        do {
            let vault = try Vault(folder:home,key:key)
            let made = Demo.clips()
            for one in made { try vault.save(one.clip,one.payload) }
            let loaded = vault.load()
            check(loaded.clips.count == made.count && loaded.damaged == 0 && loaded.clips.first?.text == made[0].clip.text,"saved and loaded")
            check(try vault.payload(made[3].clip.id) == made[3].payload,"image data comes back the same")
            var raw = Data()
            for name in try FileManager.default.contentsOfDirectory(atPath:home.path) {
                let file = home.appendingPathComponent(name)
                raw.append(try Data(contentsOf:file))
                let mode = try FileManager.default.attributesOfItem(atPath:file.path)[.posixPermissions] as? Int
                check(mode == 0o600,"only the owner reads the files")
            }
            check(raw.range(of:Data("신제품".utf8)) == nil && raw.range(of:Data("bananapanya".utf8)) == nil && raw.range(of:Data("com.apple".utf8)) == nil,"nothing readable on disk")
            let stranger = try Vault(folder:home,key:SymmetricKey(size:.bits256)).load()
            check(stranger.clips.isEmpty && stranger.damaged == made.count && vault.load().clips.count == made.count,"another key reads nothing and removes nothing")
            // Swap two entries.
            let a = home.appendingPathComponent(made[0].clip.id.uuidString + ".data"), b = home.appendingPathComponent(made[1].clip.id.uuidString + ".data")
            let bytes = try Data(contentsOf:a)
            try Data(contentsOf:b).write(to:a)
            check((try? vault.payload(made[0].clip.id)) == nil,"data moved to another entry is refused")
            try bytes.write(to:a)
            let orphan = home.appendingPathComponent(UUID().uuidString + ".data")
            try Data([1]).write(to:orphan)
            _ = vault.load()
            check(!FileManager.default.fileExists(atPath:orphan.path),"leftover data is removed")

            // The real keychain, under a name of its own.
            let service = "com.bananapanya.dachsclip.check.\(UUID().uuidString)"
            defer { VaultKey.remove(service) }
            let place = folder.appendingPathComponent("kept",isDirectory:true)
            check(try VaultKey.find(service) == nil,"no key yet")
            try Vault.open(place,service:service).save(made[0].clip,made[0].payload)
            check(try Vault.open(place,service:service).load().clips.count == 1,"the key comes back from the keychain")
            VaultKey.remove(service)
            check(try Vault.open(place,service:service).load().clips.isEmpty,"a lost key starts over")
            let aside = try FileManager.default.contentsOfDirectory(atPath:folder.path).filter { $0.hasPrefix("kept-locked-") }
            check(aside.count == 1,"files of a lost key are set aside")
        } catch { check(false,"vault: \(error)") }
    }

    private static func history() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dachsclip-check-\(UUID().uuidString)",isDirectory:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        guard let vault = try? Vault(folder:folder,key:SymmetricKey(size:.bits256)) else { check(false,"vault"); return }
        let h = History(vault:vault)
        h.add(Demo.text("하나","a","a",minutes:3)); h.add(Demo.text("둘","a","a",minutes:2)); h.add(Demo.text("셋","a","a",minutes:1))
        let first = h.clips[2]
        h.update(first.id) { $0.pinned = true }
        let again = h.add(Demo.text("하나","b","b",minutes:0))
        check(h.clips.map(\.text) == ["하나","셋","둘"] && again.id == first.id && again.copies == 2 && again.pinned && again.app == "b","the same text moves up")
        check(h.payload(again)?.first?.values.first == Data("하나".utf8),"payload")
        let gone = h.remove(h.clips[1].id)
        check(h.clips.count == 2 && gone?.payload.isEmpty == false,"removed")
        h.settle()
        check(vault.load().clips.count == 2,"removed from disk")
        if let gone { h.restore(gone) }
        check(h.clips.map(\.text) == ["하나","셋","둘"],"undo puts it back in place")
        h.settle()
        check(vault.load().clips.map(\.text) == ["하나","셋","둘"],"disk follows")

        let day = 86400.0, now = Date()
        h.update(h.clips[0].id) { $0.used = now-40*day }
        h.update(h.clips[2].id) { $0.used = now-40*day }
        check(h.prune(Keeping(days:0,megabytes:0),now:now) == 0,"no limits")
        check(h.prune(Keeping(days:30,megabytes:0),now:now) == 1 && h.clips.map(\.text) == ["하나","셋"],"old clips go and pinned ones stay")
        var big = Demo.text("큰 것","a","a",minutes:0)
        big.clip.bytes = 2 << 20
        h.add(big)
        check(h.prune(Keeping(days:0,megabytes:1),now:now) == 2 && h.clips.map(\.text) == ["하나"],"size limit keeps pinned clips")
        h.add(Demo.text("넷","a","a",minutes:0))
        h.clear(pinned:false)
        check(h.clips.map(\.text) == ["하나"],"clear keeps pinned clips")
        h.settle()
        check(vault.load().clips.count == 1,"cleared from disk")

        let demo = Demo.model()
        check(demo.history.find(Query("ㄱㅎㅇ")).count == 1 && demo.history.find(Query("매출")).first?.kind == .image,"text and words in an image")
        check(demo.history.find(Query("safari.app")).first?.kind == .file && demo.history.find(Query("터미널")).count == 1,"file and app names")
        check(demo.history.find(Query("rlghlr")).count == 1,"falls back to the other input source")
        check(demo.history.indexed == demo.history.clips.count,"a search reads every clip once")
        demo.history.rest()
        check(demo.history.indexed == 0 && demo.history.find(Query("ㄱㅎㅇ")).count == 1,"the search works again after it let go")
        demo.history.rest()
        demo.history.warm()
        check(wait { demo.history.indexed == demo.history.clips.count },"opening the list gets the search ready")
        let edited = demo.history.clips[0].id
        demo.history.update(edited) { $0.name = "바뀐 이름" }
        check(demo.history.find(Query("바뀐 이름")).first?.id == edited,"a changed clip is read again")
        demo.show()
        demo.search("ㄱㅎㅇ")
        demo.hidden()
        let before = demo.shown
        demo.take(Demo.text("기획안 하나 더","a","a",minutes:0))
        check(demo.shown == before && demo.history.clips.count == before.count+8,"a closed list is left alone")
        demo.rest()
        check(demo.history.indexed == 0,"a closed list lets go of the search")
        demo.show()
        check(demo.shown.first?.text == "기획안 하나 더" && demo.text.isEmpty,"opening the list brings it up to date")
        demo.rest()
        check(wait { demo.history.indexed == demo.history.clips.count },"an open list keeps the search")
        demo.board.releaseGlobally()
        let far = String(repeating:"가나다 ",count:3000) + "여기에 숨은 기획안이 있다", long = Demo.model()
        long.take(Demo.text(far,"a","a",minutes:0)); long.show()
        let top = long.shown[0]
        check(long.line(top) == Search.line(far,Query("")) && long.start(top).count == 4002 && long.start(top).hasPrefix("가나다"),"a long text is shown from its start")
        long.search("ㄱㅎㅇ")
        check(long.shown.first == top && long.line(top).hasPrefix("…") && long.line(top).contains("기획안") && long.start(top).hasPrefix("…\n")
              && long.start(top).contains("숨은 기획안"),"the list and the preview follow the search into it")
        long.history.update(top.id) { $0.name = "긴 글" }; long.refresh()
        check(long.line(long.shown[0]) == "긴 글" && long.line(long.shown[0],content:true).contains("기획안"),"what is shown follows a change")
        long.board.releaseGlobally()
        let calendar = Calendar.current, noon = calendar.date(from:DateComponents(year:2026,month:12,day:25,hour:12))!
        let lines = Clip(kind:.text,text:String(repeating:"가나다 ",count:40))
        check(lines.brief(10) == "가나다 가나다 가나…" && Clip(kind:.text,text:" 짧은\n글 ").brief() == "짧은 글","a short line for a menu")
        var sized = Clip(kind:.image,app:"메모")
        (sized.width,sized.height,sized.bytes) = (64,40,2048)
        check(Clip(kind:.text,text:"가\n나").size == "3자 · 2줄" && Clip(kind:.text,text:"가나").size == "2자" && Clip(kind:.link,text:"#fff").size == "RGB 255, 255, 255"
              && Clip(kind:.file,files:["/a","/b"]).size == "파일 2개" && sized.size.hasPrefix("64 × 40 · "),"sizes")
        (sized.created,sized.used,sized.copies) = (noon-7200,noon-30,3)
        check(Preview.facts(sized,now:noon).map(\.0) == ["복사한 곳","크기","마지막 사용","처음 복사","복사 횟수"] && Preview.facts(sized,now:noon)[3].1 == "2시간 전"
              && Preview.facts(Clip(kind:.text,text:"가")).map(\.0) == ["크기","마지막 사용"],"what the preview tells about a clip")
        check(When.text(noon-30,now:noon) == "방금" && When.text(noon-300,now:noon) == "5분 전" && When.text(noon-7200,now:noon) == "2시간 전"
              && When.text(noon-day,now:noon) == "어제" && When.text(noon-10*day,now:noon) == "12월 15일" && When.text(noon-400*day,now:noon) == "2025년 11월 20일","times")
    }

    private static func pasting() {
        let m = Demo.model()
        var presses = [String](), notes = [String](), closed = 0
        m.press = { done in presses.append(m.board.string(forType:.string) ?? m.board.types?.first?.rawValue ?? ""); done() }
        m.toast = { notes.append($0) }
        m.close = { closed += 1 }
        m.show()
        let text = m.shown[0]
        m.paste()
        check(presses == [text.text] && closed == 1,"↩ pastes the first clip")
        m.selected = m.shown[2].id
        let third = m.shown[2]
        m.paste()
        check(presses.last == third.text && m.shown[0].id == third.id,"a pasted clip moves to the top")

        presses = []
        m.show()
        m.step(1,marking:true); m.step(1,marking:true)
        check(m.marked == m.shown.prefix(3).map(\.id),"⇧↓ adds clips in order")
        m.step(-1,marking:true)
        check(m.marked == m.shown.prefix(2).map(\.id),"⇧↑ takes the last one out")
        let joined = m.subjects.map(\.text).joined(separator:"\n")
        m.paste()
        check(presses == [joined],"several texts are one paste")

        presses = []
        m.show()
        let picture = m.shown.first { $0.kind == .image }!, words = m.shown.first { $0.kind == .text }!
        m.selected = picture.id
        m.toggle(words)
        check(m.marked == [picture.id,words.id],"⌘ click keeps the order")
        m.paste()
        check(wait { presses.count == 2 } && presses[1] == words.text,"different kinds go in one after another")
        check(m.history.clips.prefix(2).map(\.id) == [picture.id,words.id],"and move to the top like any pasted clip")
        check(Several.note([picture,words],pasting:true).contains("하나씩") && Several.note([words,words],pasting:true).contains("한 번에 붙여넣")
              && Several.note([words,words],pasting:false).contains("복사합니다"),"what ↩ will do is told beforehand")

        m.show(); m.step(1,marking:true)
        let upper = m.shown[0], lower = m.shown[1]
        m.toggle(lower)
        check(m.marked == [upper.id] && m.selected == upper.id,"taking one out leaves the highlight on a chosen clip")
        m.step(1)
        check(m.marked.isEmpty && m.selected == lower.id,"one chosen clip is let go when the highlight moves on")
        m.toggle(upper); m.choose(m.shown[3])
        check(m.marked == [lower.id,upper.id] && m.selected == m.shown[3].id,"several stay chosen while the highlight moves")

        presses = []; notes = []
        m.show()
        m.step(1,marking:true); m.step(1,marking:true)
        let three = m.subjects
        m.startQueue()
        check(m.queue.count == 2 && presses.count == 1,"the first of the queue is pasted at once")
        m.pasteNext(); m.pasteNext()
        check(m.queue.isEmpty && presses.count == 3 && m.board.string(forType:.string) == three[2].text,"the queue runs in order")
        check(notes.last == "모두 붙여넣었습니다","the end of the queue is announced")
        check(m.history.clips.prefix(3).map(\.id) == three.reversed().map(\.id),"each clip of the queue moves to the top as it is pasted")

        // ⇧⌘ held down: the paste waits for the keys, and the open key is pressed again meanwhile.
        presses = []
        var late: (() -> Void)?
        let press = m.press
        m.press = { done in late = { press(done) } }
        m.show()
        let some = Array(m.shown.filter { $0.kind == .text }.prefix(3)), held = some.map(\.text)
        m.selected = some[0].id; m.toggle(some[1]); m.toggle(some[2])
        m.startQueue(); m.pasteNext(); m.pasteNext()
        check(m.queue.count == 2 && m.board.string(forType:.string) == held[0],"a clip of the queue is not replaced before it is pasted")
        late?(); m.pasteNext(); late?(); m.pasteNext(); late?()
        check(presses == held && m.queue.isEmpty,"each clip of the queue is pasted once")
        m.show(); m.step(1,marking:true); m.startQueue(); late?()
        check(!m.restartsQuietly,"no restart in the middle of a queue")
        m.endQueue()
        check(m.queue.isEmpty,"a queue can be ended")
        m.press = press

        m.leftOut = { "메모" }
        presses = []
        m.show(); m.selected = m.shown.first { $0.kind == .text }!.id; m.paste()
        check(presses.count == 1 && notes.last?.contains("‘메모’") == true,"an app that was left out is named, and ⌘V is still sent")
        m.show(); m.step(1,marking:true); m.startQueue()
        check(notes.last?.contains("‘메모’") == true && notes.last?.contains("1개 남음") == true,"the queue names it too")
        m.endQueue()
        m.leftOut = { nil }

        m.access = false
        presses = []
        m.show(); m.selected = m.shown.first { $0.kind == .text }!.id; m.paste()
        check(presses.isEmpty && notes.last?.contains("권한") == true && m.board.string(forType:.string) == m.shown[0].text,"without permission it is copied")
        m.show(); m.selected = m.shown.first { $0.kind == .file }!.id; m.history.update(m.selected!) { $0.files = ["/nowhere/a"] }; m.refresh()
        let before = m.board.changeCount
        m.paste()
        check(m.board.changeCount == before && m.message.contains("파일"),"a missing file is explained")
        m.board.releaseGlobally()
    }

    private static func keys() {
        let m = Demo.model()
        var presses = 0, closed = 0, settings = 0
        m.press = { presses += 1; $0() }
        m.close = { closed += 1 }
        m.openSettings = { settings += 1 }
        m.show()
        check(m.key(kVK_DownArrow,[]) && m.selected == m.shown[1].id && m.key(kVK_UpArrow,[]) && m.key(kVK_UpArrow,[]) && m.selected == m.shown.last?.id,"arrows go around")
        let fourth = m.shown[3]
        check(m.key(kVK_ANSI_4,.command) && presses == 1 && m.shown[0].id == fourth.id,"⌘4")
        check(m.key(kVK_ANSI_4,.command,repeated:true) && presses == 1,"a held key pastes once")
        check(!m.key(kVK_Return,[],composing:true) && presses == 1,"an open syllable keeps ↩")
        check(!m.key(kVK_ANSI_C,.command,editing:true) && m.key(kVK_ANSI_C,.command),"⌘C copies selected search text first")
        m.show()
        let id = m.shown[0].id, total = m.shown.count
        check(m.key(kVK_ANSI_P,.command) && m.shown[0].pinned && m.key(kVK_ANSI_P,.command) && !m.shown[0].pinned,"⌘P")
        check(!m.key(kVK_ANSI_Z,.command),"⌘Z is left to the search text when nothing was removed")
        check(m.key(kVK_Delete,.command) && m.shown.count == total-1 && m.key(kVK_ANSI_Z,.command) && m.shown[0].id == id,"⌘⌫ and ⌘Z")
        check(m.key(kVK_Tab,[]) && m.scope == .pinned && m.shown.count == 2 && m.key(kVK_Tab,.shift) && m.key(kVK_Tab,.shift) && m.scope == .kind(.file) && m.shown.count == 1,"Tab")
        m.scope = .all
        m.search("ㄱㅎㅇ")
        m.step(1,marking:true)
        closed = 0
        check(m.key(kVK_Escape,[]) && m.marked.isEmpty && m.key(kVK_Escape,[]) && m.text.isEmpty && closed == 0 && m.key(kVK_Escape,[]) && closed == 1,"esc goes back one step at a time")
        check(m.key(kVK_ANSI_Comma,.command) && settings == 1,"⌘,")
        m.show()
        let last = m.shown.count-1
        check(m.key(kVK_ANSI_N,.control) && m.selected == m.shown[1].id && m.key(kVK_ANSI_P,.control) && m.selected == m.shown[0].id,"⌃N and ⌃P")
        check(m.key(kVK_DownArrow,.command) && m.selected == m.shown[last].id && m.key(kVK_PageDown,[]) && m.selected == m.shown[last].id,"⌘↓ goes to the end and stops there")
        check(m.key(kVK_PageUp,[]) && m.selected == m.shown[max(0,last-8)].id && m.key(kVK_UpArrow,.command) && m.selected == m.shown[0].id,"Page Up and ⌘↑")
        check(m.key(kVK_ANSI_F,.command) && !m.key(kVK_ANSI_N,[]) && !m.key(kVK_ANSI_P,[]),"⌘F is taken and letters are typed")
        let pair = Array(m.shown.filter { $0.kind == .text }.prefix(2)), before = m.history.clips.count
        m.scope = .pinned
        m.selected = pair[0].id; m.toggle(pair[1])
        check(m.key(kVK_ANSI_J,.command) && m.history.clips.count == before+1 && m.current?.text == pair.map(\.text).joined(separator:"\n")
              && m.marked.isEmpty && m.shown[0].id == m.selected && m.scope == .all && pair.allSatisfy(m.history.clips.contains),"⌘J makes one new text of several")
        check(m.key(kVK_ANSI_J,.command) && m.history.clips.count == before+1 && !m.message.isEmpty,"⌘J needs more than one")
        m.board.releaseGlobally()

        var prefs = Preferences()
        prefs.days = 7
        let data = try! JSONEncoder().encode(prefs)
        check(try! JSONDecoder().decode(Preferences.self,from:data) == prefs,"settings")
        let odd = try! JSONDecoder().decode(Preferences.self,from:Data(#"{"days":7,"key":"new key"}"#.utf8))
        check(odd == prefs,"one unknown setting leaves the others")
        var dark = Preferences()
        dark.look = .dark
        check(try! JSONDecoder().decode(Preferences.self,from:JSONEncoder().encode(dark)).look == .dark && Look.dark.appearance?.name == .darkAqua && Look.system.appearance == nil
              && (try! JSONDecoder().decode(Preferences.self,from:Data(#"{"look":"purple"}"#.utf8))).look == .system,"light or dark")

        func saved(_ json: String) -> Shortcut { try! JSONDecoder().decode(Preferences.self,from:Data(json.utf8)).key }
        check(Preferences().key == .standard && Shortcut.standard == Shortcut(code:kVK_ANSI_V,[.shift,.command]) && Shortcut.standard.label.hasPrefix("⇧⌘"),"⇧⌘V opens the list")
        check(saved(#"{"key":"⌃⌥V"}"#) == Shortcut(code:kVK_ANSI_V,[.control,.option]) && saved(#"{"key":"⌃⌘V"}"#) == Shortcut(code:kVK_ANSI_V,[.control,.command])
              && saved(#"{"key":"⇧⌘V"}"#) == .standard && saved(#"{"key":"끔"}"#).isOff,"a key chosen in an earlier version is kept")
        var own = Preferences()
        own.key = Shortcut(code:kVK_Space,[.control,.option,.shift,.command])
        check(try! JSONDecoder().decode(Preferences.self,from:JSONEncoder().encode(own)) == own && own.key.label == "⌃⌥⇧⌘Space","any key can be saved")
        own.key = .off
        check(try! JSONDecoder().decode(Preferences.self,from:JSONEncoder().encode(own)).key.isOff && Shortcut.off.label == "끔" && !Shortcut.off.system,"no key")
        check(saved(#"{"key":{"code":9,"flags":-1}}"#) == Shortcut(code:kVK_ANSI_V,[.control,.option,.shift,.command]),"only the four held keys count")
        check(Shortcut(code:kVK_ANSI_V,[]).refusal != nil && Shortcut(code:kVK_ANSI_V,.shift).refusal != nil && Shortcut(code:kVK_ANSI_V,[.option,.shift]).refusal != nil
              && Shortcut(code:kVK_ANSI_C,.command).refusal != nil,"keys that type or belong to apps are refused")
        check(Shortcut.standard.refusal == nil && Shortcut(code:kVK_ANSI_V,[.control,.option]).refusal == nil && Shortcut(code:kVK_ANSI_C,[.option,.command]).refusal == nil
              && Shortcut(code:kVK_F5,[]).refusal == nil && Shortcut(code:kVK_F5,[]).label == "F5" && Shortcut.off.refusal == nil,"keys that may open the list")
        check(Keyboard.code(typing:"v") != nil && Keyboard.letter(Keyboard.code(typing:"v") ?? -1,command:true)?.lowercased() == "v","the key that pastes on this keyboard")
        let hotkey = Hotkey(), rare = Shortcut(code:kVK_F19,[.control,.option,.shift,.command])
        check(hotkey.install(rare) && hotkey.install(.off) && hotkey.install(rare) && hotkey.install(.off),"a key is taken and given back")
        let button = KeyButton(title:"",target:nil,action:nil)
        var waited = [Bool](), chosen = [Shortcut](), refused = 0
        button.waits = { waited.append($0) }
        button.chosen = { chosen.append($0) }
        button.refused = { _ in refused += 1 }
        button.key = .standard
        func press(_ code: Int, _ flags: NSEvent.ModifierFlags) -> Bool {
            button.performKeyEquivalent(with:NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:0,context:nil,
                                                              characters:"",charactersIgnoringModifiers:"",isARepeat:false,keyCode:UInt16(code))!)
        }
        check(button.title == Shortcut.standard.label && !press(kVK_ANSI_B,[.control,.option]) && chosen.isEmpty,"keys pass by until the button is pressed")
        button.toggle()
        check(button.waiting && waited == [true] && button.title == "키를 누르세요","the button waits for a key")
        check(press(kVK_ANSI_V,.command) && refused == 1 && button.waiting && chosen.isEmpty,"a refused key keeps it waiting")
        check(press(kVK_ANSI_B,[.control,.option]) && !button.waiting && waited == [true,false] && chosen == [Shortcut(code:kVK_ANSI_B,[.control,.option])],"the next key is taken")
        button.toggle()
        check(press(kVK_Escape,[]) && !button.waiting && chosen.count == 1,"esc leaves the key as it was")
        button.toggle()
        check(press(kVK_Delete,[]) && chosen.last == .off,"⌫ turns the key off")
        check(Keyboard.place(kVK_ANSI_Q,typing:"a") == kVK_ANSI_A && Keyboard.place(kVK_ANSI_Semicolon,typing:"m") == kVK_ANSI_M && Keyboard.place(kVK_ANSI_Z,typing:";") == -1
              && Keyboard.place(kVK_ANSI_1,typing:"&") == kVK_ANSI_1 && Keyboard.place(kVK_UpArrow,typing:nil) == kVK_UpArrow
              && Keyboard.place(kVK_Return,.command) == kVK_Return && Keyboard.place(kVK_ANSI_P,[]) == kVK_ANSI_P,"⌘ keys go by their letter on other keyboards")
        check(ControlPermission(26).name == "손쉬운 사용" && ControlPermission(27,2).name == "기기 제어 및 데이터 접근" && ControlPermission(27,3).perApp,"permission names")
        check(!ControlPermission(27,2).steps.contains("＋") && ControlPermission(27,3).steps.contains("＋") && ControlPermission(28).steps.contains("＋"),"the steps of macOS 27.3 are told")
        check(ControlPermission.constant("kAXTrustedCheckOptionPrompt") as String? == "AXTrustedCheckOptionPrompt" && ControlPermission.constant("kAXNoSuchConstant") == nil,"a constant is found by its name")
        func reach(_ allowed: [String?], _ granted: Bool = true) -> [Bool] {
            let allows = { (bundle: String?) in allowed.contains(bundle) }
            return [ControlPermission.limited(granted,allows),ControlPermission.leavesOut("a",granted,allows),ControlPermission.leavesOut("b",granted,allows)]
        }
        check(reach([nil]) == [false,false,false] && reach(["a"]) == [true,false,true] && reach([],false) == [false,false,false],"apps that were left out are known")
    }

    private static func writing() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dachsclip-check-\(UUID().uuidString)",isDirectory:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        guard let vault = try? Vault(folder:folder,key:SymmetricKey(size:.bits256)) else { check(false,"vault"); return }
        let m = Demo.model(vault:vault)
        var focused = 0
        m.focus = { focused += 1 }
        m.show()
        let address = m.shown[2], total = m.shown.count
        m.selected = address.id
        check(m.key(kVK_ANSI_E,.command) && m.draft?.text == address.text && m.draft?.name == "","⌘E opens the clip")
        check(!m.key(kVK_Return,[]) && !m.key(kVK_ANSI_P,.command) && !m.key(kVK_Delete,.command) && !m.key(kVK_Tab,[]) && m.history.clips.count == total,"keys belong to the text")
        m.draft?.text = "버릴 글"
        check(m.key(kVK_Escape,[]) && m.draft == nil && focused == 1 && m.current?.text == address.text,"esc keeps the old text")

        _ = m.key(kVK_ANSI_E,.command)
        m.draft?.name = "  회사   주소 "
        check(m.key(kVK_Return,.command) && m.current?.title == "회사 주소" && m.current?.text == address.text,"a name alone")
        check(m.history.find(Query("ㅎㅅㅈㅅ")).map(\.id) == [address.id] && m.history.find(Query("세종대로")).map(\.id) == [address.id],"found by name and by content")
        let again = m.history.add(Demo.text(address.text,"b","b",minutes:0))
        check(again.id == address.id && again.name == "회사 주소","copying it again keeps the name")

        // Formatting belongs to the old text. A name alone must not cost it.
        var rich = Demo.text("서식 있는 글","a","a",minutes:0)
        rich.payload[0][NSPasteboard.PasteboardType.rtf.rawValue] = Data("{\\rtf1 hi}".utf8)
        m.take(rich); m.show(); m.edit()
        m.draft?.name = "이름"; m.saveDraft()
        check(m.history.payload(m.current!)?.first?.count == 2,"a new name keeps the formatting")
        m.edit(); m.draft?.text = "https://example.com/new"; m.saveDraft()
        check(m.current?.kind == .link && m.current?.name == "이름" && m.history.payload(m.current!)?.first?.count == 1,"a new text drops the formatting and may become a link")

        m.selected = m.shown.first { $0.text.hasPrefix("git log") }!.id
        let changed = m.selected, before = m.history.clips.count
        m.edit(); m.draft?.text = address.text; m.saveDraft()
        check(m.history.clips.count == before-1 && m.current?.id == changed && m.current?.pinned == true && m.current?.name == "회사 주소","two clips with one text become one")

        m.search("없는 말")
        check(m.key(kVK_ANSI_N,.command) && m.draft?.id == nil && m.draft?.ready == false && m.key(kVK_Return,.command) && m.draft != nil,"⌘N, and nothing blank is saved")
        m.draft?.text = "새로 쓴 인사말"; m.draft?.name = "인사"
        m.hidden(); m.show()
        check(m.draft?.text == "새로 쓴 인사말","a draft outlives the list")
        m.saveDraft()
        check(m.current?.text == "새로 쓴 인사말" && m.current?.pinned == true && m.current?.name == "인사" && m.text.isEmpty,"a new clip is pinned and shown")
        m.edit(); m.draft?.name = ""; m.saveDraft()
        check(m.current?.name == nil && m.current?.title == "새로 쓴 인사말","a name can go")
        m.edit(); _ = m.history.remove(m.draft!.id!); m.draft?.text = "살린 글"; m.saveDraft()
        check(m.current?.text == "살린 글","text survives when its clip is gone")

        m.selected = m.shown.first { $0.kind == .image }!.id
        m.edit()
        check(m.draft?.text == nil && m.draft?.ready == true,"an image takes only a name")
        m.draft?.name = "매출 표"; m.saveDraft()
        check(m.current?.title == "매출 표" && m.current?.kind == .image,"an image with a name")
        let long = m.history.add(Board.capture(String(repeating:"가",count:Draft.limit+1)))
        check(Draft(long).text == nil,"a very long text takes only a name")

        let lost = m.history.add(Demo.text("파일을 잃은 글","a","a",minutes:0))
        m.history.settle()
        try? FileManager.default.removeItem(at:folder.appendingPathComponent(lost.id.uuidString + ".data"))
        m.show(); m.paste()
        check(m.board.string(forType:.string) == "파일을 잃은 글","a text is pasted even when its file cannot be read")

        m.history.settle()
        let kept = vault.load()
        check(kept.damaged == 0 && kept.clips.contains { $0.name == "매출 표" } && Set(kept.clips.map(\.digest)) == Set(m.history.clips.map(\.digest)),"disk follows")
        let old = try! JSONSerialization.jsonObject(with:JSONEncoder().encode(address)) as! [String:Any]
        check(old["name"] == nil && (try? JSONDecoder().decode(Clip.self,from:JSONSerialization.data(withJSONObject:old))) != nil,"clips from before names still load")
        m.board.releaseGlobally()
    }

    private static func using() {
        let m = Demo.model()
        var pasted = [String](), opened = [URL](), shown = [URL](), saved = [(Data,String)](), menus = 0
        m.press = { pasted.append(m.board.string(forType:.string) ?? ""); $0() }
        m.open = { opened = $0 }
        m.reveal = { shown = $0 }
        m.export = { saved.append(($0,$1)) }
        m.openMenu = { menus += 1 }
        func choose(_ kind: Kind) { m.show(); m.selected = m.shown.first { $0.kind == kind }!.id }
        choose(.link)
        check(m.key(kVK_ANSI_O,.command) && opened.map(\.absoluteString) == ["https://bananapanya.com/apps/dachsdeck/"],"⌘O opens a link")
        choose(.file)
        check(m.key(kVK_ANSI_O,[.command,.shift]) && shown.map(\.path) == ["/Applications/Safari.app","/System/Applications/Notes.app"].filter { FileManager.default.fileExists(atPath:$0) },"⇧⌘O shows files in Finder")
        m.history.update(m.selected!) { $0.files = ["/nowhere/a"] }; m.refresh()
        opened = []; m.openClips()
        check(opened.isEmpty && m.message.contains("옮겨졌거나"),"a missing file is explained")
        choose(.text); m.openClips()
        check(opened.isEmpty && !m.message.isEmpty,"plain text does not open")
        _ = m.key(kVK_ANSI_S,.command)
        check(saved.isEmpty,"⌘S is for images")

        choose(.image)
        check(m.key(kVK_ANSI_S,.command) && saved.count == 1 && saved[0].1 == NSPasteboard.PasteboardType.png.rawValue && NSImage(data:saved[0].0) != nil,"⌘S hands over the image")
        choose(.image)
        check(m.key(kVK_ANSI_T,.command) && pasted.last == "4분기 매출 보고\n전년보다 18% 성장","⌘T pastes the words of an image")
        choose(.text); let count = pasted.count; m.pasteWords()
        check(pasted.count == count && !m.message.isEmpty,"⌘T needs an image")

        check(Recast.oneLine.apply(" 가\r\n\n  나 다\n") == "가 나 다" && Recast.trimmed.apply("\n 가\n나 \n") == "가\n나" && Recast.upper.apply("aB가") == "AB가" && Recast.lower.apply("aB") == "ab","changes on the way out")
        choose(.text)
        let first = m.current!.text
        m.paste(as:.oneLine)
        check(pasted.last?.contains("\n") == false && pasted.last?.hasPrefix("신제품 기획안") == true && m.shown[0].text == first,"the clip itself stays")
        check(Recast.noBlanks.apply("가\n\n \n나\r\n\r\n다") == "가\n나\n다","blank lines go")
        check(Recast.otherKeys.apply("dkssudgktpdy 2024 OK") == "안녕하세요 2024 OK" && Recast.otherKeys.apply("ㅗ디ㅣㅐ 재깅") == "hello world"
              && Recast.otherKeys.apply("hello 😀") == "hello 😀","the other input source, word by word")
        check(Address.readable("https://ko.wikipedia.org/wiki/%ED%95%9C%EA%B8%80?a=%20b%2Fc") == "https://ko.wikipedia.org/wiki/한글?a=%20b%2Fc"
              && Address.readable("100%EC 할인 %FF%FE %E") == "100%EC 할인 %FF%FE %E","Hangul in an address is spelled out and nothing else changes")
        check(Address.untracked("https://example.com/a?utm_source=x&id=7&fbclid=abc#top") == "https://example.com/a?id=7#top"
              && Address.untracked("https://youtu.be/abc?si=xyz") == "https://youtu.be/abc" && Address.untracked("https://example.com/?si=1&q=%EA%B0%80+b") == "https://example.com/?si=1&q=%EA%B0%80+b"
              && Address.untracked("utm_source=x 라는 글") == "utm_source=x 라는 글","names that follow a visitor leave a link")
        check(Recast.untracked.apply("https://a.example/?gclid=1\n메모") == "https://a.example/\n메모","line by line")
        func recasts() -> [String] { m.actions(m.subjects).flatMap { $0 }.first { $0.title == "바꿔서 붙여넣기" }?.more.map(\.title) ?? [] }
        choose(.link)
        check(recasts().contains("한영 자판 바꾸기") && !recasts().contains("주소의 한글 풀기") && !recasts().contains("주소의 추적 꼬리표 지우기"),"a tidy link is offered no tidying")
        m.take(Demo.text("https://example.com/%ED%95%9C?utm_medium=mail","a","a",minutes:0)); m.show()
        check(recasts().contains("주소의 한글 풀기") && recasts().contains("주소의 추적 꼬리표 지우기"),"a link that can be tidied")
        m.paste(as:.untracked)
        check(pasted.last == "https://example.com/%ED%95%9C","tidied on the way out")
        _ = m.history.remove(m.shown[0].id); m.refresh()

        func titles(_ clips: [Clip]) -> [String] { m.actions(clips).flatMap { $0 }.map(\.title) }
        choose(.image)
        let image = titles(m.subjects)
        check(image.contains("파일로 저장…") && image.contains("이미지 속 글자 붙여넣기") && image.contains("이름 붙이기…") && !image.contains("바꿔서 붙여넣기") && !image.contains("열기"),"what an image offers")
        choose(.text)
        check(titles(m.subjects).contains("바꿔서 붙여넣기") && titles(m.subjects).contains("고치기…") && !titles(m.subjects).contains("열기"),"what a text offers")
        m.step(1,marking:true)
        check(!titles(m.subjects).contains("고치기…") && titles(m.subjects).contains("지우기"),"several clips are not changed at once")
        let other = m.shown.last!
        check(titles(m.subjects).contains("하나로 합치기") == m.subjects.allSatisfy(\.isWords),"texts can become one")
        check(m.targets(other) == [other] && m.targets(m.subjects[0]).count == 2,"a right click takes the chosen clips along")
        m.aim(other)
        check(m.marked.isEmpty && m.selected == other.id,"a right click elsewhere starts over")
        let menu = ActionItem.menu(m.actions(m.subjects))
        guard let last = menu.items.last as? ActionItem else { check(false,"menu"); return }
        check(menu.items.first?.badge?.stringValue == "↩" && last.badge?.stringValue == "⌘⌫" && menu.items.first { $0.hasSubmenu }?.badge == nil,"the menu names the keys")
        let total = m.history.clips.count
        menu.performActionForItem(at:menu.index(of:last))
        check(last.title == "지우기" && m.history.clips.count == total-1 && !m.history.clips.contains(other),"the menu does what it says")
        check(m.key(kVK_ANSI_K,.command) && menus == 1,"⌘K")

        let blue = Swatch(" #2A64DB\n")
        check(blue?.name == "RGB 42, 100, 219" && Swatch("#fff")?.name == "RGB 255, 255, 255" && Swatch("#00000080")?.name == "RGBA 0, 0, 0, 50%","color codes")
        check(Swatch("2A64DB") == nil && Swatch("#12345") == nil && Swatch("#제목") == nil && Swatch("#ff-0000") == nil && Swatch("# fff") == nil && Swatch("#abc def") == nil,"what is not a color")

        var prefs = Preferences(); let now = Date()
        prefs.pause(until:now+60)
        check(prefs.paused && !prefs.pauseEnded(now) && prefs.pauseEnded(now+61),"a pause with an end")
        check(try! JSONDecoder().decode(Preferences.self,from:JSONEncoder().encode(prefs)) == prefs,"the end is kept")
        prefs.pause()
        check(!prefs.pauseEnded(now+1_000_000),"a pause without an end")
        prefs.resume()
        check(prefs == Preferences(),"on again")
        m.board.releaseGlobally()
    }

    private static func update() {
        let updates = ClipUpdater()
        let idle = updates.badge == nil
        updates.available = "99.0.0"
        let found = updates.badge == "새 버전 99.0.0" && updates.pendingVersion == "99.0.0"
        updates.checking = true
        check(idle && found && updates.badge == "다운로드 중","the badge follows a known version only")
        updates.install()
        check(!updates.installing && !updates.waitingForIdle,"nothing installs before an update is verified")
        check(UpdatePackage.valid("1.2.3") && UpdatePackage.valid("0.10.0") && !["1.2","1.2.x","1.2.3-beta","1.2.3; rm","","1..3","1234567.0.0"].contains(where:UpdatePackage.valid),"versions are three numbers")
        func release(_ tag: String, _ file: String, draft: Bool = false, size: Int = 5_000_000) -> UpdatePackage.Release {
            try! JSONDecoder().decode(UpdatePackage.Release.self,from:Data(#"{"tag_name":"\#(tag)","draft":\#(draft),"prerelease":false,"assets":[{"name":"\#(file)","size":\#(size)}],"more":1}"#.utf8))
        }
        func threw(_ release: UpdatePackage.Release) -> Bool { do { _ = try release.newer(than:"1.0.0"); return false } catch { return true } }
        check((try? release("v1.0.1","DachsClip-1.0.1.dmg").newer(than:"1.0.0")) == "1.0.1" && (try? release("v1.0.10","DachsClip-1.0.10.dmg").newer(than:"1.0.9")) == "1.0.10","a newer release is found")
        check(!threw(release("v1.0.0","DachsClip-1.0.0.dmg")) && (try! release("v1.0.0","DachsClip-1.0.0.dmg").newer(than:"1.0.0")) == nil
              && (try! release("v0.9.0","DachsClip-0.9.0.dmg").newer(than:"1.0.0")) == nil,"the same or an older one is not")
        check(threw(release("v1.0.1","Other-1.0.1.dmg")) && threw(release("1.0.1","DachsClip-1.0.1.dmg")) && threw(release("v1.0.1","DachsClip-1.0.1.dmg",draft:true))
              && threw(release("v1.0.1","DachsClip-1.0.1.dmg",size:0)),"a release that is not complete is refused")
        check(ClipUpdater.percent(50,of:200) == 25 && ClipUpdater.percent(300,of:200) == 100 && ClipUpdater.percent(1,of:0) == nil,"how far a download is")
        check(UpdatePackage.repository == "bananapanya/dachsclip" && UpdatePackage.identity == Bundle.main.bundleIdentifier && UpdatePackage.identity == VaultKey.service,"updates come from this app's own releases")
        check(!Preferences().autoUpdate,"nothing is fetched unless asked")
        let m = Demo.model()
        check(!m.restartsQuietly,"no restart while the history is only in memory")
        m.board.releaseGlobally()
    }

    private static func typing() {
        let m = Demo.model()
        m.show()
        let panel = ClipPanel(m)
        panel.setFrameOrigin(CGPoint(x:-30000,y:-30000))
        panel.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until:Date()+0.1)
        panel.focusSearch()
        guard let editor = panel.firstResponder as? NSTextView else { check(false,"search field"); return }
        editor.setMarkedText("깋",selectedRange:NSRange(location:1,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
        RunLoop.main.run(until:Date()+0.05)
        check(m.text == "깋" && editor.hasMarkedText() && m.current?.text.contains("기획안") == true,"search follows an open syllable")
        m.search("")
        RunLoop.main.run(until:Date()+0.05)
        check(editor.string.isEmpty && !editor.hasMarkedText(),"clearing drops the open syllable")

        // A click on the text of the preview gives the keys to the view that selects it.
        m.search("신제품")
        panel.orderFrontRegardless()
        RunLoop.main.run(until:Date()+0.4)
        func reader(_ view: NSView) -> NSView? {
            !(view is NSTextView) && view.acceptsFirstResponder && view.responds(to:#selector(NSText.copy(_:))) ? view : view.subviews.lazy.compactMap(reader).first
        }
        if let text = panel.contentView.flatMap(reader), panel.makeFirstResponder(text) {
            check(!panel.selecting,"a click alone selects nothing, and ⌘C takes the whole clip")
            text.setAccessibilitySelectedTextRange(NSRange(location:0,length:3))
            RunLoop.main.run(until:Date()+0.1)
            check(panel.selecting,"text selected in the preview is what ⌘C copies")
            panel.typing(.command)
            check(panel.firstResponder === text,"⌘ keys stay with the preview")
        } else { print("this macOS selects text in another way") }
        panel.typing([])
        check((panel.firstResponder as? NSTextView)?.delegate is FindField && !panel.selecting && (panel.firstResponder as? NSTextView)?.selectedRange().location == 3,"typing goes on in the search, after what is there")
        panel.orderOut(nil)
        m.search("")
        RunLoop.main.run(until:Date()+0.05)

        m.focus = { DispatchQueue.main.async { panel.focusSearch() } }
        m.compose()
        check(wait { (panel.firstResponder as? NSTextView)?.enclosingScrollView != nil },"a draft takes the keys")
        guard let body = panel.firstResponder as? NSTextView else { return }
        body.insertText("안",replacementRange:NSRange(location:NSNotFound,length:0))
        body.setMarkedText("녕",selectedRange:NSRange(location:1,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
        RunLoop.main.run(until:Date()+0.05)
        check(m.draft?.text == "안녕" && body.hasMarkedText(),"a draft follows an open syllable")
        check(m.key(kVK_Return,.command,composing:true) && m.current?.text == "안녕","⌘↩ keeps the open syllable")
        check(wait { (panel.firstResponder as? NSTextView)?.delegate is FindField },"the search takes the keys back")
        m.board.releaseGlobally()
    }

    private static func watching() {
        let now = Date()
        check(Watcher.hidden("a",[],nil,excluded:["a"],now:now) && Watcher.hidden("b",[("a",now-0.5)],nil,excluded:["a"],now:now)
              && Watcher.hidden("b",[],"a",excluded:["a"],now:now) && !Watcher.hidden("b",[("a",now-3)],nil,excluded:["a"],now:now),"excluded apps")
        if #available(macOS 15.4,*) {
            check(BoardAccess.warning(.default) == nil && BoardAccess.warning(.alwaysAllow) == nil && Set(BoardAccess.all).count == 2,"macOS asking or refusing is told")
        }
        let board = NSPasteboard.withUniqueName(), watcher = Watcher(board)
        var found = [Clip]()
        watcher.found = { found.append($0.clip) }
        board.clearContents(); board.setString("전에 복사",forType:.string)
        watcher.start()
        RunLoop.main.run(until:Date()+0.7)
        check(found.isEmpty,"earlier copies stay out")
        board.clearContents(); board.setString("새로 복사",forType:.string)
        check(wait { found.count == 1 } && found[0].text == "새로 복사","a new copy is found")
        watcher.skip(Board.write(text:"직접 쓴 것",to:board))
        RunLoop.main.run(until:Date()+0.7)
        check(found.count == 1,"the app's own writes stay out")
        watcher.stop()
        board.releaseGlobally()

    }

    private static func words() {
        let m = Demo.model([])
        m.reader.patience = 1
        let data = Demo.picture(1200,600,words:"초성 검색 시험\nInvoice 2048")
        var clip = Clip(kind:.image)
        clip.digest = "ocr"
        m.take(Captured(clip:clip,payload:[[NSPasteboard.PasteboardType.png.rawValue:data]]))
        let start = Date()
        check(wait(60) { m.shown.first?.scanned == true },"words in an image are read")
        print("words read in \(Int(Date().timeIntervalSince(start)*1000)) ms")
        let read = m.shown.first?.text ?? ""
        check(m.history.find(Query("invoice")).count == 1 && m.history.find(Query("ㅊㅅ ㄱㅅ")).count == 1,"image found by its words, read as: \(read)")
        check(m.reader.running,"a helper read them")
        check(wait { !m.reader.running },"the helper quits when nothing is left to read")
        var blank = Clip(kind:.image)
        blank.digest = "not an image"
        m.take(Captured(clip:blank,payload:[[NSPasteboard.PasteboardType.png.rawValue:Data("not an image".utf8)]]))
        var second = Clip(kind:.image)
        second.digest = "ocr 2"
        m.take(Captured(clip:second,payload:[[NSPasteboard.PasteboardType.png.rawValue:Demo.picture(900,400,words:"둘째 그림 Receipt")]]))
        check(wait(60) { m.history.clips.first { $0.digest == "ocr 2" }?.scanned == true } && m.history.find(Query("receipt")).count == 1
              && m.history.clips.first { $0.digest == "not an image" }?.scanned != true,"what cannot be read does not stop the next image")
        if let helper = m.reader.pid { kill(helper,SIGKILL) }
        RunLoop.main.run(until:Date()+0.3)
        var third = Clip(kind:.image)
        third.digest = "ocr 3"
        m.take(Captured(clip:third,payload:[[NSPasteboard.PasteboardType.png.rawValue:Demo.picture(900,400,words:"셋째 그림 Ticket")]]))
        check(wait(60) { m.history.clips.first { $0.digest == "ocr 3" }?.scanned == true } && m.history.find(Query("ticket")).count == 1,"a helper that was ended is replaced")
        m.board.releaseGlobally()
    }

    private static func speed() {
        let h = History(vault:nil)
        let filler = String(repeating:"회의록 정리와 다음 분기 일정 확인 meeting notes ",count:20)
        for i in 0..<5000 { h.add(Demo.text("\(i) \(filler)","a","a",minutes:Double(5000-i))) }
        h.add(Demo.text(String(repeating:"긴 문서 내용 ",count:100_000) + "찾을 기획안","a","a",minutes:0))
        _ = h.find(Query("준비"))
        for typed in ["ㄱㅎㅇ","기획안","meeting"] {
            let start = Date(), hits = h.find(Query(typed)).count
            let ms = Date().timeIntervalSince(start)*1000
            print(String(format:"5,001 clips, %.1f MB of text, ",Double(h.bytes)/1_048_576) + "\(typed): \(hits) found in \(Int(ms)) ms")
            check(ms < 400,"search stays quick")
        }
        let far = h.clips[0], start = Date(), line = Search.line(far.text,Query("기획안"),units:h.fields(far)[0])
        let ms = Date().timeIntervalSince(start)*1000
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dachsclip-check-\(UUID().uuidString)",isDirectory:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        guard let vault = try? Vault(folder:folder,key:SymmetricKey(size:.bits256)) else { check(false,"vault"); return }
        for clip in h.clips { try? vault.save(clip) }
        let opening = Date(), loaded = vault.load().clips.count, opened = Date().timeIntervalSince(opening)*1000
        print("\(loaded) clips read from disk in \(Int(opened)) ms")
        check(loaded == h.clips.count && opened < 3000,"a large history opens quickly")
        print("a line from the end of \(far.text.count.formatted()) letters in \(Int(ms)) ms")
        check(line.hasPrefix("…") && line.hasSuffix("찾을 기획안") && ms < 120,"a match at the end of a long text is shown quickly")
    }
}
