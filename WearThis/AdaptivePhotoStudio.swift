import CoreImage
import ImageIO
import SwiftUI
import Vision
import VisionKit

enum AdaptivePhotoStudio {
    static var enabled: Bool {
        FashionCLIPInput.isLabBuild && ProcessInfo.processInfo.arguments.contains("-wearthis-lab-adaptive-photo")
    }

    struct Point: Equatable, Sendable {
        let x: CGFloat
        let y: CGFloat
        let include: Bool
    }

    enum Method: String, Sendable {
        case highResolution, selective, pair, iterative, subjectLift

        var title: String {
            switch self {
            case .highResolution: "Vision · detalii"
            case .selective: "Haina selectată"
            case .pair: "Pereche selectată"
            case .iterative: "Zone selectate"
            case .subjectLift: "Subiect VisionKit"
            }
        }
    }

    struct Diagnostics: Codable, Equatable, Sendable {
        var coverage: Double
        var borderContact: Double
        var rimTexture: Double
        var partialAlpha: Double
        var edgeFraction: Double
        var instances: Int
        var width: Int
        var height: Int

        // Review heuristics only: none is an independently measured loss or retained background rate.
        var needsReview: Bool { instances > 1 || coverage > 0.81 || borderContact > 0.24 || rimTexture > 0.15 }
    }

    struct Candidate: Sendable {
        let method: Method
        let png: Data
        let palette: [FashionSwatch]
        let diagnostics: Diagnostics?
        var reviewAlpha: [Double] = []
    }

    enum Failure: LocalizedError {
        case noSubject, pairNeedsConfirmation, unavailable, assetsMissing, tooManyPoints

        var errorDescription: String? {
            switch self {
            case .noSubject: "Nu am găsit un decupaj sigur. Încearcă alt punct sau păstrează originalul."
            case .pairNeedsConfirmation: "Selectează două zone distincte doar dacă formează o pereche."
            case .unavailable: "Această metodă nu este disponibilă pe dispozitiv."
            case .assetsMissing: "Refinarea cu puncte nu este disponibilă local. Poți selecta o haină sau folosi Vision."
            case .tooManyPoints: "Ai atins limita de puncte. Anulează un punct înainte să continui."
            }
        }
    }

