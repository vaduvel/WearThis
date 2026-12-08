#if PFIE_EVALUATION || MARQO_HOST_PARITY
import CoreGraphics
import CoreML
import Foundation
import ImageIO
import UniformTypeIdentifiers
import WTMarqoNative

/// Research-only Marqo preprocessing for opaque RGB JPEG/PNG. The host helper
/// is selected explicitly; no binaries or decoder are linked into standard Lab.
enum MarqoNativePreprocessor {
    enum Failure: Error { case unreadable, unsupportedLayout, unsafeExtent, nativeStatus(Int32) }
    enum Layout { case strictReference, preparedOpaqueJPEG }
    static let side = 224
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Bounded work buffers for one non-concurrent owner. Decoder and reusable
    /// integer-resample pools are released by dropping the owner.
    final class Workspace {
        private let storage:OpaquePointer

        init() throws {
            guard let p=wt_marqo_create() else { throw Failure.unreadable }
            self.storage=p
        }

        deinit { wt_marqo_destroy(storage) }

        func input(at url:URL,layout:Layout = .strictReference)throws -> MLMultiArray {
            let bytes=try Data(contentsOf:url,options:.mappedIfSafe)
            guard (2...64_000_000).contains(bytes.count) else { throw Failure.unsafeExtent }
            let options:CFDictionary=[kCGImageSourceShouldCache:false] as CFDictionary
            guard let source=CGImageSourceCreateWithData(bytes as CFData,options),
                  let props=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
                  let w=props[kCGImagePropertyPixelWidth] as? Int,
                  let h=props[kCGImagePropertyPixelHeight] as? Int,
                  w>0,h>0,w<=16384,h<=16384,w*h<=32_000_000
            else { throw Failure.unreadable }
            let orientation=(props[kCGImagePropertyOrientation] as? Int) ?? 1
            guard (1...8).contains(orientation) else { throw Failure.unsupportedLayout }
            let type=CGImageSourceGetType(source) as String?
            let side=MarqoNativePreprocessor.side
            let tensor=try MLMultiArray(shape:[1,3,NSNumber(value:side),NSNumber(value:side)],dataType:.float32)
            let status:Int32
            if type == UTType.jpeg.identifier {
                // JPEG case takes libjpeg-turbo's numeric RGB directly, never
                // ColorSync. In particular P3 canonical JPEG colorants match
                // the OpenCLIP/PIL operations which do not apply the ICC tag.
                let profile=props[kCGImagePropertyProfileName] as? String
                guard layout == .preparedOpaqueJPEG || profile?.localizedCaseInsensitiveContains("display p3") != true else {
                    throw Failure.unsupportedLayout
                }
                status=tensor.withUnsafeMutableBufferPointer(ofType:Float.self){ out,strides in
                    guard strides[1]==side*side,strides[2]==side,strides[3]==1 else { return -1 }
                    return bytes.withUnsafeBytes { input in
                        wt_marqo_jpeg(storage,input.bindMemory(to:UInt8.self).baseAddress,bytes.count,
                                      Int32(w),Int32(h),Int32(orientation),out.baseAddress,out.count)
                    }
                }
            } else {
                // Preserve the frozen non-JPEG path. It purposely does not
                // claim alpha, CMYK, HDR, grayscale or wide-gamut PNG parity.
                guard type == UTType.png.identifier,
                      let image=CGImageSourceCreateImageAtIndex(source,0,options),
                      image.width==w,image.height==h,image.bitsPerComponent==8,
                      let space=image.colorSpace,space.model == .rgb,space.name != CGColorSpace.displayP3,
                      image.alphaInfo == .none || image.alphaInfo == .noneSkipFirst || image.alphaInfo == .noneSkipLast
                else { throw Failure.unsupportedLayout }
                var rgba=[UInt8](repeating:0,count:w*h*4)
                try rgba.withUnsafeMutableBytes { p in
                    guard let ctx=CGContext(data:p.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                              space:MarqoNativePreprocessor.sRGB,
                              bitmapInfo:CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue)
                    else { throw Failure.unreadable }
                    ctx.setBlendMode(.copy)
                    ctx.interpolationQuality = .none
                    ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
                }
                status=tensor.withUnsafeMutableBufferPointer(ofType:Float.self){ out,strides in
                    guard strides[1]==side*side,strides[2]==side,strides[3]==1 else { return -1 }
                    return rgba.withUnsafeBufferPointer { input in
                        wt_marqo_rgba(storage,input.baseAddress,input.count,
                                      Int32(w),Int32(h),Int32(orientation),out.baseAddress,out.count)
                    }
                }
            }
            guard status == 0 else { throw Failure.nativeStatus(status) }
            return tensor
        }
    }

    /// Explicit one-shot API; use a scoped Workspace for a sequence.
    static func input(at url:URL,layout:Layout = .strictReference)throws -> MLMultiArray {
        try Workspace().input(at:url,layout:layout)
    }
}
#endif
