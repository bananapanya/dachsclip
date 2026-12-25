import AppKit
import SwiftUI

extension Color {
    static let paper = Color(nsColor:.windowBackgroundColor)
    static let muted = Color(nsColor:.secondaryLabelColor)
    static let line = Color(nsColor:.separatorColor)
    static let chosen = Color(nsColor:.selectedContentBackgroundColor)
}

enum When {
    static func text(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "방금" }
        if seconds < 3600 { return "\(Int(seconds/60))분 전" }
        if calendar.isDate(date,inSameDayAs:now) { return "\(Int(seconds/3600))시간 전" }
        if let yesterday = calendar.date(byAdding:.day,value:-1,to:now), calendar.isDate(date,inSameDayAs:yesterday) { return "어제" }
        let parts = calendar.dateComponents([.year,.month,.day],from:date)
        let day = "\(parts.month ?? 0)월 \(parts.day ?? 0)일"
        return parts.year == calendar.component(.year,from:now) ? day : "\(parts.year ?? 0)년 \(day)"
    }
}

/// App icons and small pictures, read once. Pictures are kept up to a size in memory and dropped when the list has been closed for a while.
final class Pictures: ObservableObject {
    static let shared = Pictures()
    private let icons = NSCache<NSString,NSImage>(), images = NSCache<NSString,NSImage>()
    private let queue = DispatchQueue(label:"dachsclip.pictures",qos:.userInitiated)
    /// Counted in bytes. A count would let sixty large previews take 190 MB.
    init() { images.totalCostLimit = 48 << 20 }
    func rest() { images.removeAllObjects() }
    func icon(_ bundle: String?) -> NSImage? {
        guard let bundle else { return nil }
        if let known = icons.object(forKey:bundle as NSString) { return known }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundle) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile:url.path)
        icons.setObject(icon,forKey:bundle as NSString)
        return icon
    }
    func image(_ clip: Clip, _ side: Int, _ history: History, _ done: @escaping (NSImage?) -> Void) {
        let name = "\(clip.id)-\(side)" as NSString
        if let known = images.object(forKey:name) { done(known); return }
        queue.async { [images] in
            var made: NSImage?, cost = 0
            if let data = history.payload(clip)?.first?.values.first, let source = CGImageSourceCreateWithData(data as CFData,nil),
               let small = CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:side] as CFDictionary) {
                made = NSImage(cgImage:small,size:.zero)
                cost = small.bytesPerRow*small.height
            }
            if let made { images.setObject(made,forKey:name,cost:cost) }
            DispatchQueue.main.async { done(made) }
        }
    }
}

struct ClipImage: View {
    let clip: Clip
    let side: Int
    let history: History
    var fill = false
    @LocalState private var image: NSImage?
    var body: some View {
        Group {
            if let image { Image(nsImage:image).resizable().interpolation(.high).aspectRatio(contentMode:fill ? .fill : .fit) }
            else { Color.primary.opacity(0.05) }
        }.onAppear(perform:load).onChange(of:clip.id) { image = nil; load() }
    }
    private func load() {
        let wanted = clip.id
        Pictures.shared.image(clip,side,history) { if wanted == clip.id { image = $0 } }
    }
}

struct Marked: View {
    let text: String
    let query: Query
    var body: some View { Text(Self.styled(text,query)) }
    static func styled(_ text: String, _ query: Query) -> AttributedString {
        var styled = AttributedString(text)
        for range in Search.marks(query,in:text) {
            let from = styled.index(styled.startIndex,offsetByCharacters:range.lowerBound)
            let to = styled.index(styled.startIndex,offsetByCharacters:range.upperBound)
            styled[from..<to].inlinePresentationIntent = .stronglyEmphasized
            styled[from..<to].underlineStyle = .single
        }
        return styled
    }
}

struct SwatchView: View {
    let swatch: Swatch
    let radius: CGFloat
    var edge = Color.primary.opacity(0.2)
    var body: some View {
        RoundedRectangle(cornerRadius:radius)
            .fill(Color(.sRGB,red:Double(swatch.red)/255,green:Double(swatch.green)/255,blue:Double(swatch.blue)/255,opacity:Double(swatch.alpha)/255))
            .overlay(RoundedRectangle(cornerRadius:radius).strokeBorder(edge))
            .accessibilityHidden(true)
    }
}

