import Foundation
import CoreGraphics
import CoreML
import Dispatch

@main
struct SAMSmoke {
    @available(macOS 14.0, *)
    static func main() throws {
        let adapter = try WearThisSAM2Tiny(compiledModels: URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "compiled"), computeUnits: .cpuAndGPU)
        let w = 640, h = 360
        let image = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        image.setFillColor(red: 0.90, green: 0.90, blue: 0.90, alpha: 1)
        image.fill(CGRect(x: 0, y: 0, width: w, height: h))
        image.setFillColor(red: 0.1, green: 0.2, blue: 0.7, alpha: 1)
        image.fillEllipse(in: CGRect(x: 100, y: 210, width: 170, height: 100))
        image.setFillColor(red: 0.7, green: 0.2, blue: 0.1, alpha: 1)
        image.fillEllipse(in: CGRect(x: 380, y: 30, width: 170, height: 100))
        let original = image.makeImage()!
        let start = DispatchTime.now()
        let embedding = try adapter.encode(original)
        func elapsed(_ then: DispatchTime) -> Double { Double(DispatchTime.now().uptimeNanoseconds - then.uptimeNanoseconds) / 1e6 }
        print("load",adapter.loadMilliseconds,"encode",elapsed(start))
        let left = WearThisSAM2Tiny.Point(pixelX: 185, pixelY: 100, width: w, height: h)
        let right = WearThisSAM2Tiny.Point(pixelX: 465, pixelY: 280, width: w, height: h)
        let wrong = WearThisSAM2Tiny.Point(pixelX: 465, pixelY: 280, width: w, height: h, positive: false)
        let negative = WearThisSAM2Tiny.Point(x: 0.55, y: 0.1, positive: false)
        let expectation = [[true,false],[false,true],[true,false],[true,true],[true,true],[true,true]]
        var last: [Float]?
        for (index, points) in [[left], [right], [left, wrong], [left, right], [left, right, negative], [left, right, negative]].enumerated() {
            let time = DispatchTime.now()
            let output = try adapter.predict(embedding, points: points)
            let l = output.logit(x:left.x,y:left.y)!, r = output.logit(x:right.x,y:right.y)!
            let bg = output.logit(x:negative.x,y:negative.y)!
            let reduced = try output.binary(width:64,height:36)
            guard (l > 0) == expectation[index][0], (r > 0) == expectation[index][1],
                  bg < 0, reduced.count == 64*36 else {
                throw WearThisSAM2Tiny.AdapterError.invalidModelContract("synthetic anchor mismatch")
            }
            if index == 5 && output.logits != last {
                throw WearThisSAM2Tiny.AdapterError.invalidModelContract("same prompt replay differs")
            }
            last = output.logits
            print(points.count, elapsed(time), output.scores, l, r, bg, reduced.filter{$0 > 0}.count)
        }
    }
}
