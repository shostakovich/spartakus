import AppKit

// usage: finish <in.png> <out.png> [size]
// The generator leaves the figure at about 99 % opacity and a faint haze in the empty area.
// This makes the figure fully opaque, clears the haze and scales to a square of `size` pixels (default 1024).
let args = CommandLine.arguments
let size = args.count > 3 ? Int(args[3])! : 1024
let cg = NSImage(contentsOfFile: args[1])!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let info = CGImageAlphaInfo.premultipliedLast.rawValue
let w = cg.width, h = cg.height
var px = [UInt8](repeating: 0, count: w * h * 4)
let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info)!
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
let haze = 6, solid = 248.0
for i in 0..<(w * h) {
    let a = Int(px[i * 4 + 3])
    if a <= haze { px[i * 4] = 0; px[i * 4 + 1] = 0; px[i * 4 + 2] = 0; px[i * 4 + 3] = 0; continue }
    let k = 255.0 / solid
    for c in 0..<4 { px[i * 4 + c] = UInt8(min(255.0, (Double(px[i * 4 + c]) * k).rounded())) }
}
let cleaned = ctx.makeImage()!
let out = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)!
out.interpolationQuality = .high
out.draw(cleaned, in: CGRect(x: 0, y: 0, width: size, height: size))
let rep = NSBitmapImageRep(cgImage: out.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
