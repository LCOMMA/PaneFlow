// Run from PaneFlow with: xcrun swift Tools/Guides.swift
// Optional arguments: windows | folders | editor, --inspect (decoded frames)
// Offline illustrated walkthroughs. No desktop capture, input, or user documents.
import AppKit
import AVFoundation
import CoreVideo

typealias D = CGFloat
typealias P = CGPoint
typealias R = CGRect
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let fps: Int32 = 30, W = 1280, H = 800
let paper = 0xF6F3ED, black = 0x232422, muted = 0x676B6B, white = 0xFFFFFF
let blue = 0x166ACD, graphite = 0x30373D, frost = 0xF8FAFB, gold = 0xFFCE69
var c: CGContext!
func box(_ x:D, _ y:D, _ w:D, _ h:D) -> R { R(x:x,y:y,width:w,height:h) }
func pt(_ x:D,_ y:D) -> P { P(x:x,y:y) }
func color(_ hex:Int, _ alpha:D=1) -> NSColor {
    NSColor(srgbRed: D(hex>>16 & 255)/255, green:D(hex>>8 & 255)/255, blue:D(hex & 255)/255, alpha:alpha)
}
func state(_ fn:()->Void) { c.saveGState(); fn(); c.restoreGState() }
func roundrect(_ r:R,_ radius:D) -> CGPath {
    CGPath(roundedRect:r,cornerWidth:min(radius,r.width/2),cornerHeight:min(radius,r.height/2),transform:nil)
}
func fill(_ r:R,_ radius:D,_ hex:Int,_ opacity:D=1) {
    guard r.width > 0 && r.height > 0 else {return}
    c.setFillColor(color(hex,opacity).cgColor)
    c.addPath(roundrect(r,radius));c.fillPath()
}
func border(_ r:R,_ radius:D,_ hex:Int,_ width:D=1,_ opacity:D=1) {
    c.setLineWidth(width);c.setStrokeColor(color(hex,opacity).cgColor)
    c.addPath(roundrect(r,radius));c.strokePath()
}
func circle(_ x:D,_ y:D,_ r:D,_ hex:Int,_ opacity:D=1) {
    c.setFillColor(color(hex,opacity).cgColor);c.fillEllipse(in:box(x-r,y-r,2*r,2*r))
}
func clip(_ r:R,_ rad:D,_ draw:()->Void) {
    state {c.addPath(roundrect(r,rad));c.clip();draw()}
}
func line(_ a:P,_ b:P,_ hex:Int,_ width:D=1,_ alpha:D=1) {
    c.setStrokeColor(color(hex,alpha).cgColor);c.setLineWidth(width);c.setLineCap(.round)
    c.move(to:a);c.addLine(to:b);c.strokePath()
}
func shape(_ points:[P],_ hex:Int,_ alpha:D=1) {
    c.beginPath();c.addLines(between:points);c.closePath()
    c.setFillColor(color(hex,alpha).cgColor);c.fillPath()
}
func gradient(_ start:P,_ end:P,_ a:Int,_ b:Int) {
    let g = CGGradient(colorsSpace:space,colors:[color(a).cgColor,color(b).cgColor] as CFArray,locations:nil)!
    c.drawLinearGradient(g,start:start,end:end,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
}
func shadow(_ r:R,_ rad:D,_ bg:Int=white,_ amount:D=0.18,_ blur:D=24,_ opacity:D=1) {
    state {
        c.setShadow(offset:CGSize(width:0,height:-8),blur:blur,color:color(0x1A2838,amount).cgColor)
        fill(r,rad,bg,opacity)
    }
}
func text(_ string:String,_ x:D,_ cy:D,_ size:D,_ weight:NSFont.Weight = .regular,
          _ hex:Int=black,_ alignment:NSTextAlignment = .left,_ maxWidth:D=1220) {
    var attrs:[NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:color(hex)]
    let s = string as NSString
    var dim = s.size(withAttributes:attrs)
    if dim.width>maxWidth {
        attrs[.font] = NSFont.systemFont(ofSize:floor(size*maxWidth/dim.width),weight:weight)
        dim = s.size(withAttributes:attrs)
    }
    let xx = alignment == .center ? x-dim.width/2 : (alignment == .right ? x-dim.width : x)
    s.draw(at:pt(xx.rounded(),(cy-dim.height/2).rounded()),withAttributes:attrs)
}
var symbols = [String:NSImage]()
func symbol(_ name:String,_ x:D,_ y:D,_ size:D,_ hex:Int=muted) {
    let key = "\(name)-\(Int(size))-\(hex)"
    if symbols[key] == nil {
        let cfg = NSImage.SymbolConfiguration(pointSize:size,weight:.medium)
            .applying(.init(paletteColors:[color(hex)]))
        symbols[key] = NSImage(systemSymbolName:name,accessibilityDescription:nil)?.withSymbolConfiguration(cfg)
    }
    guard let im = symbols[key] else {return}
    let f = size/max(im.size.width,im.size.height),w=im.size.width*f,h=im.size.height*f
    im.draw(in:box(x-w/2,y-h/2,w,h),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
}
func image(_ im:CGImage,_ r:R) {
    state {
        c.interpolationQuality = .high
        c.translateBy(x:r.minX,y:r.maxY); c.scaleBy(x:1,y:-1)
        c.draw(im,in:box(0,0,r.width,r.height))
    }
}
func canvas(_ width:Int,_ height:Int,_ draw:()->Void) -> CGImage {
    let saved = c
    c = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,
                  space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x:0,y:D(height));c.scaleBy(x:1,y:-1)
    draw()
    let output = c.makeImage()!
    c = saved
    return output
}
func progress(_ t:D,_ a:D,_ b:D) -> D { min(1,max(0,(t-a)/(b-a))) }
func ease(_ t:D,_ a:D,_ b:D) -> D {let f = progress(t,a,b); return f*f*(3-2*f)}
func mix(_ a:D,_ b:D,_ f:D) -> D {a+(b-a)*f}
func mix(_ a:R,_ b:R,_ f:D) -> R {
    box(mix(a.minX,b.minX,f),mix(a.minY,b.minY,f),mix(a.width,b.width,f),mix(a.height,b.height,f))
}
typealias Key = (D,D,D)
func position(_ keys:[Key],_ t:D) -> P {
    var start = keys[0]
    for stop in keys.dropFirst() {
        if t <= stop.0 {
            let f = ease(t,start.0,stop.0)
            let arch = min(24,hypot(start.1-stop.1,start.2-stop.2)*0.09)*sin(f * .pi)
            return pt(mix(start.1,stop.1,f),mix(start.2,stop.2,f)-arch)
        }
        start = stop
    }
    return pt(start.1,start.2)
}
func appear(_ f:D,_ anchor:P,_ draw:()->Void) {
    if f <= 0 {return}
    state {
        c.setAlpha(f)
        c.beginTransparencyLayer(auxiliaryInfo:nil)
        c.translateBy(x:anchor.x,y:anchor.y); c.scaleBy(x:0.91+f*0.09,y:0.91+f*0.09)
        c.translateBy(x:-anchor.x,y:-anchor.y)
        draw()
        c.endTransparencyLayer()
    }
}
func pointer(_ p:P,_ t:D,_ taps:[D],_ held:Bool=false,_ resize:Bool=false) {
    if held {circle(p.x,p.y,21,0x2389FE,0.17);border(box(p.x-20,p.y-20,40,40),20,0x457DC4,1.5,0.9)}
    for tap in taps where t>=tap && t<tap+0.52 {
        let f = progress(t,tap,tap+0.52), r=10+32*(1-pow(1-f,2))
        circle(p.x,p.y,r,blue,0.14*(1-f))
        border(box(p.x-r,p.y-r,2*r,2*r),r,white,5,1-f)
        border(box(p.x-r,p.y-r,2*r,2*r),r,blue,2.7,1-f)
    }
    state {
        c.translateBy(x:p.x,y:p.y)
        let points = resize
            ? [pt(-20,0),pt(-9,-10),pt(-9,-3),pt(9,-3),pt(9,-10),pt(20,0),pt(9,10),pt(9,3),pt(-9,3),pt(-9,10)]
            : [pt(0,0),pt(0,31),pt(8,23),pt(14,36),pt(20,33),pt(14,21),pt(26,21)]
        c.setShadow(offset:CGSize(width:1,height:-2),blur:4,color:color(black,0.35).cgColor)
        c.setLineJoin(.round); c.setLineWidth(3.6); c.setStrokeColor(color(white).cgColor)
        c.addLines(between:points);c.closePath();c.strokePath()
        c.setShadow(offset:.zero,blur:0,color:nil)
        shape(points,0x141718)
    }
}

let logo = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(URL(fileURLWithPath:"Assets/Icon.png") as CFURL,nil)!,0,nil)!
// Load the same vector lettering as the download page, once at high resolution.
// A missing or unreadable asset must not silently produce unbranded exports.
func brandLockup() {
    let icon = box(19,7,55,55)
    guard let source = NSImage(contentsOfFile:"Assets/Wordmark.svg"),
          source.size.width>0, source.size.height>0 else {fatalError("Missing Assets/Wordmark.svg")}
    let height:D=21
    let width=height*source.size.width/source.size.height
    var sample=box(0,0,width*4,height*4)
    guard let wordmark=source.cgImage(forProposedRect:&sample,context:nil,hints:nil)
        else {fatalError("Cannot render Assets/Wordmark.svg")}
    image(logo,icon)
    image(wordmark,box(icon.maxX+5,icon.midY-height/2,width,height))
}
let backdrop = canvas(W,H) {
    fill(box(0,0,1280,800),0,paper)
    clip(box(20,70,1240,610),24) {
        gradient(pt(100,70),pt(1190,650),0xCCD4D6,0xE4DBCF)
        for (i,tint) in [0xB0C2CF,0xA8B8C2,0x98ACBD,0x839CB5].enumerated() {
            let a = D(i)*64
            c.move(to:pt(0,223+a))
            c.addCurve(to:pt(1280,405+a),control1:pt(505,63+a),control2:pt(536,965-a*1.4))
            c.addLine(to:pt(1280,770));c.addLine(to:pt(0,770));c.closePath()
            c.setFillColor(color(tint,0.26).cgColor);c.fillPath()
        }
    }
    border(box(20,70,1240,610),24,0x687983,1,0.22)
    brandLockup()
}

