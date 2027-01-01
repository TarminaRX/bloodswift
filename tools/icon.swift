// Draws an app's icon from square art: `swift icon.swift mac|ios ART OUT`.
// macOS wants the rounded shape drawn in, with a margin, as OUT.iconset. iOS wants an opaque square
// that it rounds itself, in an asset catalog at OUT.
import AppKit

let arguments = CommandLine.arguments
let (platform, source) = (arguments[1], arguments[2])
let out = URL(fileURLWithPath: arguments[3])
guard let art = NSImage(contentsOfFile: source) else {
    fputs("bloodswift: can't read the icon \(source). Use a square PNG or SVG.\n", stderr)
    exit(1)
}

func save(_ name: String, side: Int, in folder: URL, alpha: CGImageAlphaInfo, draw: (CGRect) -> Void) throws {
    let context = CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: alpha.rawValue)!
    context.interpolationQuality = .high
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    draw(CGRect(x: 0, y: 0, width: side, height: side))
    let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try png.write(to: folder.appending(path: name))
}

if platform == "mac" {
    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
            try save(name, side: points * scale, in: out, alpha: .premultipliedLast) { canvas in
                // Apple's grid: an 824 square in 1024, with corners of 185.
                let shape = canvas.insetBy(dx: canvas.width * 100 / 1024, dy: canvas.width * 100 / 1024)
                let radius = shape.width * 185.4 / 824
                NSBezierPath(roundedRect: shape, xRadius: radius, yRadius: radius).addClip()
                art.draw(in: shape)
            }
        }
    }
} else {
    let set = out.appending(path: "AppIcon.appiconset")
    try save("icon.png", side: 1024, in: set, alpha: .noneSkipLast) { canvas in
        NSColor.white.setFill()
        canvas.fill()
        art.draw(in: canvas)
    }
    let contents = #"{"images":[{"filename":"icon.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}}"#
    try Data(contents.utf8).write(to: set.appending(path: "Contents.json"))
}
