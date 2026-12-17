// Compares a screenshot with a reference picture, for ios/smoke.sh. Only Apple's frameworks.
//   compare-shots <reference.png> <shot.png> <diff.png> [max percent of differing pixels, default 0.5]
// Exit 0: within the tolerance. 1: differs (diff.png shows the differing pixels in red). 2: unreadable input.

import CoreGraphics
import Foundation
import ImageIO

/// How far one color channel (0...255) may be off before a pixel counts: smoothing differs a little between runs.
let channelSlack = 16

func stop(_ text: String) -> Never { print("     compare-shots: \(text)"); exit(2) }
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func context(_ width: Int, _ height: Int) -> CGContext {
    guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { stop("no drawing context") }
    return c
}
func load(_ path: String) -> CGContext {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { stop("cannot read \(path)") }
    let c = context(image.width, image.height)
    c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return c
}

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 3 else { stop("usage: compare-shots <reference> <shot> <diff> [max percent]") }
guard let allowed = Double(args.count > 3 ? args[3] : "0.5"), allowed >= 0 else { stop("not a percentage: \(args[3])") }
let a = load(args[0]), b = load(args[1])
if a.width != b.width || a.height != b.height {
    print("     size differs: \(a.width)x\(a.height) against \(b.width)x\(b.height) (other simulator? record again)")
    exit(1)
}
let width = a.width, height = a.height
let old = a.data!.bindMemory(to: UInt8.self, capacity: width * height * 4)
let new = b.data!.bindMemory(to: UInt8.self, capacity: width * height * 4)
let diff = context(width, height)
let out = diff.data!.bindMemory(to: UInt8.self, capacity: width * height * 4)
var differing = 0
for i in stride(from: 0, to: width * height * 4, by: 4) {
    if (0..<3).contains(where: { abs(Int(old[i + $0]) - Int(new[i + $0])) > channelSlack }) {
        differing += 1
        out[i] = 255; out[i + 1] = 0; out[i + 2] = 0
    } else {
        for k in 0..<3 { out[i + k] = 170 + new[i + k] / 3 }    // the shot, faded
    }
    out[i + 3] = 255
}
let percent = Double(differing) * 100 / Double(width * height)
if percent <= allowed { exit(0) }
guard let image = diff.makeImage(),
      let target = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[2]) as CFURL, "public.png" as CFString, 1, nil)
else { stop("cannot write \(args[2])") }
CGImageDestinationAddImage(target, image, nil)
guard CGImageDestinationFinalize(target) else { stop("cannot write \(args[2])") }
print(String(format: "     %.2f %% of the pixels differ, see %@", percent, args[2]))
exit(1)