// Original geometric seascape. Shared geometry ensures the 1:1 crop
// displayed in Finder agrees exactly with the crop preview.
func coast(_ dusk:Bool) -> CGImage {
    canvas(1200,750) {
        gradient(pt(0,0),pt(0,408),dusk ? 0xCC8879 : 0x77A5BE,dusk ? 0xFFE0AD : 0xF0E9CC)
        circle(414,204,78,0xFFF4D7)
        for (x,y,w) in [(75,142,155),(204,121,61),(180,182,174),(609,196,120),(811,134,219),(888,161,251)] {
            fill(box(D(x),D(y),D(w),5),2.5,white,0.44)
        }
        shape([pt(0,303),pt(118,227),pt(161,239),pt(181,229),pt(260,260),pt(333,302),pt(418,334),pt(512,355),pt(728,399),pt(0,420)],0x9CA9AB)
        shape([pt(0,243),pt(72,266),pt(174,301),pt(206,330),pt(318,351),pt(384,395),pt(0,412)],0x617F8C)
        clip(box(0,384,1200,366),0) {
            gradient(pt(0,384),pt(0,750),dusk ? 0xAC8D85:0x619AA9,dusk ? 0x42556B:0x235D76)
            for i in 0..<185 {
                let x = D((i*i*657+113)%1200), y = D((i*321+32)%365+384)
                line(pt(x,y),pt(x+D(20+i*73%127),y),0xC3DAE2,D(i%3+1),0.36)
            }
            for i in 0..<39 {
                let x = 410 + sin(D(i)*31)*D(6+i*2),y=D(392+i*7),w=D(16+i*7%115)
                line(pt(x-w/2,y),pt(x+w/2,y),0xFFEEBB,4,0.64)
            }
        }
        shape([pt(1200,257),pt(1038,309),pt(958,336),pt(785,357),pt(668,383),pt(661,434),pt(620,478),pt(541,521),pt(724,588),pt(877,683),pt(1200,734)],0x384E4E)
        shape([pt(1200,259),pt(1009,309),pt(873,331),pt(745,360),pt(656,385),pt(819,396),pt(941,437),pt(1200,481)],0x889676)
        shape([pt(669,393),pt(715,405),pt(754,481),pt(689,456),pt(599,517),pt(558,516),pt(640,461)],0xA98D76)
        shape([pt(1200,524),pt(1050,450),pt(958,462),pt(887,519),pt(913,562),pt(753,618),pt(576,750),pt(1200,750)],0x536857)
        shape([pt(1200,553),pt(992,505),pt(956,547),pt(1027,590),pt(938,621),pt(801,647),pt(660,750),pt(1200,750)],0xB9A376)
        shape([pt(1199,598),pt(1090,587),pt(992,711),pt(812,750),pt(1200,750)],0x374947)
        // Lighthouse, roof, rail and keepers' cottages.
        fill(box(811,308,94,45),0,0xF9EACE)
        shape([pt(808,309),pt(826,283),pt(899,283),pt(913,309)],0xB45C3D)
        for i in 0..<3 {fill(box(D(827+i*25),318,9,15),1,graphite)}
        shape([pt(757,366),pt(773,222),pt(807,222),pt(823,366)],0xFFF2D8)
        shape([pt(807,222),pt(823,366),pt(797,366),pt(797,222)],0xD1BF9E)
        shape([pt(766,278),pt(813,278),pt(817,310),pt(763,310)],0xC34E36)
        fill(box(761,218,58,8),1,0x343E3C)
        fill(box(773,193,34,25),0,0x354246)
        fill(box(781,197,18,17),2,0xFFE8AF)
        shape([pt(765,194),pt(790,171),pt(815,194)],0xAB482D)
        line(pt(790,171),pt(790,155),black,3)
        fill(box(782,341,13,25),2,graphite)
        for i in 0..<4 {
            let x = D(519+i*33),y = D(132+[15,1,20,32][i])
            line(pt(x-11,y-5),pt(x,y),graphite,2.5)
            line(pt(x,y),pt(x+13,y-7),graphite,2.5)
        }
        for (x,y,s) in [(242,504,1.0),(479,457,0.55)] {
            state {
                c.translateBy(x:D(x),y:D(y));c.scaleBy(x:s,y:s)
                shape([pt(0,-82),pt(0,0),pt(-35,0)],0xFFF6DF)
                shape([pt(5,-58),pt(5,0),pt(36,0)],0xF2D3A6)
                shape([pt(-40,6),pt(45,6),pt(31,17),pt(-29,17)],0x302F2B)
            }
        }
    }
}
let coastDay=coast(false), coastDusk=coast(true)
func photograph(_ r:R, _ dusk:Bool=false,_ radius:D=5) {
    clip(r,radius) {
        let w = max(r.width,1.6*r.height), h=w/1.6
        image(dusk ? coastDusk : coastDay, box(r.midX-w/2,r.midY-h/2,w,h))
    }
}
func folder(_ x:D,_ y:D,_ w:D) {
    state {
        c.translateBy(x:x-w/2,y:y-w*0.39);c.scaleBy(x:w/100,y:w/100)
        fill(box(0,0,43,36),7,0x4295D0)
        fill(box(0,8,100,67),8,0x3488DE)
        fill(box(4,13,92,26),5,0xE4F6FF)
        clip(box(0,16,100,62),8) {gradient(pt(0,17),pt(0,77),0x79CEF7,0x36A0EE)}
        border(box(0,16,100,62),8,0x2788C8,1,0.45)
        line(pt(8,18),pt(92,18),white,1.4,0.4)
    }
}
func traffic(_ r:R) {
    for (i,h) in [0xFF5F57,0xFFBE2F,0x28C843].enumerated() {
        circle(r.minX+23+19*D(i),r.minY+22,6.5,h)
    }
}
func window(_ r:R,_ title:String,_ draw:()->Void) {
    shadow(r,15,white,0.24,22)
    clip(r,15) {
        fill(r,15,frost)
        fill(box(r.minX,r.minY,r.width,44),0,0xEDF0F1)
        traffic(r)
        text(title,r.midX,r.minY+22,15,.semibold,0x3E4446,.center)
        symbol("ellipsis.circle",r.maxX-25,r.minY+22,18)
        line(pt(r.minX,r.minY+44),pt(r.maxX,r.minY+44),0xDCE0E3)
        draw()
    }
    border(r,15,white,1.2,0.95)
}
typealias Caption = (D,String,String)
func base(_ part:Int,_ t:D,_ length:D,_ captions:[Caption]) {
    image(backdrop,box(0,0,1280,800))
    text("操作示意  /  Walkthrough",1243,35,16,.medium,muted,.right)
    let index = captions.lastIndex(where: {t >= $0.0}) ?? 0
    let caption = captions[index]
    let d = 1-ease(t,caption.0,caption.0+0.21)
    text(caption.1,640,721+d*5,28,.semibold,black,.center,1040)
    text(caption.2,640,757+d*5,19,.medium,muted,.center,1050)
    text(String(format:"%02d / 03",part),39,739,17,.semibold,muted)
    for i in 0..<captions.count {
        let x = 1242-D(captions.count-i)*21
        fill(box(x,736,15,5),2.5,i == index ? black:0xCBC9C4)
    }
}

