// From the project root: swift Tools/Social.swift [output.png]
// Offline, 1200 x 630 sRGB. Uses the F1 icon paths and Assets/Wordmark.svg.
import AppKit
import ImageIO
let target = URL(fileURLWithPath:CommandLine.arguments.dropFirst().first ?? "Download/share.png")
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
let c = CGContext(data:nil,width:1200,height:630,bitsPerComponent:8,bytesPerRow:4800,space:rgb,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
typealias P = CGPoint
typealias R = CGRect
func color(_ v:Int,_ a:CGFloat=1)->CGColor {
    CGColor(colorSpace:rgb,components:[CGFloat(v >> 16)/255,CGFloat((v >> 8)&255)/255,CGFloat(v&255)/255,a])!
}
func gradient(_ values:[Int],_ start:P,_ end:P) {
    let g = CGGradient(colorsSpace:rgb,colors:values.map{color($0)} as CFArray,locations:nil)!
    c.drawLinearGradient(g,start:start,end:end,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
}
func rect(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat=3)->CGPath {
    CGPath(roundedRect:R(x:x,y:y,width:w,height:h),cornerWidth:r,cornerHeight:r,transform:nil)
}
func fill(_ path:CGPath,_ col:Int,_ a:CGFloat=1){c.setFillColor(color(col,a));c.addPath(path);c.fillPath()}
func stroke(_ path:CGPath,_ col:Int,_ a:CGFloat=1,_ width:CGFloat=1){
    c.addPath(path);c.setStrokeColor(color(col,a));c.setLineWidth(width);c.strokePath()
}
func line(_ x:CGFloat,_ y:CGFloat,_ x2:CGFloat,_ y2:CGFloat,_ alpha:CGFloat,_ weight:CGFloat=1,_ col:Int=0xFFFFFF){
    let p = CGMutablePath();p.move(to:P(x:x,y:y));p.addLine(to:P(x:x2,y:y2));stroke(p,col,alpha,weight)
}
func inside(_ body:()->Void) {c.saveGState();body();c.restoreGState()}
c.translateBy(x:0,y:630);c.scaleBy(x:1,y:-1)
c.setLineCap(.round);c.setLineJoin(.round)
gradient([0xF9F7F1,0xF2F1EB,0xD8D7D3],P(x:0,y:90),P(x:1180,y:540))
let ink=0x21211F
let outlines = [
    "M 84.9 130.7 C 84.9 125.8 87.5 122.5 92.6 120.9 L 313.6 64.2 C 315 63.8 315.8 64.5 315.8 65.9 L 315.8 122.1 C 315.8 126.5 313.3 129.7 309.7 130.6 L 87.1 190.2 C 85.6 190.6 84.9 190 84.9 188.6 Z",
    "M 188.7 194.6 C 188.7 189.3 191.8 185.9 196.5 184.5 L 340.5 146.6 C 342 146.2 342.6 146.9 342.6 148.1 L 342.6 198 C 342.6 202.2 340.4 205.3 336.2 206.4 L 191 248.3 C 189.5 248.7 188.7 248.1 188.7 246.6 Z",
    "M 49.5 273.8 C 49.5 269.4 51.5 266.1 55.4 264.9 L 168.6 230.6 C 169.9 230.2 170.6 230.8 170.6 232.2 L 170.6 295.6 C 170.6 298.6 169 300.4 166.1 301.3 L 51.6 335.3 C 50.1 335.7 49.5 335.1 49.5 333.8 Z"
]
func path(_ d: String) -> CGPath {
    let shape = CGMutablePath()
    var terms = d.split(separator: " ").makeIterator()
    func point() -> CGPoint { CGPoint(x: Double(terms.next()!)!, y: Double(terms.next()!)!) }
    while let command = terms.next() {
        switch command {
        case "M": shape.move(to: point())
        case "L": shape.addLine(to: point())
        case "C":
            let a = point(), b = point(), end = point()
            shape.addCurve(to: end, control1: a, control2: b)
        case "Z": shape.closeSubpath()
        default: fatalError("Unrecognized path command")
        }
    }
    return shape
}
inside {
    c.translateBy(x:66,y:75);c.scaleBy(x:0.185,y:0.185)
    let tile=CGPath(roundedRect:R(x:0,y:0,width:386,height:400),cornerWidth:112,cornerHeight:116,transform:nil)
    fill(tile,0xF4ECE1);stroke(tile,ink,0.14,5)
    for d in outlines {fill(path(d),ink)}
}
func title(_ s:String,_ x:CGFloat,_ y:CGFloat,_ size:CGFloat,_ kern:CGFloat,_ weight:NSFont.Weight,_ v:Int=0x21211F) {
    let font=NSFont.systemFont(ofSize:size,weight:weight)
    let attrs:[NSAttributedString.Key:Any]=[.font:font,.kern:kern,.foregroundColor:NSColor(cgColor:color(v))!]
    let line=CTLineCreateWithAttributedString(NSAttributedString(string:s,attributes:attrs))
    inside {c.translateBy(x:x,y:y);c.scaleBy(x:1,y:-1);c.textMatrix = .identity;c.textPosition = .zero;CTLineDraw(line,c)}
}
title("浮光",157,127,41,0,.semibold)
let markURL = URL(fileURLWithPath:"Assets/Wordmark.svg")
guard let mark = NSImage(contentsOf:markURL), mark.size.width > 0, mark.size.height > 0 else {
    fatalError("Run from the project root with the original Assets/Wordmark.svg")
}
inside {
    let width: CGFloat = 254
    let height = width * mark.size.height / mark.size.width
    let box = R(x: 251, y: 112 - height / 2, width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
    mark.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}
title("窗口自由拼合",62,292,82,-3.6,.semibold)
title("文件就地处理",62,396,82,-3.6,.semibold)
title("Tile windows. Edit in place.",68,509,35,-1.1,.medium,0x595953)
inside {
    c.translateBy(x:578,y:37); c.scaleBy(x:1.18,y:1.18)
    for x in stride(from:12,through:536,by:29) {
        for y in stride(from:36,through:505,by:29) {
            let xx=CGFloat(x), yy=CGFloat(y)-xx*0.26
            fill(rect(xx,yy,1.6,1.6,0.8),ink,0.20)
        }
    }
    for x:CGFloat in [46,102,255,459,502] {line(x,36,x,468,0.13,0.7,ink)}
    for y:CGFloat in [167,272,390,491] {line(8,y,526,y-139,0.17,0.7,ink)}
    for (x,y):(CGFloat,CGFloat) in [(46,155),(459,370),(502,139),(102,244)] {
        line(x-6,y,x+6,y,0.52,1.1,ink);line(x,y-6,x,y+6,0.52,1.1,ink)
    }
    func pane(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ content:()->Void) {
        inside {
            c.concatenate(CGAffineTransform(a:1,b:-0.267,c:0,d:1,tx:x,ty:y))
            let rim=rect(0,0,w,h,10)
            for (blur,alpha):(CGFloat,CGFloat) in [(28,0.54),(9,0.58)] {
                inside {
                    c.setShadow(offset:CGSize(width:-blur/2,height:-blur*0.73),blur:blur,color:color(0x12120E,alpha))
                    fill(rect(-4,8,w,h,10),0x090907)
                }
            }
            fill(rect(-3,6,w,h,10),0x080808)
            fill(rect(-1,2,w,h,10),0x444440)
            inside {
                c.addPath(rim);c.clip()
                gradient([0x50504D,0x2C2D2B,0x1D1E1C,0x10110F],P(x:0,y:2),P(x:w,y:h))
            }
            stroke(rim,0xF4F3EE,0.7,1.1)
            stroke(rect(2,2,w-4,h-4,8),0xFFFFFF,0.18,0.8)
            for i in 0..<3 {fill(rect(CGFloat(15+i*12),14,7,7,3.5),0xFFFCF4,1-CGFloat(i)*0.33)}
            content()
        }
    }
    pane(46,349,187,101){
        line(14,32,173,32,0.22)
        for x:CGFloat in [15,69,123] {
            stroke(rect(x,46,47,39),0xFFFFFA,0.54,1.3)
            line(x+1,78,x+21,60,0.6,1.3);line(x+21,60,x+45,83,0.6,1.3)
            fill(rect(x+31,53,6,6),0xFFFFFF,0.67)
        }
    }
    pane(250,224,242,94){
        line(18,42,112,42,0.88,4)
        for (y,end):(CGFloat,CGFloat) in [(56,218),(66,152),(76,182)] {line(17,y,end,y,0.38,2.6)}
    }
    pane(100,130,355,103){
        line(14,32,340,32,0.2);line(103,32,103,86,0.2)
        line(18,48,81,48,0.53,3.6);line(18,61,56,61,0.45,3.6);line(18,74,69,74,0.42,3.6)
        for x:CGFloat in [123,198,273] {
            stroke(rect(x,44,58,41,4),0xFFFFFF,0.79,1.7);line(x+29,44,x+29,85,0.8,1.6)
            if x>130 {line(x>250 ? x : x+29,64.5,x+58,64.5,0.8,1.6)}
        }
        fill(rect(199,45,27,39),0xF4F0E7)
    }
    inside {
        c.translateBy(x:303,y:171);c.rotate(by:-0.16)
        let p=path("M 0 0 L 0 45 L 11 36 L 19 54 L 29 49 L 20 31 L 36 30 Z")
        c.setShadow(offset:CGSize(width:-2,height:-5),blur:7,color:color(0,0.6))
        fill(p,0x191918);stroke(p,0xFFFAF1,1,3.4)
    }
}
let output=CGImageDestinationCreateWithURL(target as CFURL,"public.png" as CFString,1,nil)!
CGImageDestinationAddImage(output,c.makeImage()!,nil)
precondition(CGImageDestinationFinalize(output))
