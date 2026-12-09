#if DEBUG
import Darwin
import OSLog
import SwiftUI
import UIKit

@MainActor
enum SmartImportQA {
    static let active = ProcessInfo.processInfo.arguments.contains("-wearthis-qa-smart-import")
    static let requestedAppearance: ColorScheme? = {
        guard active else { return nil }
        if ProcessInfo.processInfo.arguments.contains("-wearthis-qa-import-dark") { return .dark }
        if ProcessInfo.processInfo.arguments.contains("-wearthis-qa-import-light") { return .light }
        return nil
    }()
    private nonisolated static let log = Logger(subsystem: "ro.wearthis.ios", category: "SmartImportQA")

    static func sources() -> [GarmentImportSource] {
        let arguments = ProcessInfo.processInfo.arguments
        // Explicit local-device QA only: load a bounded photo set from the
        // app's temporary container. Never package personal photos in the app.
        let inputPrefix = "-wearthis-taxonomy-qa-input="
        if arguments.contains("-wearthis-taxonomy-qa-native-marqo"),
           let input = arguments.first(where: { $0.hasPrefix(inputPrefix) }) {
            guard let uuid = UUID(uuidString: String(input.dropFirst(inputPrefix.count))) else { return [] }
            let directory = URL.temporaryDirectory.appending(path: "WearThisTaxonomyQA-\(uuid.uuidString)", directoryHint: .isDirectory)
            let files = (try? FileManager.default.contentsOfDirectory(at: directory,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []
            return files.filter { url in
                guard ["jpg", "jpeg", "png", "heic"].contains(url.pathExtension.lowercased()),
                      let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
                return values.isRegularFile == true && values.isSymbolicLink == false
            }.sorted { $0.lastPathComponent < $1.lastPathComponent }.prefix(24).map { url in
                GarmentImportSource {
                    try await Task.detached(priority: .userInitiated) { try GarmentImages.prepare(at: url) }.value
                }
            }
        }
        let bundled = (Bundle.main.urls(forResourcesWithExtension: "jpg", subdirectory: "SmartImport-QAFixtures") ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        if !bundled.isEmpty {
            let count = arguments.contains("-wearthis-qa-import-one") ? 1 : 20
            return bundled.prefix(count).map { url in
                GarmentImportSource {
                    try await Task.detached(priority: .userInitiated) { try GarmentImages.prepare(at: url) }.value
                }
            }
        }
        let count = arguments.contains("-wearthis-qa-import-three") ? 3 : 1
        return (0..<count).map { index in
            GarmentImportSource {
                let colors: [UIColor] = [.systemBlue, .systemGreen, .systemBrown]
                let canvas = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 160))
                let image = canvas.image { context in
                    UIColor.white.setFill()
                    context.fill(CGRect(x: 0, y: 0, width: 128, height: 160))
                    colors[index].setFill()
                    let path = UIBezierPath()
                    path.move(to: CGPoint(x: 32, y: 20))
                    for point in [(15, 54), (32, 68), (38, 58), (38, 135), (90, 135), (90, 58), (96, 68), (113, 54), (96, 20)] {
                        path.addLine(to: CGPoint(x: point.0, y: point.1))
                    }
                    path.close()
                    path.fill()
                }
                guard let bytes = image.jpegData(compressionQuality: 0.9) else { throw GarmentImages.ImageError.unreadable }
                return try await GarmentImportSource.camera(bytes).prepare()
            }
        }
    }

    static func measureImport(_ action: () async -> Int) async {
        guard active else { _ = await action(); return }
        let initialMemory = footprint()
        let thermalStart = ProcessInfo.processInfo.thermalState.rawValue
        let started = ContinuousClock.now
        let sampler = Task.detached(priority: .utility) {
            var peak = initialMemory
            while !Task.isCancelled {
                peak = max(peak, footprint())
                try? await Task.sleep(for: .milliseconds(50))
            }
            return max(peak, footprint())
        }
        let images = await action()
        let elapsed = started.duration(to: .now)
        sampler.cancel()
        let peak = await sampler.value
        let thermalEnd = ProcessInfo.processInfo.thermalState.rawValue
        let report = "import photos=\(images) elapsed=\(elapsed) beforeBytes=\(initialMemory) peakBytes=\(peak) thermal=\(thermalStart)->\(thermalEnd)"
        log.notice("\(report, privacy: .public)")
        append(report)
    }

    static func inference(_ elapsed: Duration, usedCache: Bool) {
        let report = "classification elapsed=\(elapsed) cached=\(usedCache)"
        log.notice("\(report, privacy: .public)")
        append(report)
    }

    private static func append(_ report: String) {
        let directory = URL.documentsDirectory.appending(path: "SmartImport-QA", directoryHint: .isDirectory)
        let file = directory.appending(path: "metrics.txt")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let bytes = Data("\(report)\n".utf8)
            if let handle = try? FileHandle(forWritingTo: file) {
                try handle.seekToEnd()
                try handle.write(contentsOf: bytes)
                try handle.close()
            } else {
                try bytes.write(to: file)
            }
        } catch {
            log.error("Failed to write local QA metrics")
        }
    }

    private nonisolated static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { buffer in
            buffer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }
}
#endif
