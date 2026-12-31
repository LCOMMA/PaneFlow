// swift Tools/Icon.swift .build/AppIcon.iconset
// Add --assets to regenerate the editable brand files and preview.
import AppKit

let destination = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".build/AppIcon.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let plate = 0xF4ECE1, ink = 0x21211F
let canvasSize = CGSize(width: 386, height: 400)
let radius = CGSize(width: 112, height: 116)

// Coordinates in the design's top-left coordinate system. Each piece is an
// independent editable outline with the longer radius on opposing corners.
let outlines = [
    "M 84.9 130.7 C 84.9 125.8 87.5 122.5 92.6 120.9 L 313.6 64.2 C 315 63.8 315.8 64.5 315.8 65.9 L 315.8 122.1 C 315.8 126.5 313.3 129.7 309.7 130.6 L 87.1 190.2 C 85.6 190.6 84.9 190 84.9 188.6 Z",
    "M 188.7 194.6 C 188.7 189.3 191.8 185.9 196.5 184.5 L 340.5 146.6 C 342 146.2 342.6 146.9 342.6 148.1 L 342.6 198 C 342.6 202.2 340.4 205.3 336.2 206.4 L 191 248.3 C 189.5 248.7 188.7 248.1 188.7 246.6 Z",
    "M 49.5 273.8 C 49.5 269.4 51.5 266.1 55.4 264.9 L 168.6 230.6 C 169.9 230.2 170.6 230.8 170.6 232.2 L 170.6 295.6 C 170.6 298.6 169 300.4 166.1 301.3 L 51.6 335.3 C 50.1 335.7 49.5 335.1 49.5 333.8 Z"
]

func color(_ rgb: Int) -> CGColor {
    let channels: [CGFloat] = [CGFloat(rgb >> 16)/255, CGFloat((rgb >> 8) & 255)/255, CGFloat(rgb & 255)/255, 1]
    return CGColor(colorSpace: space, components: channels)!
}

// The two exports share these M/L/C/Z coordinates exactly. Rasterization
// does not need a browser, third-party renderer or a bundled bitmap.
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
let geometry = outlines.map(path)
func bitmap(_ pixels: Int) -> CGContext {
    CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: pixels * 4,
              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func render(_ size: Int, scale: Int) -> Data {
    let pixels = size * scale
    // Supersample small menu-sized artwork to retain the three narrow gaps.
    let samples = pixels * (pixels < 256 ? 8 : 2)
    let art = bitmap(samples)
    let unit = CGFloat(samples) / 1024
    art.translateBy(x: 512 * unit, y: 512 * unit)
    art.scaleBy(x: 824 / canvasSize.height * unit, y: -824 / canvasSize.height * unit)
    art.translateBy(x: -canvasSize.width / 2, y: -canvasSize.height / 2)
    let platePath = CGPath(roundedRect: CGRect(origin: .zero, size: canvasSize),
                           cornerWidth: radius.width, cornerHeight: radius.height, transform: nil)
    art.setFillColor(color(plate))
    art.addPath(platePath)
    art.fillPath()
    art.setFillColor(color(ink))
    geometry.forEach { art.addPath($0); art.fillPath() }
    let canvas = bitmap(pixels)
    canvas.interpolationQuality = .high
    canvas.draw(art.makeImage()!, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    let rep = NSBitmapImageRep(cgImage: canvas.makeImage()!)
    rep.size = CGSize(width: size, height: size)
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 1 ? "" : "@2x"
        let name = "icon_\(size)x\(size)\(suffix).png"
        try render(size, scale: scale).write(to: destination.appendingPathComponent(name), options: .atomic)
    }
}
if CommandLine.arguments.contains("--assets") {
    let assets = URL(fileURLWithPath: "Assets", isDirectory: true)
    try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
    let bars = outlines.enumerated().map { i, d in
        "    <path id=\"pane-\(i + 1)\" d=\"\(d)\"/>"
    }.joined(separator: "\n")
    for withPlate in [false, true] {
        let viewport = withPlate ? "0 0 386 400" : "49 64 294 272"
        let paper = withPlate ? "  <rect width=\"386\" height=\"400\" rx=\"112\" ry=\"116\" fill=\"#F4ECE1\"/>\n" : ""
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="\(viewport)">
        \(paper)  <g fill="#21211F">
        \(bars)
          </g>
        </svg>

        """
        try svg.write(to: assets.appendingPathComponent(withPlate ? "PaneFlow.svg" : "Mark.svg"),
                      atomically: true, encoding: .utf8)
    }
    try render(512, scale: 1).write(to: assets.appendingPathComponent("Icon.png"), options: .atomic)
}
