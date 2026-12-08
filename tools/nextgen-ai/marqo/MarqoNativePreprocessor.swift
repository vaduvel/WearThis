import CoreGraphics
import CoreML
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Research-only implementation of the pinned PIL/OpenCLIP RGB squash.
/// ImageIO decoding can differ from Pillow, notably for JPEG IDCT and profiles.
/// The integer resampling algorithm is kept separate from that decode boundary.
enum MarqoNativePreprocessor {
    enum Failure: Error { case unreadable, unsupportedLayout, unsafeExtent }
    static let side = 224
    private static let shift = 22
    private static let fixedScale = Double(1 << shift)
    private static let roundingBias = 1 << (shift - 1)
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    enum Layout { case strictReference, preparedOpaqueJPEG }

    static func input(at url: URL, layout: Layout = .strictReference) throws -> MLMultiArray {
        let options: CFDictionary = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 16384, h <= 16384, w * h <= 32_000_000,
              let image = CGImageSourceCreateImageAtIndex(source, 0, options)
        else { throw Failure.unreadable }
        let orientation = (props[kCGImagePropertyOrientation] as? Int) ?? 1
        guard (1...8).contains(orientation), image.width == w, image.height == h else { throw Failure.unsupportedLayout }
        // The prepared JPEG may keep a Display P3 profile. Pillow/OpenCLIP reads
        // its numeric RGB colorants, not a ColorSync conversion to sRGB. Match
        // source and render spaces for this explicitly tagged opaque JPEG path.
        // Leave the frozen strict reference path and its numerical gates intact.
        guard image.bitsPerComponent == 8, let space=image.colorSpace, space.model == .rgb,
              image.alphaInfo == .none || image.alphaInfo == .noneSkipLast || image.alphaInfo == .noneSkipFirst
        else { throw Failure.unsupportedLayout }
        let targetSpace: CGColorSpace
        if space.name == CGColorSpace.displayP3 {
            guard layout == .preparedOpaqueJPEG,
                  (CGImageSourceGetType(source) as String?) == UTType.jpeg.identifier else { throw Failure.unsupportedLayout }
            targetSpace=space
        } else {
            targetSpace=sRGB
        }
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        try rgba.withUnsafeMutableBytes { p in
            guard let cg = CGContext(data:p.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                                     space:targetSpace,bitmapInfo:CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue)
            else { throw Failure.unreadable }
            cg.setBlendMode(.copy)
            cg.interpolationQuality = .none
            cg.draw(image, in: CGRect(x:0,y:0,width:w,height:h))
        }
        let rgb = try resampleRGBA(rgba, width:w, height:h, orientation:orientation)
        let tensor = try MLMultiArray(shape:[1,3,NSNumber(value:side),NSNumber(value:side)],dataType:.float32)
        tensor.withUnsafeMutableBufferPointer(ofType:Float.self) { target, strides in
            for y in 0..<side { for x in 0..<side { for c in 0..<3 {
                let v = Float(rgb[(y*side+x)*3+c])
                target[c*strides[1] + y*strides[2] + x*strides[3]] = (v / Float(255) - 0.5) / 0.5
            }}}
        }
        return tensor
    }

    /// Downsample by extending the cubic support footprint; do each axis
    /// with 22-bit fixed weights and uint8 ties/clip just as the reference.
    static func resampleRGBA(_ raw:[UInt8], width w:Int, height h:Int, orientation o:Int) throws -> [UInt8] {
        guard w > 0, h > 0, w <= 16384, h <= 16384, w*h <= 32_000_000, raw.count == 4*w*h,
              (1...8).contains(o) else { throw Failure.unsafeExtent }
        let ww = o>=5 ? h : w, hh = o>=5 ? w : h
        let cols = kernels(ww), rows = kernels(hh)
        var horizontal = [UInt8](repeating:0,count:hh*side*3)
        var out = [UInt8](repeating:0,count:side*side*3)
        raw.withUnsafeBufferPointer { raw in
            horizontal.withUnsafeMutableBufferPointer { dst in
                for y in 0..<hh {
                    let origin = Self.rawIndex(x:0,y:y,w:w,h:h,o:o)
                    let dx = ww>1 ? Self.rawIndex(x:1,y:y,w:w,h:h,o:o)-origin : 0
                    for x in 0..<side {
                        let k=cols[x]
                        var red=roundingBias, green=roundingBias, blue=roundingBias
                        var idx=origin+k.first*dx
                        for q in k.weights {
                            red += Int(raw[idx])*q; green += Int(raw[idx+1])*q; blue += Int(raw[idx+2])*q
                            idx += dx
                        }
                        let i=3*(y*side+x)
                        dst[i]=UInt8(clamping:red >> shift)
                        dst[i+1]=UInt8(clamping:green >> shift)
                        dst[i+2]=UInt8(clamping:blue >> shift)
                    }
                }
            }
        }
        for y in 0..<side {
            let k=rows[y]
            for x in 0..<side {
                var red=roundingBias,green=roundingBias,blue=roundingBias
                var p=(k.first*side+x)*3
                for q in k.weights {
                    red += Int(horizontal[p])*q; green += Int(horizontal[p+1])*q; blue += Int(horizontal[p+2])*q
                    p += side*3
                }
                let i=(y*side+x)*3
                out[i]=UInt8(clamping:red >> shift)
                out[i+1]=UInt8(clamping:green >> shift)
                out[i+2]=UInt8(clamping:blue >> shift)
            }
        }
        return out
    }

    private struct Kernel { let first:Int; let weights:[Int] }

    private static func kernels(_ n:Int) -> [Kernel] {
        let scale=Double(n)/Double(side)
        let sampling=max(1,scale), support=2*sampling
        return (0..<side).map { i in
            let center=(Double(i)+0.5)*scale
            let low=max(0,Int(center-support+0.5)), high=min(n,Int(center+support+0.5))
            let values=(low..<high).map { x in cubic((Double(x)-center+0.5)/sampling) }
            let denominator=values.reduce(0,+)
            return Kernel(first:low,weights:values.map { value in
                let coeff=denominator == 0 ? 0 : (value/denominator)*fixedScale
                return Int(coeff<0 ? coeff-0.5 : coeff+0.5)
            })
        }
    }

    private static func cubic(_ value:Double) -> Double {
        let x=abs(value), a = -0.5
        if x<1 { return ((a+2)*x-(a+3))*x*x+1 }
        if x<2 { return (((x-5)*x+8)*x-4)*a }
        return 0
    }

    private static func rawIndex(x:Int,y:Int,w:Int,h:Int,o:Int) -> Int {
        let rx:Int, ry:Int
        switch o {
        case 2: (rx,ry)=(w-1-x,y)
        case 3: (rx,ry)=(w-1-x,h-1-y)
        case 4: (rx,ry)=(x,h-1-y)
        case 5: (rx,ry)=(y,x)
        case 6: (rx,ry)=(y,h-1-x)
        case 7: (rx,ry)=(w-1-y,h-1-x)
        case 8: (rx,ry)=(w-1-y,x)
        default: (rx,ry)=(x,y)
        }
        return (ry*w+rx)*4
    }
}