    static func originalImage(_ url: URL, maxDimension: Int = 2048) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxDimension,
              ] as CFDictionary) else { throw GarmentImages.ImageError.unreadable }
        return image
    }

    static func vision(_ url: URL, method: Method, points: [Point] = [], maxDimension: Int = 2048, review: [Point] = []) throws -> Candidate {
        try Task.checkCancellation()
        let input = try originalImage(url, maxDimension: maxDimension)
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: input)
        try handler.perform([request])
        guard let result = request.results?.first, !result.allInstances.isEmpty else { throw Failure.noSubject }
        let selected: IndexSet
        switch method {
        case .highResolution:
            guard result.allInstances.count == 1 else { throw Failure.noSubject }
            selected = result.allInstances
        case .selective:
            guard points.count == 1, let point = points.first, let id = instance(at: point, in: result.instanceMask),
                  result.allInstances.contains(id) else { throw Failure.noSubject }
            selected = IndexSet(integer: id)
        case .pair:
            guard points.count == 2, result.allInstances.count == 2 else { throw Failure.pairNeedsConfirmation }
            selected = IndexSet(points.compactMap { instance(at: $0, in: result.instanceMask) }.filter { result.allInstances.contains($0) })
            guard selected.count == 2 else { throw Failure.pairNeedsConfirmation }
        default: throw Failure.unavailable
        }
        let buffer = try result.generateMaskedImage(ofInstances: selected, from: handler, croppedToInstancesExtent: false)
        try Task.checkCancellation()
        return try render(CIImage(cvPixelBuffer: buffer), source: input, instances: result.allInstances.count, method: method, review: review)
    }

    /// Region anchors from original-space labels, for accessible selection and diagnostics.
    static func instanceAnchors(_ url: URL, maxDimension: Int = 1280) throws -> [Point] {
        let input = try originalImage(url, maxDimension: maxDimension)
        let request = VNGenerateForegroundInstanceMaskRequest()
        try VNImageRequestHandler(cgImage: input).perform([request])
        guard let mask = request.results?.first?.instanceMask,
              CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8 else { return [] }
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(mask)?.assumingMemoryBound(to: UInt8.self) else { return [] }
        let w = CVPixelBufferGetWidth(mask), h = CVPixelBufferGetHeight(mask), stride = CVPixelBufferGetBytesPerRow(mask)
        guard w > 0, h > 0 else { return [] }
        var groups: [UInt8: [CGPoint]] = [:]
        for y in 0..<h {
            for x in 0..<w {
                let key = bytes[y * stride + x]
                if key != 0 { groups[key, default: []].append(CGPoint(x: x, y: y)) }
            }
        }
        let ordered = groups.sorted {
            $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count > $1.value.count
        }
        return ordered.compactMap { item in
            let count = CGFloat(item.value.count)
            guard count > 0 else { return nil }
            let total = item.value.reduce(CGPoint.zero) { .init(x: $0.x + $1.x, y: $0.y + $1.y) }
            let center = CGPoint(x: total.x / count, y: total.y / count)
            func distance(_ point: CGPoint) -> CGFloat { abs(center.x - point.x) + abs(center.y - point.y) }
            guard let p = item.value.min(by: { distance($0) < distance($1) }) else { return nil }
            return Point(x: (p.x + 0.5) / CGFloat(w), y: (p.y + 0.5) / CGFloat(h), include: true)
        }
    }

    private static func instance(at point: Point, in mask: CVPixelBuffer) -> Int? {
        guard (0...1).contains(point.x), (0...1).contains(point.y),
              CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8 else { return nil }
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(mask)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let w = CVPixelBufferGetWidth(mask), h = CVPixelBufferGetHeight(mask)
        guard w > 0, h > 0 else { return nil }
        let x = min(w - 1, Int(point.x * CGFloat(w))), y = min(h - 1, Int(point.y * CGFloat(h)))
        let label = Int(bytes[y * CVPixelBufferGetBytesPerRow(mask) + x])
        return label == 0 ? nil : label
    }

    static func iterative(_ url: URL, points: [Point], review: [Point] = []) async throws -> Candidate {
        guard #available(iOS 27, *), let first = points.first, first.include else { throw Failure.unavailable }
        guard points.count <= 13 else { throw Failure.tooManyPoints }
        let input = try originalImage(url, maxDimension: 1536)
        func normalized(_ p: Point) -> NormalizedPoint { .init(x: p.x, y: 1 - p.y) }
        let request = GenerateIterativeSegmentationRequest(seedPoint: normalized(first))
        request.qualityLevel = .balanced
        guard await request.assetStatus == .ready else { throw Failure.assetsMissing }
        for point in points.dropFirst() {
            if point.include { try request.addIncludedPoint(normalized(point)) }
            else { try request.addExcludedPoint(normalized(point)) }
        }
        try Task.checkCancellation()
        guard let result = try await request.perform(on: input, orientation: .up) else { throw Failure.noSubject }
        try Task.checkCancellation()
        let original = CIImage(cgImage: input)
        let mask = CIImage(cgImage: try result.cgImage)
        guard mask.extent.width > 0, mask.extent.height > 0 else { throw Failure.noSubject }
        let scaled = mask.transformed(by: .init(scaleX: original.extent.width / mask.extent.width,
                                               y: original.extent.height / mask.extent.height))
        let clear = CIImage(color: .clear).cropped(to: original.extent)
        let cutout = original.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: scaled])
        return try render(cutout, source: input, instances: 1, method: .iterative, review: review)
    }

    static func render(_ image: CIImage, source: CGImage, instances: Int, method: Method, review: [Point] = []) throws -> Candidate {
        let width = source.width, height = source.height
        guard width >= 2, height >= 2, !image.extent.isEmpty, !image.extent.isInfinite,
              abs(image.extent.width / CGFloat(width) - 1) < 0.02,
              abs(image.extent.height / CGFloat(height) - 1) < 0.02 else { throw Failure.noSubject }
        let side: CGFloat = 160
        let scale = min(1, side / CGFloat(max(width, height)))
        let w = max(2, Int((CGFloat(width) * scale).rounded(.down)))
        let h = max(2, Int((CGFloat(height) * scale).rounded(.down)))
        let normalized = image.transformed(by: .init(translationX: -image.extent.minX, y: -image.extent.minY))
        let context = CIContext(options: [.cacheIntermediates: false])
        let sample = normalized.transformed(by: .init(scaleX: CGFloat(w) / CGFloat(width), y: CGFloat(h) / CGFloat(height)))
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { region in
            guard let base = region.baseAddress else { return }
            context.render(sample, toBitmap: base, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: h),
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        }
        var visible = 0, partial = 0, border = 0, contour = 0, texture = 0
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            for x in 0..<w {
                let index = (y * w + x) * 4
                let alpha = bytes[index + 3]
                if alpha < 24 { continue }
                visible += 1
                if alpha < 232 { partial += 1 }
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
                if x == 0 || y == 0 || x == w - 1 || y == h - 1 { border += 1 }
                if x > 0, y > 0, x < w - 1, y < h - 1,
                   [index - 4, index + 4, index - w * 4, index + w * 4].contains(where: { bytes[$0 + 3] < 24 }) {
                    contour += 1
                    if bytes[index - 4 + 3] >= 232, alpha >= 232 {
                        let difference = (0..<3).reduce(0) { $0 + abs(Int(bytes[index + $1]) - Int(bytes[index - 4 + $1])) }
                        if difference > 75 { texture += 1 }
                    }
                }
            }
        }
        let coverage = Double(visible) / Double(w * h)
        guard (0.008..<0.97).contains(coverage), maxX > minX, maxY > minY else { throw Failure.noSubject }
        let diag = Diagnostics(coverage: coverage, borderContact: Double(border) / Double(2 * w + 2 * h - 4),
                               rimTexture: Double(texture) / Double(max(1, contour)),
                               partialAlpha: Double(partial) / Double(visible),
                               edgeFraction: Double(contour) / Double(visible), instances: instances, width: width, height: height)
        let sx = CGFloat(width) / CGFloat(w), sy = CGFloat(height) / CGFloat(h)
        // Bitmap rows are top-down, while CIImage crop rectangles use a lower-left origin.
        let region = CGRect(x: CGFloat(max(0, minX - 2)) * sx, y: CGFloat(max(0, h - 1 - maxY - 2)) * sy,
                            width: CGFloat(maxX - minX + 5) * sx, height: CGFloat(maxY - minY + 5) * sy)
            .intersection(normalized.extent).integral
        let png = try GarmentImages.transparentCutout(from: normalized.cropped(to: region))
        guard let rendered = UIImage(data: png)?.cgImage else { throw Failure.noSubject }
        let reviewAlpha = review.map { point -> Double in
            let x = min(w - 1, max(0, Int(point.x * CGFloat(w))))
            let y = min(h - 1, max(0, Int(point.y * CGFloat(h))))
            let region = (max(0, y - 1)...min(h - 1, y + 1)).flatMap { row in
                (max(0, x - 1)...min(w - 1, x + 1)).map { col in bytes[(row * w + col) * 4 + 3] }
            }.sorted()
            return Double(region[region.count / 2]) / 255
        }
        return .init(method: method, png: png, palette: FashionColor.extract(from: rendered), diagnostics: diag,
                     reviewAlpha: reviewAlpha)
    }

    @MainActor static func lift(_ url: URL, in view: UIImageView, interaction: ImageAnalysisInteraction) async throws -> Candidate {
        guard ImageAnalyzer.isSupported else { throw Failure.unavailable }
        let input = try await Task.detached(priority: .userInitiated) { try originalImage(url) }.value
        try Task.checkCancellation()
        let original = UIImage(cgImage: input)
        view.image = original
        interaction.preferredInteractionTypes = .imageSubject
        interaction.analysis = try await ImageAnalyzer().analyze(original, configuration: .init([]))
        let subjects = await interaction.subjects
        guard subjects.count == 1 else { throw Failure.noSubject }
        let image = try await interaction.image(for: subjects)
        guard let png = image.pngData(), let cg = image.cgImage,
              cg.alphaInfo != .none, cg.alphaInfo != .noneSkipFirst, cg.alphaInfo != .noneSkipLast else { throw Failure.noSubject }
        return .init(method: .subjectLift, png: png, palette: FashionColor.extract(from: cg), diagnostics: nil)
    }
}

