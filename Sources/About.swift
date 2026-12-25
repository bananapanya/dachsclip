import AppKit

enum ProjectLink {
    static let website = URL(string:"https://bananapanya.com/apps/dachsclip/")!
    static let repository = URL(string:"https://github.com/bananapanya/dachsclip")!
    static let issues = URL(string:"https://github.com/bananapanya/dachsclip/issues")!
    static let sponsor = URL(string:"https://github.com/sponsors/splatoon-git")!
    static let all: [(String,URL)] = [("웹사이트",website),("GitHub",repository),("문의",issues),("후원하기",sponsor)]
}

enum AboutPanel {
    static let summary = "복사한 것을 모아 두고 초성으로 찾는 도구"
    static func show() {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.paragraphSpacing = 6
        let plain: [NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize:NSFont.smallSystemFontSize),.paragraphStyle:style,
                                                   .foregroundColor:NSColor.labelColor]
        let text = NSMutableAttributedString(string:summary + "\n",attributes:plain)
        for (index,(title,url)) in ProjectLink.all.enumerated() {
            if index > 0 { text.append(NSAttributedString(string:"  ·  ",attributes:plain)) }
            var link = plain
            link[.link] = url
            text.append(NSAttributedString(string:title,attributes:link))
        }
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options:[.credits:text])
    }
}