func windows(_ t:D) {
    base(1,t,13.6,[
        (0,"拖动标题栏，靠近另一个窗口后松手","Drag the title bar toward another window and release"),
        (3.2,"把第三个窗口吸附到右侧窗口下方","Snap the third window below the one on the right"),
        (6.18,"拖动中缝，两侧一起调整","Drag the divider to resize both sides"),
        (9.06,"点黄色按钮，整组最小化","Click the yellow button to minimize the group"),
        (11.44,"恢复一个窗口，整组回到原位","Restore one window to bring back the whole group")
    ])
    let keys:[Key] = [(0,869,292),(0.98,943,191),(1.18,943,191),(2.17,860,169),(2.61,860,169),
        (2.94,842,146),(3.22,842,146),(3.9,484,520),(4.02,484,520),(5.14,865,473),
        (5.53,865,473),(5.91,862,378),(6.36,862,378),(7.08,706,350),(7.34,706,350),
        (8.32,793,350),(8.88,743,350),(9.2,743,350),(10.16,184,146),(10.84,184,146),
        (11.94,642,625),(12.35,642,625),(13.26,826,467)]
    var p = position(keys,t)
    let slide = position(keys,min(2.17,max(1.18,t)))
    let stack = position(keys,min(5.14,max(4.02,t)))
    let seam = position(keys,min(8.88,max(7.34,t))).x
    if (7.08...8.88).contains(t) {p.y=350}
    let join = ease(t,2.61,2.94), split = ease(t,5.53,5.91)
    let view = box(142,124,seam-146,mix(302,457,split))
    let notes = mix(box(slide.x-132,slide.y-22,428,246),box(seam+4,124,1134-seam,mix(302,224,split)),join)
    let files = mix(box(stack.x-152,stack.y-22,418,147),box(seam+4,356,1134-seam,225),split)
    let dock = ease(t,10.54,10.93)-ease(t,12.56,13.03)
    appear(dock,pt(640,660)) {
        shadow(box(532,595,216,67),19,white,0.11,12,0.61)
        border(box(532,595,216,67),19,white,1,0.82)
    }
    func frame(_ index:Int,_ r:R,_ draw:()->Void) {
        let d = D(index)*0.057
        let f = ease(t,10.57+d,11.22+d)-ease(t,12.16+d,12.84+d)
        state {
            let ww = mix(r.width,56,f),hh = mix(r.height,40,f)
            c.translateBy(x:mix(r.midX,575+65*D(index),f),y:mix(r.midY,628,f))
            c.scaleBy(x:ww/r.width,y:hh/r.height)
            c.translateBy(x:-r.midX,y:-r.midY)
            draw()
        }
    }
    frame(0,view) {
        window(view,"海岸线.jpg") {
            photograph(box(view.minX+8,view.minY+52,view.width-16,view.height-60))
        }
        if t > 10.03 && t < 10.57 {line(pt(181,146),pt(187,146),0x90641C,1.6)}
    }
    frame(1,notes) {
        window(notes,"备忘录") {
            text("海岸拍摄清单",notes.minX+28,notes.minY+81,25,.bold)
            for (i,txt) in ["灯塔与海湾","帆船特写","日落延时"].enumerated() {
                let x = notes.minX+39, y = notes.minY+118+min(48,(notes.height-144)*0.5)*D(i)
                if i<2 {circle(x,y,11,0xF4BA41);symbol("checkmark",x,y,14,white)}
                else {border(box(x-10,y-10,20,20),10,0xA3AAAB,1.6)}
                text(txt,x+24,y,18,.medium,graphite)
            }
        }
    }
    frame(2,files) {
        window(files,"拍摄素材") {
            let y=files.midY+11
            let w = min((files.width-40)/3.5,(files.height-90)*1.4)
            for i in 0..<3 {
                let x=files.minX+(D(i)+0.5)*files.width/3
                if i==2 {folder(x,y,0.76*w)}
                else {photograph(box(x-w/2,y-w*0.3125,w,w*0.625),i==1)}
                text(["海岸线.jpg","日落.jpg","精选"][i],x,y+w*0.3125+17,14,.medium,black,.center)
            }
        }
    }
    let latch1=ease(t,1.83,2.1)-ease(t,2.72,3.06)
    let latch2=ease(t,4.94,5.13)-ease(t,5.6,6.04)
    if latch1 > 0 || latch2 > 0 {
        for rect in latch1>0 ? [view,notes] : [notes,files] {
            border(rect.insetBy(dx:-2,dy:-2),17,blue,4,latch1+latch2)
        }
    }
    let resize = (7.04...9.16).contains(t)
    if resize {
        fill(box(seam-3,144,6,419),3,blue,0.64)
        fill(box(seam-2,317,4,66),2,white)
    }
    let down=(1.18...2.61).contains(t) || (4.02...5.53).contains(t) || (7.34...8.88).contains(t)
    pointer(p,t,[1.18,2.61,4.02,5.53,7.34,8.88,10.54,12.12],down,resize)
}

