// Draws a plain clipboard icon on the 1024-point grid of the other Dachs apps. It stands in until there is artwork.
import AppKit
let folder = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
func color(_ hex: Int) -> NSColor { NSColor(srgbRed:CGFloat(hex>>16&255)/255,green:CGFloat(hex>>8&255)/255,blue:CGFloat(hex&255)/255,alpha:1) }
func round(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ hex: Int) {
    color(hex).setFill()
    NSBezierPath(roundedRect:CGRect(x:x,y:y,width:w,height:h),xRadius:r,yRadius:r).fill()
}
for points in [16,32,128,256,512] {
    for scale in [1,2] {
        let n = points*scale
        let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,
                                   colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)
        NSGraphicsContext.current!.cgContext.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
        round(100,100,824,824,185.4,0x0F4F57)
        round(372,222,400,500,44,0x8F9BE0)
        round(262,262,440,540,48,0xF7EFDC)
        round(382,748,200,96,40,0xA8DDCB)
        for (y,width) in [(620,300),(530,300),(440,190)] { round(332,CGFloat(y),CGFloat(width),36,18,0xC9B68F) }
        try! rep.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("icon_\(points)x\(points)\(scale == 1 ? "" : "@2x").png"))
    }
}