struct ClipRow: View {
    let clip: Clip
    let index: Int
    @ObservedObject var model: ClipModel
    private var chosen: Bool { model.selected == clip.id }
    private var place: Int? { model.marked.firstIndex(of:clip.id) }
    var body: some View {
        HStack(spacing:10) {
            Group {
                if clip.kind == .image { ClipImage(clip:clip,side:80,history:model.history,fill:true).frame(width:28,height:28).clipShape(RoundedRectangle(cornerRadius:4)) }
                else if let swatch = clip.isWords ? Swatch(clip.text) : nil { SwatchView(swatch:swatch,radius:4,edge:chosen ? .white : Color.primary.opacity(0.2)).frame(width:20,height:20) }
                else { Image(systemName:clip.kind.symbol).font(.system(size:14)).foregroundStyle(chosen ? Color.white : .muted) }
            }.frame(width:28,height:28)
            VStack(alignment:.leading,spacing:2) {
                Marked(text:Search.line(clip.title,model.query),query:model.query).font(.system(size:13)).lineLimit(1)
                // A name hides the content, so the second line shows it.
                (clip.name == nil ? Text([clip.app,When.text(clip.used)].compactMap { $0 }.joined(separator:" · "))
                                  : Text(Marked.styled(Search.line(clip.content,model.query),model.query)))
                    .font(.system(size:11)).foregroundStyle(chosen ? Color.white.opacity(0.85) : .muted).lineLimit(1)
            }
            Spacer(minLength:4)
            if clip.pinned { Image(systemName:"pin.fill").font(.system(size:10)).foregroundStyle(chosen ? Color.white : .muted).accessibilityLabel("고정됨") }
            if let place {
                Text("\(place+1)").font(.system(size:11,weight:.semibold)).monospacedDigit().foregroundStyle(Color.white)
                    .frame(minWidth:18,minHeight:18).background(Circle().fill(chosen ? Color.white.opacity(0.28) : Color.accentColor))
                    .accessibilityLabel("\(place+1)번째로 고름")
            } else if index < 9 {
                Text("⌘\(index+1)").font(.system(size:11)).foregroundStyle(chosen ? Color.white.opacity(0.85) : .muted)
            }
        }
        .padding(.horizontal,10).frame(height:46)
        .foregroundStyle(chosen ? Color.white : .primary)
        .background(RoundedRectangle(cornerRadius:7).fill(chosen ? Color.chosen : place != nil ? Color.accentColor.opacity(0.14) : .clear))
        .contentShape(Rectangle())
        .accessibilityElement(children:.combine)
        .accessibilityAddTraits(chosen ? [.isButton,.isSelected] : .isButton)
    }
}

struct Preview: View {
    @ObservedObject var model: ClipModel
    let clip: Clip
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            if let name = clip.name {
                Marked(text:name,query:model.query).font(.system(size:14,weight:.semibold)).lineLimit(2).padding([.horizontal,.top],16)
            }
            Group {
                switch clip.kind {
                case .text, .link:
                    ScrollView {
                        if let swatch = Swatch(clip.text) { SwatchView(swatch:swatch,radius:8).frame(height:120).padding([.horizontal,.top],16) }
                        Marked(text:Self.start(clip.text),query:model.query)
                            .font(.system(size:13)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(16)
                    }
                case .image:
                    ClipImage(clip:clip,side:900,history:model.history).padding(16).frame(maxWidth:.infinity,maxHeight:.infinity)
                case .file:
                    ScrollView {
                        VStack(alignment:.leading,spacing:10) { ForEach(clip.files.prefix(50),id:\.self,content:file) }
                            .frame(maxWidth:.infinity,alignment:.leading).padding(16)
                    }
                }
            }.frame(maxHeight:.infinity)
            Divider()
            HStack(spacing:8) {
                if let icon = Pictures.shared.icon(clip.bundle) { Image(nsImage:icon).resizable().frame(width:16,height:16) }
                Text(details).lineLimit(1)
                Spacer(minLength:0)
            }.font(.system(size:11)).foregroundStyle(Color.muted).padding(.horizontal,16).frame(height:34)
        }.id(clip.id)
    }
    /// The first part of a long text, without counting all of it.
    static func start(_ text: String, _ length: Int = 4000) -> String {
        let part = text.prefix(length+1)
        return part.count > length ? String(part.dropLast()) + "\n…" : text
    }
    private func file(_ path: String) -> some View {
        let here = FileManager.default.fileExists(atPath:path)
        return HStack(spacing:10) {
            if here { Image(nsImage:NSWorkspace.shared.icon(forFile:path)).resizable().frame(width:28,height:28) }
            else { Image(systemName:"questionmark.square.dashed").font(.system(size:20)).foregroundStyle(Color.muted).frame(width:28,height:28) }
            VStack(alignment:.leading,spacing:1) {
                Text((path as NSString).lastPathComponent).font(.system(size:13)).lineLimit(1)
                Text(here ? ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath : "옮겨졌거나 지워졌습니다")
                    .font(.system(size:11)).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle)
            }
        }
    }
    private var details: String {
        var parts = [clip.app,When.text(clip.used)].compactMap { $0 }
        switch clip.kind {
        case .text, .link:
            if let swatch = Swatch(clip.text) { parts.append(swatch.name) } else { parts.append("\(clip.text.count.formatted())자") }
        case .image:
            if let width = clip.width, let height = clip.height { parts.append("\(width) × \(height)") }
            parts.append(Int64(clip.bytes).formatted(.byteCount(style:.file)))
        case .file: parts.append("파일 \(clip.files.count)개")
        }
        if clip.copies > 1 { parts.append("\(clip.copies)번 복사") }
        return parts.joined(separator:" · ")
    }
}