func finder(_ title:String="桌面",_ contents:()->Void) {
    let r=box(119,130,1042,474)
    shadow(r,18,frost,0.23,30)
    clip(r,18) {
        fill(r,18,white)
        fill(box(119,130,199,474),0,0xE6EBEE)
        traffic(box(127,140,100,50))
        text("个人收藏",145,213,14,.semibold,muted)
        for (i,pair) in [("clock","最近使用"),("desktopcomputer","桌面"),("doc","文稿"),("arrow.down.circle","下载"),("folder","项目")].enumerated() {
            let y = 248+39*D(i)
            if i == 1 {fill(box(132,y-17,174,34),8,0xCFD9E1)}
            symbol(pair.0,158,y,20,blue)
            text(pair.1,180,y,17,.medium)
        }
        line(pt(318,130),pt(318,604),0xC8CED0)
        line(pt(319,196),pt(1160,196),0xE2E3E5)
        symbol("chevron.left",351,163,19)
        symbol("chevron.right",385,163,19,0xB0B5B9)
        text(title,415,162,20,.bold)
        for (i,n) in ["square.grid.2x2","list.bullet","rectangle.split.3x1","square.and.arrow.up","ellipsis.circle","magnifyingglass"].enumerated() {
            let x=870+50*D(i)
            if i == 0 {fill(box(x-19,145,38,36),8,0xE9EDF0)}
            symbol(n,x,163,21)
        }
        contents()
    }
    border(r,18,white)
}
func namedFile(_ name:String,_ x:D,_ y:D,_ selected:Bool,_ w:D=126) {
    if selected {fill(box(x-w/2,y-14,w,28),6,blue)}
    text(name,x,y,16,.medium,selected ? white:black,.center,w-8)
}
func pdf(_ x:D,_ y:D,_ factor:D=1) {
    state {
        c.translateBy(x:x,y:y);c.scaleBy(x:factor,y:factor)
        shadow(box(-29,-38,58,76),5,white,0.18,8)
        border(box(-29,-38,58,76),5,0xC4CACC,1)
        photograph(box(-23,-29,46,29),false,2)
        fill(box(-23,6,38,3),1,0xCBD4D8)
        fill(box(-23,13,31,3),1,0xCBD4D8)
        fill(box(-30,21,60,19),4,0xC64B41)
        text("PDF",0,30,13,.bold,white,.center)
    }
}
func column(_ x:D,_ name:String,_ items:[String],_ active:Bool) {
    let r = box(x,201,304,389)
    shadow(r,17,0xF1F4F6,0.26,23,0.99)
    border(r,17,white,1,0.9)
    symbol("chevron.left",x+22,228,16)
    folder(x+51,228,25)
    text(name,x+74,228,18,.semibold)
    symbol("xmark.circle",x+280,228,20)
    fill(box(x+13,253,278,36),9,0xE1E6EA)
    symbol("magnifyingglass",x+31,271,17)
    text("搜索所有子文件夹",x+49,271,15,.regular,muted)
    for (i,str) in items.enumerated() {
        let y=314+43*D(i), on=active && i == 1
        if on {fill(box(x+10,y-20,284,40),8,blue)}
        folder(x+36,y,29)
        text(str,x+62,y,17,.medium,on ? white:black)
        symbol("chevron.right",x+270,y,14,on ? white:muted)
    }
    line(pt(x+12,537),pt(x+292,537),0xDEE3E6)
    symbol("folder.badge.plus",x+34,563,24,blue)
    text("新建文件夹",x+60,563,16,.medium)
}
func folders(_ t:D) {
    base(2,t,11.4,[
        (0,"在访达中拖动文件","Drag a file in Finder"),
        (1.82,"停在文件夹上，先别松手","Hover over the folder without releasing"),
        (3.57,"移到「夏季画册」，展开下一层","Hover over Summer Album to open the next column"),
        (5.42,"在「定稿」上松手，移动文件","Release over Final to move the file"),
        (7.69,"想放回原处？点「撤销」","Click Undo to return the file to its original folder"),
        (10.04,"文件已回到桌面","The file is back on the desktop")
    ])
    let p = position([(0,468,421),(0.72,399,297),(1.02,399,297),(2.33,530,296),(3.23,530,296),
                      (3.88,798,357),(5.15,798,357),(6.25,1107,357),(7.16,1107,357),(8.68,733,624),
                      (9.59,733,624),(10.82,488,389)],t)
    let held=(1.02...6.76).contains(t)
    let undo=ease(t,9.58,9.93), sent=ease(t,6.76,7.03)
    finder {
        appear(1-sent+undo,pt(399,297)) {
            if held {fill(box(361,251,76,92),9,0xE2E7EB)}
            pdf(399,297)
            namedFile("海岸线.pdf",399,365,held || undo>0,106)
        }
        if (2.13...6.76).contains(t) {fill(box(479,253,102,87),10,0xD2E3F4)}
        folder(530,296,92)
        namedFile("项目",530,365,(2.13...6.76).contains(t),63)
        folder(676,296,92)
        namedFile("资料",676,365,false,63)
    }
    let out=ease(t,6.81,7.05)
    appear(ease(t,2.89,3.15)-out,pt(587,299)) {
        column(592,"项目",["拍摄计划","夏季画册","工作文档","素材库","旧版本"],t>3.74)
    }
    appear(ease(t,4.76,5.01)-out,pt(893,357)) {
        column(901,"夏季画册",["初稿","定稿","封面","排版","原图"],t>5.95)
    }
    appear(ease(t,1.02,1.2)-sent,pt(p.x,p.y)) {
        let a=ease(t,6.76,7.03)
        pdf(p.x-23*(1-a),p.y+34*(1-a),0.61*(1-a))
    }
    appear(ease(t,6.99,7.26),pt(640,651)) {
        shadow(box(425,590,430,64),15,frost,0.21,18)
        border(box(425,590,430,64),15,white)
        if t<9.61 {
            text("已移动 1 → 定稿",443,622,16,.medium)
            for (x,w,title) in [(713,68,"撤销"),(795,90,"访达显示")] {
                let over = x == 713 && t>8.61
                fill(box(D(x)-D(w)/2,606,D(w),32),8,over ? blue:0xE5E9ED)
                text(title,D(x),622,15,.medium,over ? white:black,.center)
            }
        } else {text("已撤销上一次投放",443,622,16,.medium)}
    }
    pointer(p,t,[1.02,6.76,9.54],held)
}

