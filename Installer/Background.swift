import AppKit

func draw(_ scale: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:660*scale,pixelsHigh:400*scale,bitsPerSample:8,
                               samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    rep.size = NSSize(width:660,height:400)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)
    defer { NSGraphicsContext.restoreGraphicsState() }
    let ink = NSColor(srgbRed:0.04,green:0.17,blue:0.18,alpha:1)
    let accent = NSColor(srgbRed:0.02,green:0.36,blue:0.36,alpha:1)
    let paper = NSColor(srgbRed:0.88,green:0.95,blue:0.92,alpha:1)
    NSGradient(starting:paper,ending:.white)!.draw(in:NSRect(origin:.zero,size:rep.size),angle:90)
    func line(_ text:String, _ y:CGFloat, _ font:NSFont, _ color:NSColor) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        (text as NSString).draw(in:CGRect(x:0,y:y,width:660,height:45),withAttributes:[.font:font,.foregroundColor:color,.paragraphStyle:style])
    }
    line("DachsClip",324,.systemFont(ofSize:30,weight:.bold),ink)
    line("앱을 오른쪽 응용 프로그램 폴더로 드래그하세요.",277,.systemFont(ofSize:15,weight:.medium),ink)
    NSColor.white.withAlphaComponent(0.72).setFill()
    for x in [160,500] { NSBezierPath(roundedRect:CGRect(x:x-84,y:94,width:168,height:183),xRadius:26,yRadius:26).fill() }
    let arrow = NSBezierPath()
    arrow.move(to:.init(x:281,y:201)); arrow.line(to:.init(x:379,y:201))
    arrow.move(to:.init(x:360,y:218)); arrow.line(to:.init(x:379,y:201)); arrow.line(to:.init(x:360,y:184))
    arrow.lineWidth = 5
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    accent.setStroke()
    arrow.stroke()
    line("Drag DachsClip into Applications",16,.systemFont(ofSize:15,weight:.medium),accent)
    return rep
}
let file = URL(fileURLWithPath:CommandLine.arguments[1])
try NSBitmapImageRep.representationOfImageReps(in:[draw(1),draw(2)],using:.tiff,properties:[:])!.write(to:file)
