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
    init() { images.totalCostLimit = 48 << 20; icons.countLimit = 300 }
    func rest() { images.removeAllObjects() }
    /// The icon of a file that is still there.
    func icon(file path: String?) -> NSImage? {
        guard let path else { return nil }
        let name = "file:" + path as NSString
        guard FileManager.default.fileExists(atPath:path) else { icons.removeObject(forKey:name); return nil }
        if let known = icons.object(forKey:name) { return known }
        let icon = NSWorkspace.shared.icon(forFile:path)
        icons.setObject(icon,forKey:name)
        return icon
    }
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

/// A key as the footer and the menus name it.
struct Keycap: View {
    let key: String
    var body: some View {
        Text(key).font(.system(size:11,weight:.medium)).foregroundStyle(Color.primary.opacity(0.75))
            .padding(.horizontal,5).frame(minWidth:20,minHeight:18)
            .background(RoundedRectangle(cornerRadius:4.5).fill(Color.primary.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius:4.5).strokeBorder(Color.primary.opacity(0.07)))
    }
}

struct ClipRow: View {
    let clip: Clip
    let index: Int
    @ObservedObject var model: ClipModel
    @LocalState private var hovering = false
    private var chosen: Bool { model.selected == clip.id }
    private var place: Int? { model.marked.firstIndex(of:clip.id) }
    var body: some View {
        HStack(spacing:10) {
            icon.frame(width:28,height:28)
            VStack(alignment:.leading,spacing:2) {
                Marked(text:model.line(clip),query:model.query).font(.system(size:13)).lineLimit(1)
                // A name hides the content, so the second line shows it.
                (clip.name == nil ? Text([clip.app,When.text(clip.used)].compactMap { $0 }.joined(separator:" · "))
                                  : Text(Marked.styled(model.line(clip,content:true),model.query)))
                    .font(.system(size:11)).foregroundStyle(chosen ? Color.white.opacity(0.85) : .muted).lineLimit(1)
            }
            Spacer(minLength:4)
            if clip.pinned { Image(systemName:"pin.fill").font(.system(size:10)).foregroundStyle(chosen ? Color.white : .muted).accessibilityLabel("고정됨") }
            if let place {
                Text("\(place+1)").font(.system(size:11,weight:.semibold)).monospacedDigit().foregroundStyle(Color.white)
                    .frame(minWidth:18,minHeight:18).background(Circle().fill(chosen ? Color.white.opacity(0.28) : Color.accentColor))
                    .accessibilityLabel("\(place+1)번째로 고름")
            } else if index < 9 {
                Text("⌘\(index+1)").font(.system(size:11)).monospacedDigit().foregroundStyle(chosen ? Color.white.opacity(0.85) : .muted)
            }
        }
        .padding(.horizontal,10).frame(height:46)
        .foregroundStyle(chosen ? Color.white : .primary)
        .background(RoundedRectangle(cornerRadius:7).fill(chosen ? Color.chosen : place != nil ? Color.accentColor.opacity(0.14) : Color.primary.opacity(hovering ? 0.05 : 0)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityElement(children:.combine)
        .accessibilityAddTraits(chosen ? [.isButton,.isSelected] : .isButton)
        // VoiceOver has no double click.
        .accessibilityAction { model.paste([clip]) }
    }
    /// A small picture, a color, the file's own icon, or a tile that says what kind it is.
    @ViewBuilder private var icon: some View {
        if clip.kind == .image {
            ClipImage(clip:clip,side:80,history:model.history,fill:true).frame(width:28,height:28).clipShape(RoundedRectangle(cornerRadius:5))
                .overlay(RoundedRectangle(cornerRadius:5).strokeBorder(Color.primary.opacity(0.12)))
        } else if let swatch = clip.isWords ? Swatch(clip.text) : nil {
            SwatchView(swatch:swatch,radius:5,edge:chosen ? .white : Color.primary.opacity(0.2)).frame(width:22,height:22)
        } else if clip.kind == .file, let icon = Pictures.shared.icon(file:clip.files.first) {
            Image(nsImage:icon).resizable().frame(width:26,height:26)
        } else {
            let link = clip.kind == .link
            Image(systemName:clip.kind.symbol).font(.system(size:13,weight:.medium))
                .foregroundStyle(chosen ? Color.white : link ? Color.accentColor : .muted).frame(width:28,height:28)
                .background(RoundedRectangle(cornerRadius:6).fill(chosen ? Color.white.opacity(0.2) : link ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.06)))
        }
    }
}

struct Preview: View {
    @ObservedObject var model: ClipModel
    let clip: Clip
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            bar
            if let name = clip.name {
                Marked(text:name,query:model.query).font(.system(size:14,weight:.semibold)).lineLimit(2).padding(.horizontal,16).padding(.bottom,2)
            }
            Group {
                switch clip.kind {
                case .text, .link:
                    ScrollView {
                        if let swatch = Swatch(clip.text) { SwatchView(swatch:swatch,radius:8).frame(height:120).padding([.horizontal,.top],16) }
                        Marked(text:model.start(clip),query:model.query)
                            .font(.system(size:13)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,16).padding(.vertical,10)
                    }
                case .image:
                    ClipImage(clip:clip,side:900,history:model.history).padding(.horizontal,16).padding(.vertical,10).frame(maxWidth:.infinity,maxHeight:.infinity)
                case .file:
                    ScrollView {
                        VStack(alignment:.leading,spacing:10) { ForEach(clip.files.prefix(50),id:\.self,content:file) }
                            .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,16).padding(.vertical,10)
                    }
                }
            }.frame(maxHeight:.infinity)
            Divider()
            // Two to a row. Each name is as wide as the longest in its column, and the values share the rest.
            let facts = Self.facts(clip,size:model.size(clip))
            Grid(alignment:.leading,horizontalSpacing:8,verticalSpacing:5) {
                ForEach(Array(stride(from:0,to:facts.count,by:2)),id:\.self) { first in
                    GridRow {
                        ForEach(facts[first..<min(first+2,facts.count)],id:\.0) { label,value in
                            Text(label).foregroundStyle(Color.muted)
                            HStack(spacing:5) {
                                if label == Self.source, let icon = Pictures.shared.icon(clip.bundle) { Image(nsImage:icon).resizable().frame(width:14,height:14) }
                                Text(value).lineLimit(1).truncationMode(.middle)
                            }.frame(maxWidth:.infinity,alignment:.leading)
                        }
                    }
                }
            }.font(.system(size:11)).padding(.horizontal,16).padding(.vertical,10)
        }.id(clip.id)
    }
    /// What kind it is, and the same actions as the keys, for the hand that is on the mouse.
    private var bar: some View {
        HStack(spacing:0) {
            Label(Swatch(clip.text) != nil && clip.isWords ? "색" : clip.kind.name,systemImage:clip.kind.symbol)
                .font(.system(size:11,weight:.medium)).foregroundStyle(Color.muted)
            Spacer(minLength:8)
            if clip.kind == .link || clip.kind == .file { tool("arrow.up.forward.square","열기","⌘O") { model.openClips() } }
            if clip.kind == .image { tool("square.and.arrow.down","파일로 저장","⌘S") { model.saveImage() } }
            tool(clip.pinned ? "pin.fill" : "pin",clip.pinned ? "고정 풀기" : "고정","⌘P",tint:clip.pinned) { model.pin() }
            tool("pencil",clip.isWords ? "고치기" : "이름 붙이기","⌘E") { model.edit() }
            tool("trash","지우기","⌘⌫") { model.remove() }
            tool("ellipsis.circle","더 보기","⌘K") { model.openMenu() }
        }.padding(.leading,16).padding(.trailing,10).frame(height:40)
    }
    private func tool(_ symbol: String, _ name: String, _ key: String, tint: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button(action:run) { Image(systemName:symbol).font(.system(size:12.5)).frame(width:28,height:26).contentShape(Rectangle()) }
            .buttonStyle(.plain).focusable(false).foregroundStyle(tint ? Color.accentColor : .muted).help(name + " " + key).accessibilityLabel(name)
    }
    private func file(_ path: String) -> some View {
        let icon = Pictures.shared.icon(file:path)
        return HStack(spacing:10) {
            if let icon { Image(nsImage:icon).resizable().frame(width:28,height:28) }
            else { Image(systemName:"questionmark.square.dashed").font(.system(size:20)).foregroundStyle(Color.muted).frame(width:28,height:28) }
            VStack(alignment:.leading,spacing:1) {
                Text((path as NSString).lastPathComponent).font(.system(size:13)).lineLimit(1)
                Text(icon != nil ? ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath : "옮겨졌거나 지워졌습니다")
                    .font(.system(size:11)).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle)
            }
        }
    }
    static let source = "복사한 곳"
    /// What is known about a clip, as names and values. The first copy is told only when it was used again later.
    static func facts(_ clip: Clip, size: String? = nil, now: Date = Date()) -> [(String,String)] {
        var all = [(String,String)]()
        if let app = clip.app { all.append((source,app)) }
        all.append(("크기",size ?? clip.size))
        all.append(("마지막 사용",When.text(clip.used,now:now)))
        if clip.used.timeIntervalSince(clip.created) >= 60 { all.append(("처음 복사",When.text(clip.created,now:now))) }
        if clip.copies > 1 { all.append(("복사 횟수","\(clip.copies)번")) }
        return all
    }
}