private struct SubjectLiftHost: UIViewRepresentable {
    let source: URL
    let completed: (Result<AdaptivePhotoStudio.Candidate, Error>) -> Void

    final class Coordinator {
        var task: Task<Void, Never>?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.contentMode = .scaleAspectFit
        view.isUserInteractionEnabled = true
        let interaction = ImageAnalysisInteraction()
        view.addInteraction(interaction)
        context.coordinator.task = Task { @MainActor in
            do {
                let candidate = try await AdaptivePhotoStudio.lift(source, in: view, interaction: interaction)
                if !Task.isCancelled { completed(.success(candidate)) }
            } catch {
                if !Task.isCancelled { completed(.failure(error)) }
            }
        }
        return view
    }

    func updateUIView(_ uiView: UIImageView, context: Context) {}

    static func dismantleUIView(_ uiView: UIImageView, coordinator: Coordinator) {
        coordinator.task?.cancel()
    }
}

struct AdaptivePhotoStudioSheet: View {
    private typealias Point = AdaptivePhotoStudio.Point
    private typealias Candidate = AdaptivePhotoStudio.Candidate
    private enum Tool { case original, select, pair, add, remove }

    @Environment(\.dismiss) private var dismiss
    let source: URL
    let previousCutout: URL?
    let canPair: Bool
    let apply: (AdaptivePhotoStudio.Candidate) throws -> Void