/// Takes the place of the preview while a clip is changed or written.
struct DraftEditor: View {
    @ObservedObject var model: ClipModel
    let draft: Draft
    let live: Bool
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text(draft.id == nil ? "새 글" : draft.text == nil ? "이름 붙이기" : "고치기").font(.system(size:14,weight:.semibold))
            LiveField(text:Binding(get:{ model.draft?.name ?? "" },set:{ model.draft?.name = $0 }),prompt:"이름 · 없어도 됩니다",label:"이름",
                      bezel:true,focused:draft.text == nil,editable:live,submit:{ model.saveDraft() }).frame(height:24)
            if draft.text != nil {
                LiveText(text:Binding(get:{ model.draft?.text ?? "" },set:{ model.draft?.text = $0 }),label:"내용",editable:live)
                    .background(Color(nsColor:.textBackgroundColor)).clipShape(RoundedRectangle(cornerRadius:6))
                    .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(Color.line))
            } else { Spacer(minLength:0) }
            HStack(spacing:8) {
                Text(note).font(.system(size:11)).foregroundStyle(Color.muted).lineLimit(2)
                Spacer(minLength:0)
                Button("취소") { model.endDraft() }
                Button("저장") { model.saveDraft() }.disabled(!draft.ready)
            }
        }.padding(16).id(draft.id)
    }
    private var note: String {
        if draft.id == nil { return "저장하면 고정됩니다" }
        return draft.newText == nil ? "" : "글을 고치면 서식은 사라집니다"
    }
}

