import Foundation

/// Hangul as numbers: a syllable is 0xAC00 + (initial*21 + vowel)*28 + final.
enum Hangul {
    static let initials = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ".utf16)
    private static let vowels = Array("ㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ".utf16)
    private static let finals = [0] + Array("ㄱㄲㄳㄴㄵㄶㄷㄹㄺㄻㄼㄽㄾㄿㅀㅁㅂㅄㅅㅆㅇㅈㅊㅋㅌㅍㅎ".utf16)
    /// Finals of two letters, as the final that comes first and the letter that follows.
    private static let pairs: [Int:(Int,UInt16)] = {
        let raw: [(Int,Int,String)] = [(3,1,"ㅅ"),(5,4,"ㅈ"),(6,4,"ㅎ"),(9,8,"ㄱ"),(10,8,"ㅁ"),(11,8,"ㅂ"),(12,8,"ㅅ"),(13,8,"ㅌ"),(14,8,"ㅍ"),(15,8,"ㅎ"),(18,17,"ㅅ")]
        return Dictionary(uniqueKeysWithValues:raw.map { ($0.0,($0.1,$0.2.utf16.first!)) })
    }()
    /// Vowels that are still open while typing: ㅗ may become ㅘ, ㅙ or ㅚ.
    private static let wider: [Int:[Int]] = [8:[9,10,11],13:[14,15,16],18:[19]]

    static func isSyllable(_ c: UInt16) -> Bool { c >= 0xAC00 && c <= 0xD7A3 }
    static func isConsonant(_ c: UInt16) -> Bool { c >= 0x3131 && c <= 0x314E }
    static func isVowel(_ c: UInt16) -> Bool { c >= 0x314F && c <= 0x3163 }
    @inline(__always) static func initial(_ c: UInt16) -> UInt16 { isSyllable(c) ? initials[Int(c - 0xAC00)/588] : c }

    /// One typed letter against one letter of the text. A lone consonant stands for every syllable it starts.
    @inline(__always) static func same(_ typed: UInt16, _ c: UInt16) -> Bool {
        typed == c || (isConsonant(typed) && isSyllable(c) && initial(c) == typed)
    }
    /// The last typed syllable may be unfinished: 깋 is on the way to 기획. Returns how many letters it covers.
    static func open(_ typed: UInt16, _ c: UInt16, _ next: UInt16?) -> Int? {
        if same(typed,c) { return 1 }
        guard isSyllable(typed), isSyllable(c) else { return nil }
        let a = Int(typed - 0xAC00), b = Int(c - 0xAC00)
        let final = a%28
        if final == 0 {
            guard a/588 == b/588 else { return nil }
            let typedVowel = a/28%21, vowel = b/28%21
            return typedVowel == vowel || wider[typedVowel]?.contains(vowel) == true ? 1 : nil
        }
        guard a/28 == b/28 else { return nil }
        if let pair = pairs[b%28], pair.0 == final { return 1 }
        guard let next else { return nil }
        if b%28 == 0, initial(next) == finals[final] { return 2 }
        if let pair = pairs[final], pair.0 == b%28, initial(next) == pair.1 { return 2 }
        return nil
    }
    /// Input methods may join ㄱㅅ into ㄳ while initials are typed.
    static func split(_ c: UInt16) -> [UInt16] {
        guard isConsonant(c), let index = finals.firstIndex(of:c), let pair = pairs[index] else { return [c] }
        return [finals[pair.0],pair.1]
    }