    @State private var tool: Tool = .original
    @State private var points: [Point] = []
    @State private var candidate: Candidate?
    @State private var showCandidate = false
    @State private var working = false
    @State private var message: String?
    @State private var showLift = false
    @State private var task: Task<Void, Never>?
    @State private var preview: UIImage?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Originalul rămâne disponibil. Compară marginile și fundalul înainte să aplici un decupaj.")
                        .font(.subheadline)
                    stage
                    if let candidate {
                        Picker("Fotografie pentru comparație", selection: $showCandidate) {
                            Text(previousCutout == nil ? "Original" : "Decupaj anterior").tag(false)
                            Text("Propunere").tag(true)
                        }
                        .pickerStyle(.segmented)
                        if let diag = candidate.diagnostics, diag.needsReview {
                            Label("Verifică atent marginile și eventualele obiecte rămase.",
                                  systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                        }
                        Text(candidate.method.title).font(.footnote).foregroundStyle(.secondary)
                    }
                    if working { ProgressView("Pregătim decupajul…").accessibilityIdentifier("adaptive-progress") }
                    if let message { Text(message).font(.footnote).accessibilityIdentifier("adaptive-message") }
                    Group {
                        action("Compară cu Vision", "viewfinder", "adaptive-vision") {
                            points.removeAll()
                            run(mode: .highResolution, marks: [])
                        }
                        action("Compară cu Subject Lift", "person.crop.rectangle", "adaptive-lift") {
                            task?.cancel()
                            points.removeAll()
                            message = nil
                            working = true
                            tool = .original
                            showLift = true
                        }
                        action("Selectează haina", "scope", "adaptive-select") { setTool(.select) }
                        if canPair {
                            action("Selectează perechea de încălțăminte", "shoeprints.fill", "adaptive-pair") { setTool(.pair) }
                        }
                        if #available(iOS 27, *) {
                            action("Adaugă zonă", "plus.circle", "adaptive-add") { setTool(.add) }
                            action("Elimină zonă", "minus.circle", "adaptive-remove") { setTool(.remove) }
                        }
                    }
                    .disabled(working)
                    action("Anulează ultimul punct", "arrow.uturn.backward", "adaptive-undo") { undo() }
                        .disabled(working || points.isEmpty)
                    action("Revino la original", "photo", "adaptive-original") { reset() }
                }
                .padding(WearStyle.gutter)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Photo Studio")
            .navigationBarTitleDisplayMode(.inline)
            .background(WearStyle.editorialCanvas.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Anulează") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Aplică decupajul") {
                        guard let candidate else { return }
                        do { try apply(candidate); dismiss() }
                        catch { message = error.localizedDescription }
                    }
                    .disabled(candidate == nil || working || !showCandidate)
                    .accessibilityIdentifier("adaptive-apply")
                }
            }
        }
        .tint(WearStyle.editorialAccent)
        .onDisappear { task?.cancel() }
        .task {
            do {
                let source = source
                let decoded = try await Task.detached(priority: .userInitiated) {
                    try AdaptivePhotoStudio.originalImage(source, maxDimension: 640)
                }.value
                preview = UIImage(cgImage: decoded)
            } catch { message = error.localizedDescription }
        }
    }

    @ViewBuilder private var stage: some View {
        if showLift {
            SubjectLiftHost(source: source) { result in
                showLift = false
                working = false
                switch result {
                case let .success(value): candidate = value; showCandidate = true
                case let .failure(error): message = error.localizedDescription
                }
            }
            .frame(height: 260)
        } else if let candidate, showCandidate, let image = UIImage(data: candidate.png) {
            Image(uiImage: image).resizable().scaledToFit()
                .frame(maxWidth: .infinity).frame(height: 260)
                .accessibilityLabel("Decupaj propus pentru piesă")
                .accessibilityIdentifier("adaptive-preview")
        } else if tool == .original, candidate != nil, let previousCutout {
            SmartImportPreview(url: previousCutout, label: "Decupajul anterior").frame(height: 260)
        } else if let preview {
            GeometryReader { proxy in
                let scale = min(proxy.size.width / preview.size.width, proxy.size.height / preview.size.height)
                let size = CGSize(width: preview.size.width * scale, height: preview.size.height * scale)
                ZStack {
                    Image(uiImage: preview).resizable().scaledToFit().accessibilityHidden(true)
                    ForEach(Array(points.enumerated()), id: \.offset) { selection in
                        Circle().fill(selection.element.include ? .green : .red)
                            .strokeBorder(.white, lineWidth: 2)
                            .frame(width: 14, height: 14)
                            .position(x: selection.element.x * size.width, y: selection.element.y * size.height)
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { selected in
                    guard size.width > 0, size.height > 0 else { return }
                    choose(x: selected.location.x / size.width, y: selected.location.y / size.height)
                })
                .accessibilityLabel("Fotografia originală")
                .accessibilityAction(named: Text("Marchează centrul")) { choose(x: 0.5, y: 0.5) }
                .accessibilityAction(named: Text("Marchează partea stângă")) { choose(x: 0.3, y: 0.5) }
                .accessibilityAction(named: Text("Marchează partea dreaptă")) { choose(x: 0.7, y: 0.5) }
                .accessibilityIdentifier("adaptive-photo-surface")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(height: 260)
        }
    }

    private func action(_ title: String, _ symbol: String, _ identifier: String, operation: @escaping () -> Void) -> some View {
        Button(action: operation) {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier(identifier)
    }

    private func setTool(_ value: Tool) {
        if value == .select || value == .pair || tool == .select || tool == .pair { points.removeAll() }
        tool = value
        showCandidate = false
        message = switch value {
        case .pair: "Atinge fiecare pantof numai dacă e aceeași pereche. Vei verifica decupajul înainte de aplicare."
        case .select: "Atinge haina din fotografia originală."
        case .add: "Atinge o zonă care aparține hainei."
        case .remove: "Atinge o zonă nedorită. Marchează întâi haina dacă nu ai făcut-o."
        case .original: nil
        }
    }

    private func choose(x: CGFloat, y: CGFloat) {
        guard !working, (0...1).contains(x), (0...1).contains(y), tool != .original else { return }
        let point = Point(x: x, y: y, include: tool != .remove)
        switch tool {
        case .original: break
        case .select:
            points = [point]
            run(mode: .selective, marks: points)
        case .pair:
            if points.count == 2 { points.removeAll() }
            points.append(point)
            if points.count == 2 { run(mode: .pair, marks: points) }
        case .add, .remove:
            guard points.count < 13 else { message = AdaptivePhotoStudio.Failure.tooManyPoints.errorDescription; return }
            guard point.include || !points.isEmpty else { message = "Marchează mai întâi o zonă a hainei."; return }
            points.append(point)
            run(mode: .iterative, marks: points)
        }
    }

    private func undo() {
        guard !points.isEmpty else { return }
        points.removeLast()
        candidate = nil
        showCandidate = false
        if let first = points.first, first.include, tool == .add || tool == .remove {
            run(mode: .iterative, marks: points)
        }
    }

    private func reset() {
        task?.cancel()
        showLift = false
        working = false
        tool = .original
        points.removeAll()
        candidate = nil
        showCandidate = false
        message = nil
    }

    private func run(mode: AdaptivePhotoStudio.Method, marks: [Point]) {
        task?.cancel()
        working = true
        message = nil
        candidate = nil
        showCandidate = false
        let source = source
        task = Task {
            let worker = Task.detached(priority: .userInitiated) { () -> Result<Candidate, Error> in
                do {
                    if mode == .iterative { return .success(try await AdaptivePhotoStudio.iterative(source, points: marks)) }
                    return .success(try AdaptivePhotoStudio.vision(source, method: mode, points: marks))
                } catch { return .failure(error) }
            }
            let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            working = false
            switch result {
            case let .success(value): candidate = value; showCandidate = true
            case let .failure(error): message = error.localizedDescription
            }
        }
    }
}