struct RootView: View {
    static let size = CGSize(width:780,height:520)
    @ObservedObject var model: ClipModel
    var live = true
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                Image(systemName:"magnifyingglass").font(.system(size:16)).foregroundStyle(Color.muted)
                LiveField(text:Binding(get:{ model.text },set:model.search),prompt:"기록 검색 · 초성도 됩니다",label:"기록 검색",size:18,
                          focused:true,editable:live,command:{ model.key(Int($0.keyCode),$0.modifierFlags) })
                if !model.text.isEmpty {
                    Text("\(model.shown.count)개").font(.system(size:12)).foregroundStyle(Color.muted).fixedSize()
                }
            }.padding(.horizontal,16).frame(height:52).disabled(model.draft != nil)
            HStack(spacing:4) {
                ForEach(Scope.allCases,id:\.self) { scope in
                    Button { model.scope = scope } label: {
                        Text(scope.name).font(.system(size:12,weight:model.scope == scope ? .semibold : .regular))
                            .padding(.horizontal,10).frame(height:24)
                            .background(Capsule().fill(Color.primary.opacity(model.scope == scope ? 0.12 : 0.001)))
                    }.buttonStyle(.plain).focusable(false).foregroundStyle(model.scope == scope ? Color.primary : .muted)
                        .accessibilityAddTraits(model.scope == scope ? .isSelected : [])
                }
                Spacer()
                Button { model.compose() } label: { Image(systemName:"square.and.pencil").frame(width:26,height:24).contentShape(Rectangle()) }
                    .buttonStyle(.plain).focusable(false).foregroundStyle(Color.muted).help("새 글 ⌘N").accessibilityLabel("새 글")
                Button { model.close(); model.openSettings() } label: { Image(systemName:"gearshape").frame(width:26,height:24).contentShape(Rectangle()) }
                    .buttonStyle(.plain).focusable(false).foregroundStyle(Color.muted).help("설정 ⌘,").accessibilityLabel("설정")
            }.padding(.horizontal,12).padding(.bottom,8).disabled(model.draft != nil)
            Divider()
            if let warning = model.warning { banner(warning) }
            if model.shown.isEmpty && model.draft == nil { empty } else {
                HStack(spacing:0) {
                    list.frame(width:370).disabled(model.draft != nil).opacity(model.draft == nil ? 1 : 0.45)
                    Divider()
                    if let draft = model.draft { DraftEditor(model:model,draft:draft,live:live).frame(maxWidth:.infinity) }
                    else if let clip = model.current { Preview(model:model,clip:clip).frame(maxWidth:.infinity) } else { Spacer() }
                }.frame(maxHeight:.infinity)
            }
            Divider()
            footer
        }
        .frame(width:Self.size.width,height:Self.size.height)
        .background(Color.paper)
        .clipShape(RoundedRectangle(cornerRadius:12,style:.continuous))
        .overlay(RoundedRectangle(cornerRadius:12,style:.continuous).strokeBorder(Color.line))
    }
    private var list: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing:2) {
                    ForEach(Array(model.shown.enumerated()),id:\.element.id) { index,clip in
                        ClipRow(clip:clip,index:index,model:model).id(clip.id)
                            .contextMenu {
                                ForEach(Array(model.actions(model.targets(clip)).enumerated()),id:\.offset) { index,group in
                                    if index > 0 { Divider() }
                                    ForEach(group,id:\.title) { action in
                                        if action.more.isEmpty { Button(action.title) { model.aim(clip); action.run() } }
                                        else { Menu(action.title) { ForEach(action.more,id:\.title) { part in Button(part.title) { model.aim(clip); part.run() } } } }
                                    }
                                }
                            }
                            .onTapGesture(count:2) { model.paste([clip]) }
                            .simultaneousGesture(TapGesture().onEnded {
                                if NSEvent.modifierFlags.contains(.command) { model.toggle(clip) } else { model.selected = clip.id }
                            })
                    }
                }.padding(8)
            }.onChange(of:model.selected) { if let id = model.selected { reader.scrollTo(id) } }
        }
    }
    private func banner(_ text: String) -> some View {
        Label(text,systemImage:"exclamationmark.triangle").font(.system(size:12)).lineLimit(2)
            .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,16).padding(.vertical,8).background(Color.orange.opacity(0.14))
    }
    private var empty: some View {
        VStack(spacing:6) {
            Image(systemName:model.text.isEmpty ? "doc.on.clipboard" : "magnifyingglass").font(.system(size:28)).foregroundStyle(Color.muted).padding(.bottom,6)
            Text(model.text.isEmpty ? (model.scope == .all ? "아직 복사한 것이 없습니다" : "\(model.scope.name) 항목이 없습니다") : "찾은 기록이 없습니다").font(.system(size:14,weight:.medium))
            Text(model.text.isEmpty ? (model.scope == .pinned ? "남겨 둘 항목에서 ⌘P를 누르세요" : model.prefs.paused ? "기록이 멈춰 있습니다. 메뉴 막대에서 다시 켜세요" : "⌘C로 복사하면 여기에 쌓입니다") : "초성이나 짧은 단어로 찾아보세요")
                .font(.system(size:12)).foregroundStyle(Color.muted)
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    private var footer: some View {
        HStack(spacing:14) {
            if model.draft != nil { hint("⌘↩","저장"); hint("esc","취소") }
            else if !model.message.isEmpty { Text(model.message).foregroundStyle(Color.primary) }
            else if model.marked.count > 1 {
                hint("↩","\(model.marked.count)개 붙여넣기"); hint("⌥↩","하나씩 붙여넣기"); hint("esc","선택 취소")
            } else {
                hint("↩",model.prefs.paste && model.access ? "붙여넣기" : "복사"); hint("⇧↩","서식 없이"); hint("⇧↑↓","여러 개"); hint("⌘P","고정"); hint("⌘E","고치기"); hint("⌘⌫","지우기"); hint("Tab","종류"); hint("⌘K","더 보기")
            }
            Spacer(minLength:0)
            if model.prefs.paste && !model.access && model.message.isEmpty {
                Button("바로 붙여넣기 허용") { model.close(); ControlPermission.request() }.buttonStyle(.link).focusable(false)
            }
        }.font(.system(size:12)).lineLimit(1).padding(.horizontal,16).frame(height:36)
    }
    private func hint(_ key: String, _ name: String) -> some View {
        HStack(spacing:5) { Text(key).foregroundStyle(Color.primary); Text(name).foregroundStyle(Color.muted) }.fixedSize()
    }
}
