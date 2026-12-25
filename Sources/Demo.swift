import AppKit
import SwiftUI

/// Made-up clips for the pictures and the checks. Nothing here reads the real clipboard.
enum Demo {
    static func picture(_ width: Int, _ height: Int, words: String? = nil) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width,pixelsHigh:height,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,
                                   isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)
        let area = CGRect(x:0,y:0,width:width,height:height)
        NSGradient(starting:NSColor(srgbRed:0.93,green:0.96,blue:0.95,alpha:1),ending:NSColor(srgbRed:0.72,green:0.84,blue:0.83,alpha:1))?.draw(in:area,angle:-60)
        if let words {
            (words as NSString).draw(in:area.insetBy(dx:CGFloat(width)*0.08,dy:CGFloat(height)*0.2),withAttributes:[
                .font:NSFont.systemFont(ofSize:CGFloat(height)/7,weight:.semibold),.foregroundColor:NSColor(srgbRed:0.05,green:0.25,blue:0.27,alpha:1)])
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using:.png,properties:[:])!
    }
    static func text(_ text: String, _ app: String, _ bundle: String, minutes: Double, pinned: Bool = false) -> Captured {
        var clip = Clip(kind:Board.isLink(text) ? .link : .text,text:text,bundle:bundle,app:app)
        clip.used = Date().addingTimeInterval(-minutes*60)
        clip.created = clip.used
        clip.pinned = pinned
        clip.digest = Board.digest(clip.kind,[Data(text.utf8)])
        clip.bytes = text.utf8.count
        return Captured(clip:clip,payload:[[NSPasteboard.PasteboardType.string.rawValue:Data(text.utf8)]])
    }
    static func clips() -> [Captured] {
        let data = picture(1200,760,words:"4분기 매출 보고\n전년보다 18% 성장")
        var image = Clip(kind:.image,text:"4분기 매출 보고\n전년보다 18% 성장",bundle:"com.apple.Preview",app:"미리보기")
        image.used = Date().addingTimeInterval(-26*60)
        image.width = 1200; image.height = 760; image.bytes = data.count; image.digest = "demo-image"; image.scanned = true
        var file = Clip(kind:.file,files:["/Applications/Safari.app","/System/Applications/Notes.app"],bundle:"com.apple.finder",app:"Finder")
        file.used = Date().addingTimeInterval(-95*60)
        file.digest = "demo-file"
        return [
            text("신제품 기획안 2차 검토 의견입니다.\n\n1. 첫 화면에서 가격을 먼저 보여 줍니다.\n2. 신청 단계는 세 개에서 두 개로 줄입니다.\n3. 출시일은 3월 첫째 주로 정합니다.","메모","com.apple.Notes",minutes:0.5),
            text("https://bananapanya.com/apps/dachsdeck/","Safari","com.apple.Safari",minutes:4),
            text("서울특별시 중구 세종대로 110","지도","com.apple.Maps",minutes:12,pinned:true),
            Captured(clip:image,payload:[[NSPasteboard.PasteboardType.png.rawValue:data]]),
            text("git log --oneline --since=yesterday","터미널","com.apple.Terminal",minutes:41),
            Captured(clip:file,payload:[]),
            text("안녕하세요. 보내 주신 자료 잘 받았습니다.\n금요일까지 검토해서 답장드리겠습니다.","Mail","com.apple.mail",minutes:1500,pinned:true),
            text("회의 시간 후보: 화요일 오전 10시, 수요일 오후 2시","캘린더","com.apple.iCal",minutes:1600),
        ]
    }
    static func model(_ clips: [Captured] = clips(), vault: Vault? = nil) -> ClipModel {
        let history = History(vault:vault)
        for clip in clips.reversed() { history.add(clip) }
        let name = "com.bananapanya.dachsclip.demo.\(UUID().uuidString)"
        let store = UserDefaults(suiteName:name)!
        store.removePersistentDomain(forName:name)
        let model = ClipModel(history:history,board:NSPasteboard.withUniqueName(),store:store)
        model.access = true
        return model
    }

    static func render(_ folder: URL) {
        try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let dark = CommandLine.arguments.contains("--dark")
        NSApp.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
        let model = model()
        let panel = ClipPanel(model,interactive:false)
        let settings = NSWindow(contentRect:CGRect(origin:.zero,size:SettingsView.size),styleMask:[.borderless],backing:.buffered,defer:false)
        settings.isReleasedWhenClosed = false
        settings.contentView = NSHostingView(rootView:SettingsView(model:model))
        for window in [panel,settings] { window.setFrameOrigin(CGPoint(x:-30000,y:-30000)); window.orderBack(nil) }
        func save(_ name: String, _ window: NSWindow) {
            RunLoop.main.run(until:Date()+0.6)
            guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { return }
            view.cacheDisplay(in:view.bounds,to:rep)
            try? rep.representation(using:.png,properties:[:])?.write(to:folder.appendingPathComponent(name + ".png"))
        }
        save("DachsClip",panel)
        model.search("ㄱㅎㅇ"); save("Search",panel)
        model.search("매출"); save("Image",panel)
        model.search(""); model.step(1,marking:true); model.step(1,marking:true); save("Several",panel)
        model.show(); model.selected = model.shown[5].id; save("Files",panel)
        model.search("없는 말"); save("Empty",panel)
        model.show(); model.selected = model.shown[2].id; model.edit(); model.draft?.name = "회사 주소"; save("Edit",panel)
        model.saveDraft()
        model.history.add(text("#2A64DB","Safari","com.apple.Safari",minutes:0)); model.show(); save("Color",panel)
        save("Settings",settings)
        model.show()
        model.updater.available = "9.9.9"
        model.warning = "읽지 못한 기록 2개가 있습니다"
        for clip in model.shown.prefix(3) { model.toggle(clip) }
        model.startQueue(); model.show(); save("Notices",panel)
        settings.contentView = NSHostingView(rootView:SettingsView(model:model,updates:true)); save("SettingsUpdate",settings)
        exit(0)
    }
}