let pale = 0xD6DCE0
func editorCard(_ w:D,_ h:D,_ title:String,_ detail:String) {
    let r=box(455,115,w,h)
    shadow(r,21,0x273036,0.35,29,0.97)
    border(r,21,white,1.25,0.5)
    if title == "裁剪" {symbol("chevron.left",482,143,17,white)}
    else {photograph(box(471,132,25,22),false,4)}
    text(title,508,143,18,.semibold,white)
    text(detail,r.maxX-53,143,15,.medium,pale,.right)
    symbol("xmark.circle",r.maxX-28,143,19,pale)
    line(pt(469,170),pt(r.maxX-14,170),white,1,0.2)
}
func editButton(_ x:D,_ y:D,_ w:D,_ title:String,_ prominent:Bool=false) {
    fill(box(x-w/2,y-16,w,32),8,prominent ? 0x0A77E6 : 0x4C565F)
    text(title,x,y,16,.medium,white,.center)
}
func editorMenu(_ t:D) {
    let menu:[(String,String)] = [("压缩文件","arrow.down.right.and.arrow.up.left"),("转换格式","arrow.triangle.2.circlepath"),("移除背景","person.crop.rectangle"),("添加背景","photo.on.rectangle.angled"),("模糊人脸","face.dashed"),("调整尺寸","arrow.up.left.and.arrow.down.right"),("裁剪","crop"),("生成 PDF","doc.richtext"),("复制文字","text.viewfinder"),("创建副本","plus.square.on.square"),("重命名","pencil")]
    let more = t>=3.29
    let h:D = more ? 529:322
    editorCard(369,h,"海岸线.png","652 KB")
    if more {
        symbol("magnifyingglass",486,192,17,pale)
        text("输入以查找操作",510,192,15,.regular,pale)
    }
    for i in 0..<(more ? 11:6) {
        let a = !more && i==5 ? ("更多","ellipsis") : menu[i]
        let y:D = (more ? 227:196)+D(i)*37
        let selected = more ? (t>3.77 ? 6:0) : (t>2.81 ? 5:0)
        if i == selected {fill(box(468,y-18,343,36),8,0x1573D8)}
        symbol(a.1,491,y,20,white)
        text(a.0,518,y,17,.medium,white)
        if i==1 || i==3 || i==5 || i==6 || i==10 {symbol("chevron.right",788,y,13,pale)}
    }
    text("↑↓ 选择     ↩ 确定     输入查找     esc 关闭",802,115+h-19,13,.regular,pale,.right)
}
func editorCrop(_ t:D) {
    editorCard(480,503,"裁剪","海岸线.png")
    let square=ease(t,6.21,6.54)
    let r=box(475,229,440,275)
    fill(box(475,181,440,35),9,0x151A1E)
    fill(box(477+square*88,183,84,31),7,0x67727A)
    for (i,s) in ["自由","1:1","4:5","16:9","9:16"].enumerated() {
        text(s,519+D(i)*88,198,16,.semibold,white,.center)
    }
    photograph(r,false,0)
    if square > 0 {
        let l=82.5*square
        fill(box(r.minX,r.minY,l,r.height),0,black,0.61)
        fill(box(r.maxX-l,r.minY,l,r.height),0,black,0.61)
        border(r.insetBy(dx:l,dy:0),0,white,2)
    }
    text("拖动图像以选择范围。",476,532,15,.medium,pale)
    editButton(879,532,72,"重置")
    line(pt(474,560),pt(916,560),white,1,0.18)
    editButton(513,588,76,"返回")
    editButton(877,588,76,"裁剪",true)
}
func editor(_ t:D) {
    base(3,t,12.3,[
        (0,"选中图片，连按两次 Option 键","Select an image and press Option twice"),
        (2.52,"点「更多」，选择「裁剪」","Click More, then choose Crop"),
        (5.08,"选择 1:1，预览正方形构图","Choose 1:1 to preview a square crop"),
        (7.42,"点「裁剪」，保存一份副本","Click Crop to save a new copy"),
        (9.75,"副本与原图保存在同一文件夹","The copy appears next to the original")
    ])
    let p = position([(0,587,406),(0.75,407,301),(2.36,407,301),(3,674,381),(3.45,674,381),
                      (3.91,679,449),(4.88,679,449),(5.91,661,198),(6.65,661,198),(7.57,805,525),
                      (8.14,933,588),(8.89,933,588),(10.04,823,310),(10.64,823,310),(11.68,672,405)],t)
    finder {
        if t>0.79 && t<9 {fill(box(333,247,148,107),10,0xE0E4E7)}
        photograph(box(340,259,134,83.75))
        namedFile("海岸线.png",407,375,t>0.79 && t<9,106)
        if t>9 {
            photograph(box(557,249,101,101))
            namedFile("海岸线 - 裁剪.png",607.5,375,false,166)
        }
    }
    for i in 0..<2 {
        let xx=344+D(i)*126
        let a:D = 1.37+D(i)*0.33
        let pulse = ease(t,a,a+0.06)-ease(t,a+0.11,a+0.22)
        appear(ease(t,a-0.05,a+0.05)-ease(t,2.24,2.55),pt(xx,493)) {
            shadow(box(xx-57,466+4*pulse,114,53),12,pulse>0.4 ? blue : graphite,0.17,13)
            text("⌥ Option",xx,492+4*pulse,20,.semibold,white,.center)
        }
    }
    state {
    c.translateBy(x:35,y:0)
    let anchor=pt(455,125)
    appear(ease(t,1.95,2.17)-ease(t,4.54,4.71),anchor) {editorMenu(t)}
    appear(ease(t,4.7,4.95)-ease(t,8.48,8.67),anchor) {editorCrop(t)}
    appear(ease(t,8.69,8.92)-ease(t,10.39,10.66),anchor) {
        editorCard(369,230,"完成","海岸线.png")
        symbol("checkmark.circle",640,205,39,0x56CE80)
        text("海岸线 - 裁剪.png",640,245,18,.semibold,white,.center)
        text("416 KB",640,271,14,.medium,pale,.center)
        editButton(507,310,68,"撤销")
        editButton(617,310,138,"在访达中显示")
        editButton(768,310,74,"完成",true)
    }
    }
    pointer(p,t,[0.79,3.21,4.46,6.2,8.43,10.33])
}

