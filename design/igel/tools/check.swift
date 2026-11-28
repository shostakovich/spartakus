import AppKit

// usage: check <in.png> <out.png>
// Prints alpha statistics and writes the picture side by side on cream and on black.
let args = CommandLine.arguments
guard args.count == 3, let source = NSImage(contentsOfFile: args[1]),
      let cg = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("cannot read \(args.dropFirst().first ?? "")"); exit(1)
}
let w = cg.width, h = cg.height
var pixels = [UInt8](repeating: 0, count: w * h * 4)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

var clear = 0, partial = 0, opaque = 0
var minX = w, maxX = -1, minY = h, maxY = -1
for y in 0..<h {
    for x in 0..<w {
        let a = pixels[(y * w + x) * 4 + 3]
        if a == 0 { clear += 1 } else {
            if a == 255 { opaque += 1 } else { partial += 1 }
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        }
    }
}
let total = Double(w * h)
func pct(_ n: Int) -> String { String(format: "%.1f %%", Double(n) / total * 100) }
func alpha(_ x: Int, _ y: Int) -> UInt8 { pixels[(y * w + x) * 4 + 3] }
print("size \(w)x\(h), alpha info \(cg.alphaInfo.rawValue)")
print("clear \(pct(clear)), partial \(pct(partial)), opaque \(pct(opaque))")
print("corners alpha: \(alpha(0, 0)) \(alpha(w - 1, 0)) \(alpha(0, h - 1)) \(alpha(w - 1, h - 1))")
print("content box: x \(minX)...\(maxX), y \(minY)...\(maxY) (top-left origin)")

let side = 512
let out = CGContext(data: nil, width: side * 2, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
out.setFillColor(CGColor(srgbRed: 0xFA / 255, green: 0xF4 / 255, blue: 0xE8 / 255, alpha: 1))
out.fill(CGRect(x: 0, y: 0, width: side, height: side))
out.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
out.fill(CGRect(x: side, y: 0, width: side, height: side))
out.interpolationQuality = .high
out.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
out.draw(cg, in: CGRect(x: side, y: 0, width: side, height: side))
let rep = NSBitmapImageRep(cgImage: out.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
