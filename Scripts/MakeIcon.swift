// Package an illustrated transparent icon on the same 1024-point grid as the other Dachs apps.
// Run via build.sh. The approved artwork in Assets stays untouched.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count == 3 else { fatalError("Usage: MakeIcon.swift source.png destination.iconset") }
let input = URL(fileURLWithPath: CommandLine.arguments[1])
let folder = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
func canvas(_ w: Int, _ h: Int) -> CGContext {
    let format = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    guard let c = CGContext(data:nil, width:w, height:h, bitsPerComponent:8,
                            bytesPerRow:4*w, space:srgb, bitmapInfo:format) else { fatalError("Icon canvas failed") }
    c.interpolationQuality = .high
    return c
}
guard let src = CGImageSourceCreateWithURL(input as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { fatalError("Cannot open icon") }

// Use the solid tile as the bounding box. A few isolated edge pixels should never change the inset.
let w = image.width, h = image.height
let sample = canvas(w, h)
sample.draw(image, in: CGRect(x:0,y:0,width:w,height:h))
let rgba = sample.data!.assumingMemoryBound(to: UInt8.self)
var columns = [Int](repeating:0, count:w), rows = [Int](repeating:0, count:h)
for y in 0..<h {
    for x in 0..<w where rgba[(y*w + x)*4 + 3] > 128 {
        columns[x] += 1
        rows[y] += 1
    }
}
guard let x0 = columns.firstIndex(where:{ $0 > h/8 }), let x1 = columns.lastIndex(where:{ $0 > h/8 }),
      let y0 = rows.firstIndex(where:{ $0 > w/8 }), let y1 = rows.lastIndex(where:{ $0 > w/8 }),
      let art = image.cropping(to: CGRect(x:x0, y:y0, width:x1-x0+1, height:y1-y0+1)) else {
    fatalError("No solid artwork in input")
}

let grid = canvas(1024,1024)
let body = CGRect(x:100, y:100, width:824, height:824)
let mask = CGPath(roundedRect:body, cornerWidth:185.4, cornerHeight:185.4, transform:nil)
grid.addPath(mask)
grid.clip()
let pixel = ((y0+y1)/2*w + x0 + 5) * 4
grid.setFillColor(red: CGFloat(rgba[pixel])/255, green: CGFloat(rgba[pixel+1])/255,
                  blue: CGFloat(rgba[pixel+2])/255, alpha:1)
grid.fill(body)
grid.draw(art, in: body.insetBy(dx:-8,dy:-8))
let master = grid.makeImage()!
// Leave out 16 and 32 pixels. macOS 26 and later puts those on a gray plate, but scales a larger picture down without one.
for points in [16,32,128,256,512] {
    for scale in [1,2] {
        let n = points*scale
        guard n > 32 else { continue }
        let output = canvas(n,n)
        output.draw(master, in:CGRect(x:0,y:0,width:n,height:n))
        let suffix = scale == 1 ? "" : "@2x"
        let url = folder.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil),
              let rendered = output.makeImage() else { fatalError("Cannot create icon") }
        CGImageDestinationAddImage(dest, rendered, nil)
        guard CGImageDestinationFinalize(dest) else { fatalError("Cannot write icon") }
    }
}