// Render BGRA buffers directly into the encoder. No source media or audio track.
struct Guide {
    let name: String
    let seconds:D
    let poster:D
    let scene: (D)->Void
    var count:Int {Int((seconds*D(fps)).rounded())}
    var output:URL { URL(fileURLWithPath:"Download/"+name+".mp4") }
    func draw(_ time:D) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext:c,flipped:true)
        scene(time)
        NSGraphicsContext.restoreGraphicsState()
    }
    func savePoster() throws {
        let picture = canvas(W,H) {draw(poster)}
        try jpeg(picture,0.94).write(to:output.deletingPathExtension().appendingPathExtension("jpg"),options:.atomic)
    }
    func write() throws {
        let fm=FileManager.default
        // Keep AVFoundation's streaming scratch files out of the published folder.
        let staging=output.deletingLastPathComponent().appendingPathComponent(".render-"+UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:staging,withIntermediateDirectories:false)
        defer {try? fm.removeItem(at:staging)}
        let file=staging.appendingPathComponent(output.lastPathComponent)
        let writer=try AVAssetWriter(outputURL:file,fileType:.mp4)
        writer.shouldOptimizeForNetworkUse=true
        let config:[String:Any]=[
            AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:W,AVVideoHeightKey:H,
            AVVideoCompressionPropertiesKey:[
                AVVideoAverageBitRateKey:2700000, AVVideoExpectedSourceFrameRateKey:fps,
                AVVideoMaxKeyFrameIntervalKey:60,AVVideoProfileLevelKey:AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
        let input=AVAssetWriterInput(mediaType:.video,outputSettings:config)
        input.expectsMediaDataInRealTime=false
        let buffers=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String:W, kCVPixelBufferHeightKey as String:H,
            kCVPixelBufferCGImageCompatibilityKey as String:true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String:true
        ])
        writer.add(input)
        guard writer.startWriting() else {throw writer.error ?? GuideError.video}
        writer.startSession(atSourceTime:.zero)
        for i in 0..<count {
            let deadline = Date().addingTimeInterval(15)
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing && Date()<deadline else {throw writer.error ?? GuideError.video}
                Thread.sleep(forTimeInterval:0.001)
            }
            try autoreleasepool {
                var ref: CVPixelBuffer?
                guard let pool=buffers.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil,pool,&ref)==kCVReturnSuccess,
                      let buffer=ref else {throw GuideError.buffer}
                guard CVPixelBufferLockBaseAddress(buffer,[])==kCVReturnSuccess else {throw GuideError.buffer}
                c=CGContext(data:CVPixelBufferGetBaseAddress(buffer),width:W,height:H,bitsPerComponent:8,
                            bytesPerRow:CVPixelBufferGetBytesPerRow(buffer),space:space,
                            bitmapInfo:CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
                c.translateBy(x:0,y:D(H));c.scaleBy(x:1,y:-1)
                draw(D(i)/D(fps))
                c=nil
                CVPixelBufferUnlockBaseAddress(buffer,[])
                guard buffers.append(buffer,withPresentationTime:CMTime(value:Int64(i),timescale:fps))
                else {throw writer.error ?? GuideError.video}
            }
        }
        writer.endSession(atSourceTime:CMTime(value:Int64(count),timescale:fps))
        input.markAsFinished()
        let ready=DispatchSemaphore(value:0)
        writer.finishWriting {ready.signal()}
        guard ready.wait(timeout:.now()+20) == .success && writer.status == .completed
            else {throw writer.error ?? GuideError.video}
        if fm.fileExists(atPath:output.path) {
            _ = try fm.replaceItemAt(output,withItemAt:file)
        } else {
            try fm.moveItem(at:file,to:output)
        }
    }
    func check(_ times:[D] = []) throws {
        let video=AVURLAsset(url:output)
        guard video.tracks(withMediaType:.audio).isEmpty, let track=video.tracks(withMediaType:.video).first,
              track.naturalSize == CGSize(width:W,height:H),
              track.nominalFrameRate == Float(fps), abs(video.duration.seconds-Double(seconds))<0.02,
              let info=track.formatDescriptions.first,CMFormatDescriptionGetMediaSubType(info as! CMFormatDescription) == kCMVideoCodecType_H264
              else {throw GuideError.format}
        let reader=try AVAssetReader(asset:video)
        let decoded=AVAssetReaderTrackOutput(track:track,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
        reader.add(decoded)
        guard reader.startReading() else {throw reader.error ?? GuideError.video}
        var n=0
        while let sample=decoded.copyNextSampleBuffer() {
            guard let frame=CMSampleBufferGetImageBuffer(sample), CVPixelBufferGetWidth(frame)==W, CVPixelBufferGetHeight(frame)==H else {throw GuideError.buffer}
            n+=1
        }
        let bytes = try output.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard n == count, reader.status == .completed, bytes>0 && bytes<8000000 else {throw GuideError.video}
        print("\(name) — H.264, 1280x800, \(fps) fps, silent, \(seconds)s, \(n) frames decoded, \(bytes) bytes")
        if !times.isEmpty {
            let gen=AVAssetImageGenerator(asset:video)
            gen.requestedTimeToleranceBefore = .zero;gen.requestedTimeToleranceAfter = .zero
            for time in times {
                let shot=try gen.copyCGImage(at:CMTime(value:Int64((time*D(fps)).rounded()),timescale:fps),actualTime:nil)
                print("FRAME "+jpeg(shot,0.81).base64EncodedString())
            }
        }
    }
}
enum GuideError: Error { case buffer, video, format }
func jpeg(_ im:CGImage,_ quality:D) -> Data {
    NSBitmapImageRep(cgImage:im).representation(using:.jpeg,properties:[.compressionFactor:quality])!
}
let guides=[Guide(name:"windows",seconds:13.6,poster:2.4,scene:windows),
            Guide(name:"folders",seconds:11.4,poster:4,scene:folders),
            Guide(name:"editor",seconds:12.3,poster:3.9,scene:editor)]
let args=Array(CommandLine.arguments.dropFirst())
let targets=guides.filter {args.isEmpty || !guides.contains(where:{args.contains($0.name)}) || args.contains($0.name)}
for guide in targets {
    if args.contains("--inspect") {
        try guide.check(args.compactMap {Double($0).map{D($0)}})
    } else {
        try guide.savePoster()
        if !args.contains("--posters") {
            try guide.write()
            try guide.check()
        }
    }
}
