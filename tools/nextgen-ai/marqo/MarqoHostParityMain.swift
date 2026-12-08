import Accelerate
import CoreML
import Foundation

/// Compile with MarqoNativePreprocessor.swift in an isolated host workspace.
@main
struct MarqoHostParityMain {
    struct Lock: Decodable { let rows:[Row] }
    struct Row: Decodable { let id:String, image:String, inputFile:String, referenceFile:String }
    struct Sample: Encodable {
        let id:String, tensorMaxAbs:Float, tensorMeanAbs:Float, exactCosine:Float, nativeCosine:Float
    }

    static func main() throws {
        guard CommandLine.arguments.count==3 else { throw CocoaError(.fileReadInvalidFileName) }
        let root=URL(filePath:CommandLine.arguments[1])
        let cfg=MLModelConfiguration(); cfg.computeUnits = .cpuOnly
        let model=try MLModel(contentsOf:URL(filePath:CommandLine.arguments[2]),configuration:cfg)
        let lock=try JSONDecoder().decode(Lock.self,from:Data(contentsOf:root.appending(path:"lock.json")))
        func values(_ path:String)throws->[Float] {
            let d=try Data(contentsOf:root.appending(path:path))
            return d.withUnsafeBytes { p in
                (0..<d.count/4).map{Float(bitPattern:UInt32(littleEndian:p.loadUnaligned(fromByteOffset:$0*4,as:UInt32.self)))}
            }
        }
        let results=try lock.rows.map { row in
            try autoreleasepool {
                let x=try MarqoNativePreprocessor.input(at:root.appending(path:row.image))
                let expected=try values(row.inputFile)
                let v=x.withUnsafeBufferPointer(ofType:Float.self){Array($0)}
                let ref=try values(row.referenceFile)
                guard v.count==expected.count, ref.count==768 else { throw CocoaError(.fileReadCorruptFile) }
                let doses=zip(v,expected).map { abs($0-$1) }
                let exact=try MLMultiArray(shape:[1,3,224,224],dataType:.float32)
                exact.withUnsafeMutableBufferPointer(ofType:Float.self){b,_ in for i in 0..<expected.count { b[i]=expected[i] } }
                func compare(_ input:MLMultiArray)throws -> Float {
                    let feat=try MLDictionaryFeatureProvider(dictionary:["pixel_values":MLFeatureValue(multiArray:input)])
                    let predicted=try model.prediction(from:feat)
                    guard let e=predicted.featureValue(for:"embedding")?.multiArrayValue,e.count==ref.count else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    let eValues=(0..<e.count).map{e[$0].floatValue}
                    return vDSP.dot(eValues,ref)/sqrt(vDSP.dot(eValues,eValues)*vDSP.dot(ref,ref))
                }
                return try Sample(id:row.id,tensorMaxAbs:doses.max() ?? 0,tensorMeanAbs:doses.reduce(0,+)/Float(doses.count),
                                  exactCosine:compare(exact),nativeCosine:compare(x))
            }
        }
        let enc=JSONEncoder(); enc.outputFormatting=[.prettyPrinted,.sortedKeys]
        print(String(decoding:try enc.encode(results),as:UTF8.self))
        if results.contains(where:{!($0.exactCosine>0.999) || !($0.nativeCosine>0.999)}) { exit(2) }
    }
}