    // Two-set keyboard, for a word typed while the wrong input source was on.
    private static let keys: [Character:UInt16] = Dictionary(uniqueKeysWithValues:zip(
        Array("rRseEfaqQtTdwWczxvgkoiOjpuPhynbml"),Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎㅏㅐㅑㅒㅓㅔㅕㅖㅗㅛㅜㅠㅡㅣ".utf16)))
    private static let letters = Dictionary(uniqueKeysWithValues:keys.map { ($1,String($0)) })
    private static let blends: [[Int]:Int] = [[8,0]:9,[8,1]:10,[8,20]:11,[13,4]:14,[13,5]:15,[13,20]:16,[18,20]:19]

    static func fromKeys(_ typed: String) -> String? {
        let jamo = typed.map { keys[$0] ?? keys[Character($0.lowercased())] ?? $0.utf16.first ?? 0 }
        var out = [UInt16](), i = 0
        func vowel(_ at: Int) -> Int? { at < jamo.count ? vowels.firstIndex(of:jamo[at]) : nil }
        while i < jamo.count {
            guard let start = initials.firstIndex(of:jamo[i]), var middle = vowel(i+1) else { out.append(jamo[i]); i += 1; continue }
            i += 2
            if let next = vowel(i), let both = blends[[middle,next]] { middle = both; i += 1 }
            var end = 0
            if i < jamo.count, isConsonant(jamo[i]), vowel(i+1) == nil, let one = finals.firstIndex(of:jamo[i]) {
                end = one
                i += 1
                if i < jamo.count, vowel(i+1) == nil, let two = pairs.first(where:{ $0.value.0 == one && $0.value.1 == jamo[i] }) { end = two.key; i += 1 }
            }
            out.append(UInt16(0xAC00 + (start*21 + middle)*28 + end))
        }
        guard out.contains(where:isSyllable), !out.contains(where:isVowel) else { return nil }
        return String(utf16CodeUnits:out,count:out.count)
    }
    static func toKeys(_ typed: String) -> String? {
        var out = ""
        func add(_ c: UInt16) {
            if let key = letters[c] { out += key; return }
            if let index = finals.firstIndex(of:c), let pair = pairs[index] { add(finals[pair.0]); add(pair.1); return }
            if let index = vowels.firstIndex(of:c), let pair = blends.first(where:{ $0.value == index }) { pair.key.forEach { add(vowels[$0]) } }
        }
        var found = false
        for c in typed.utf16 {
            if isSyllable(c) {
                let n = Int(c - 0xAC00)
                add(initials[n/588]); add(vowels[n/28%21])
                if n%28 > 0 { add(finals[n%28]) }
                found = true
            } else if isConsonant(c) || isVowel(c) { add(c); found = true }
            else if c < 128 { out.append(Character(UnicodeScalar(UInt8(c)))) }
            else { return nil }
        }
        return found ? out : nil
    }
    /// A text typed with the wrong input source on, as it was meant. Hangul goes back to the keys that typed it.
    /// Where there is none, Latin letters become Hangul, word by word, and a word that makes no syllables stays.
    static func swapped(_ text: String) -> String {
        let text = text.precomposedStringWithCanonicalMapping
        func letter(_ c: UInt16) -> Bool { isSyllable(c) || isConsonant(c) || isVowel(c) }
        let hangul = text.utf16.contains(where:letter)
        var out = "", run = ""
        func close() {
            if !run.isEmpty { out += (hangul ? toKeys(run) : fromKeys(run)) ?? run }
            run = ""
        }
        for c in text {
            let part = c.utf16.count == 1 && (hangul ? letter(c.utf16.first!) : c.isASCII && c.isLetter)
            if part { run.append(c) } else { close(); out.append(c) }
        }
        close()
        return out
    }
}

/// One word of a search.
struct Term {
    let units: [UInt16]
    let hangul: Bool
    init(_ word: String) {
        units = Search.normalize(word).flatMap(Hangul.split)
        hangul = units.contains { Hangul.isSyllable($0) || Hangul.isConsonant($0) }
    }
    /// The first place where the word is found.
    func find(in text: [UInt16]) -> Range<Int>? {
        let count = units.count
        guard count > 0, !text.isEmpty else { return nil }
        return text.withUnsafeBufferPointer { text in
            units.withUnsafeBufferPointer { word in
                if let exact = Self.exact(word,text) { return exact }
                guard hangul else { return nil }
                let last = count-1
                var start = 0
                while start + last < text.count {
                    var i = 0
                    while i < last && Hangul.same(word[i],text[start+i]) { i += 1 }
                    if i == last {
                        let at = start+last
                        if let covered = Hangul.open(word[last],text[at],at+1 < text.count ? text[at+1] : nil) { return start..<at+covered }
                    }
                    start += 1
                }
                return nil
            }
        }
    }
    private static func exact(_ word: UnsafeBufferPointer<UInt16>, _ text: UnsafeBufferPointer<UInt16>) -> Range<Int>? {
        var from = 0
        while from + word.count <= text.count {
            let base = UnsafeRawPointer(text.baseAddress! + from)
            guard let hit = memmem(base,(text.count-from)*2,word.baseAddress!,word.count*2) else { return nil }
            let offset = UnsafeRawPointer(hit) - base
            if offset%2 == 0 { return from+offset/2..<from+offset/2+word.count }
            // Half of one letter and half of the next looked like a match.
            from += offset/2+1
        }
        return nil
    }
}

struct Query {
    let terms: [Term]
    /// The same words typed with the other input source on.
    let other: [Term?]
    var isEmpty: Bool { terms.isEmpty }
    init(_ text: String) {
        let words = text.precomposedStringWithCanonicalMapping.split(whereSeparator:\.isWhitespace).map(String.init)
        terms = words.map(Term.init)
        other = words.map { word in
            guard word.count >= 2 else { return nil }
            let ascii = word.utf8.allSatisfy { $0 < 128 }
            return (ascii ? Hangul.fromKeys(word) : Hangul.toKeys(word)).map(Term.init)
        }
    }
}

enum Search {
    /// Longer texts are searched up to here.
    static let reach = 1_000_000

    /// Without spaces, so that 신제품기획안 finds 신제품 기획안.
    static func normalize(_ text: String) -> [UInt16] {
        text.precomposedStringWithCanonicalMapping.lowercased().utf16.filter { !isSpace($0) }
    }
    static func isSpace(_ c: UInt16) -> Bool {
        c == 32 || (c >= 9 && c <= 13) || c == 0xA0 || c == 0x3000 || (c >= 0x2000 && c <= 0x200B) || c == 0x2028 || c == 0x2029
    }
    static func fields(_ clip: Clip) -> [[UInt16]] {
        [normalize(String(clip.text.prefix(reach))),normalize(clip.fileNames.joined(separator:"\n")),normalize(clip.app ?? ""),normalize(clip.name ?? "")].filter { !$0.isEmpty }
    }
    static func matches(_ query: Query, _ fields: [[UInt16]], other: Bool = false) -> Bool {
        for (index,term) in query.terms.enumerated() {
            if fields.contains(where:{ term.find(in:$0) != nil }) { continue }
            guard other, let second = query.other[index], fields.contains(where:{ second.find(in:$0) != nil }) else { return false }
        }
        return true
    }

    /// One line of the text to show in the list. It starts near the first match when that lies further in.
    static func line(_ text: String, _ query: Query, length: Int = 180) -> String {
        var start = text.startIndex
        if !query.isEmpty {
            let units = normalize(String(text.prefix(reach)))
            if let hit = zip(query.terms,query.other).lazy.compactMap({ $0.find(in:units) ?? $1?.find(in:units) }).first?.lowerBound, hit > 24 {
                var seen = 0, index = text.startIndex
                while index < text.endIndex, seen < hit-12 { seen += normalize(String(text[index])).count; index = text.index(after:index) }
                start = index
            }
        }
        let part = text[start...].prefix(length*4).split(whereSeparator:\.isWhitespace).joined(separator:" ")
        return (start > text.startIndex ? "…" : "") + part.prefix(length)
    }
    /// The parts of a text that the search words name, as character offsets.
    static func marks(_ query: Query, in text: String) -> [Range<Int>] {
        guard !query.isEmpty else { return [] }
        var units = [UInt16](), places = [Int]()
        for (offset,c) in text.enumerated() {
            for unit in normalize(String(c)) { units.append(unit); places.append(offset) }
        }
        var joined = [Range<Int>]()
        let found = zip(query.terms,query.other).compactMap { $0.find(in:units) ?? $1?.find(in:units) }
            .map { places[$0.lowerBound]..<places[$0.upperBound-1]+1 }.sorted { $0.lowerBound < $1.lowerBound }
        for range in found {
            if let last = joined.last, range.lowerBound <= last.upperBound {
                joined[joined.count-1] = last.lowerBound..<max(last.upperBound,range.upperBound)
            } else { joined.append(range) }
        }
        return joined
    }
}