/// Takes the place of the preview while several clips are chosen: what ↩ will do with them, in their order.
struct Several: View {
    @ObservedObject var model: ClipModel
    let clips: [Clip]
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            VStack(alignment:.leading,spacing:4) {
                Text("\(clips.count)개를 골랐습니다").font(.system(size:14,weight:.semibold))
                Text(Self.note(clips,pasting:model.prefs.paste && model.access)).font(.system(size:12)).foregroundStyle(Color.muted)
                    .fixedSize(horizontal:false,vertical:true)
            }.padding([.horizontal,.top],16)
            ScrollView {
                VStack(alignment:.leading,spacing:10) {
                    ForEach(Array(clips.enumerated()),id:\.element.id) { index,clip in
                        HStack(alignment:.firstTextBaseline,spacing:10) {
                            Text("\(index+1)").font(.system(size:11,weight:.semibold)).monospacedDigit().foregroundStyle(Color.white)
                                .frame(minWidth:18,minHeight:18).background(Circle().fill(Color.accentColor))
                            Text(Search.line(clip.title,Query(""),length:160)).font(.system(size:13)).lineLimit(2)
                        }.accessibilityElement(children:.combine)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(16)
            }.frame(maxHeight:.infinity)
            Divider()
            HStack(spacing:8) {
                Spacer(minLength:0)
                Button("선택 취소") { model.unmark() }.focusable(false)
                if clips.allSatisfy(\.isWords) { Button("하나로 합치기") { model.merge() }.focusable(false) }
            }.padding(.horizontal,16).frame(height:46)
        }
    }
    static func note(_ clips: [Clip], pasting: Bool) -> String {
        switch PastePlan.make(clips) {
        case .text: return "↩를 누르면 고른 순서대로 줄을 바꿔 가며 한 번에 " + (pasting ? "붙여넣습니다." : "복사합니다.")
        case .files(let paths): return "↩를 누르면 파일 \(paths.count)개를 한 번에 " + (pasting ? "붙여넣습니다." : "복사합니다.")
        case .series: return pasting ? "종류가 섞여 있어, ↩를 누르면 고른 순서대로 하나씩 이어서 붙여넣습니다." : "종류가 섞여 있어 한 번에 복사하지 못합니다. 바로 붙여넣기를 허용하면 하나씩 이어서 붙여넣습니다."
        default: return ""
        }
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

/// At the right end of the top bar while a newer version is known, as in every Dachs app.
struct UpdateBadge: View {
    @ObservedObject var updater: ClipUpdater
    var action: () -> Void
    var body: some View {
        if let text = updater.badge, let version = updater.pendingVersion {
            Button(action:action) {
                Label(text,systemImage:"arrow.down.circle").font(.system(size:11.5,weight:.semibold)).foregroundStyle(Color.white)
                    .padding(.horizontal,9).frame(height:22).background(Color.accentColor,in:Capsule()).fixedSize()
            }
            .buttonStyle(.plain).focusable(false)
            .help("DachsClip \(version) · 눌러서 업데이트 화면 열기").accessibilityLabel(text)
        }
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
                if model.prefs.paused {
                    Label("기록 멈춤",systemImage:"pause.fill").font(.system(size:11,weight:.medium)).foregroundStyle(Color.orange)
                        .padding(.horizontal,8).frame(height:22).background(Capsule().fill(Color.orange.opacity(0.14))).fixedSize()
                        .help("메뉴 막대 아이콘을 우클릭해 다시 켭니다")
                }
                if !model.text.isEmpty {
                    Text("\(model.shown.count)개").font(.system(size:12)).monospacedDigit().foregroundStyle(Color.muted).fixedSize()
                    Button { model.search("") } label: { Image(systemName:"xmark.circle.fill").font(.system(size:14)).frame(width:20,height:24).contentShape(Rectangle()) }
                        .buttonStyle(.plain).focusable(false).foregroundStyle(Color.muted).help("검색 지우기 esc").accessibilityLabel("검색 지우기")
                }
                UpdateBadge(updater:model.updater) { model.close(); model.openUpdates() }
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
            if let warning = model.warning {
                banner(warning,"exclamationmark.triangle",.orange) {
                    if #available(macOS 15.4,*), BoardAccess.all.contains(warning) {
                        Button("설정 열기") { model.close(); BoardAccess.open() }.controlSize(.small).focusable(false)
                    }
                    Button { model.dismiss() } label: { Image(systemName:"xmark").font(.system(size:11,weight:.medium)).frame(width:22,height:22).contentShape(Rectangle()) }
                        .buttonStyle(.plain).focusable(false).foregroundStyle(Color.muted).help("닫기").accessibilityLabel("경고 닫기")
                }
            }
            if !model.queue.isEmpty {
                banner("하나씩 붙여넣는 중 · \(model.queue.count)개 남음","list.number",.accentColor) { Button("그만두기") { model.endQueue() }.controlSize(.small).focusable(false) }
            }
            if model.shown.isEmpty && model.draft == nil { empty } else {
                HStack(spacing:0) {
                    list.frame(width:370).disabled(model.draft != nil).opacity(model.draft == nil ? 1 : 0.45)
                    Divider()
                    if let draft = model.draft { DraftEditor(model:model,draft:draft,live:live).frame(maxWidth:.infinity) }
                    else if model.marked.count > 1 { Several(model:model,clips:model.subjects).frame(maxWidth:.infinity) }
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
                                        if action.more.isEmpty { Button(action.title) { model.aim(clip); action.run() }.badge(action.key.isEmpty ? nil : Text(action.key)) }
                                        else { Menu(action.title) { ForEach(action.more,id:\.title) { part in Button(part.title) { model.aim(clip); part.run() } } } }
                                    }
                                }
                            }
                            .onTapGesture(count:2) { model.paste([clip]) }
                            .simultaneousGesture(TapGesture().onEnded {
                                if NSEvent.modifierFlags.contains(.command) { model.toggle(clip) } else { model.choose(clip) }
                            })
                    }
                }.padding(8)
            }.onChange(of:model.selected) { if let id = model.selected { reader.scrollTo(id) } }
        }
    }
    private func banner(_ text: String, _ symbol: String, _ color: Color, @ViewBuilder _ end: () -> some View) -> some View {
        HStack(spacing:10) {
            Label(text,systemImage:symbol).font(.system(size:12)).lineLimit(2).frame(maxWidth:.infinity,alignment:.leading)
            end()
        }.padding(.leading,16).padding(.trailing,12).padding(.vertical,7).background(color.opacity(0.14))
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
        let pasting = model.prefs.paste && model.access, asking = model.prefs.paste && !model.access && model.message.isEmpty
        return HStack(spacing:12) {
            if model.draft != nil { hint("⌘↩","저장"); hint("esc","취소") }
            else if !model.message.isEmpty { Text(model.message).foregroundStyle(Color.primary) }
            else if model.marked.count > 1 {
                hint("↩","\(model.marked.count)개 " + (pasting ? "붙여넣기" : "복사")); hint("⌥↩","하나씩 붙여넣기"); hint("⌘J","합치기"); hint("esc","선택 취소")
            } else {
                hint("↩",pasting ? "붙여넣기" : "복사"); hint("⇧↩","서식 없이"); hint("⇧↑↓","여러 개"); hint("⌘P","고정")
                // The request for permission needs the room.
                if !asking { hint("⌘E","고치기"); hint("⌘⌫","지우기"); hint("Tab","종류") }
            }
            Spacer(minLength:0)
            if asking { Button("바로 붙여넣기 허용") {
                model.close()
                // The settings explain the steps that macOS leaves out.
                if ControlPermission.current.perApp { model.openSettings() } else { ControlPermission.request() }
            }.buttonStyle(.link).focusable(false) }
            if model.draft == nil && model.message.isEmpty && model.current != nil {
                Button { model.openMenu() } label: { hint("⌘K","더 보기").contentShape(Rectangle()) }.buttonStyle(.plain).focusable(false)
            }
        }.font(.system(size:12)).lineLimit(1).padding(.horizontal,14).frame(height:36)
    }
    private func hint(_ key: String, _ name: String) -> some View {
        HStack(spacing:5) { Keycap(key:key); Text(name).foregroundStyle(Color.muted) }.fixedSize()
    }
}
