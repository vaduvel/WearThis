import Foundation

/// User-reviewed label facts. Photo appearance and product identity are never
/// inferred here. Optional on Garment so old JSON needs no migration.
struct GarmentLabelEvidence: Codable, Equatable, Sendable {
    enum IdentifierKind: String, Codable, Equatable, Sendable {
        case ean8, ean13, upcE, code128, code39, qr
    }

    struct ProductIdentifier: Codable, Equatable, Sendable {
        let kind: IdentifierKind
        let value: String
    }

    struct Fiber: Codable, Equatable, Sendable {
        let id: String
        let percent: Int
    }

    let brand: String?
    let size: String?
    let fibers: [Fiber]
    let articleReference: String?
    /// Literal reviewed text, not an appliance setting or availability state.
    let careInstructions: [String]
    let identifiers: [ProductIdentifier]
    let productURL: URL?

    var isEmpty: Bool {
        brand == nil && size == nil && fibers.isEmpty && articleReference == nil
            && careInstructions.isEmpty && identifiers.isEmpty && productURL == nil
    }
}

struct GarmentLabelDraft: Equatable, Sendable {
    var brand = ""
    var size = ""
    var composition = ""
    var reference = ""
    var care = ""
    var identifiers: [GarmentLabelEvidence.ProductIdentifier] = []
    var productURL = ""

    init(previous: GarmentLabelEvidence? = nil) {
        guard let previous else { return }
        brand = previous.brand ?? ""
        size = previous.size ?? ""
        composition = previous.fibers.map { "\($0.percent)% \($0.id)" }.joined(separator: "\n")
        reference = previous.articleReference ?? ""
        care = previous.careInstructions.joined(separator: "\n")
        identifiers = previous.identifiers
        productURL = previous.productURL?.absoluteString ?? ""
    }

    var hasInvalidComposition: Bool {
        !composition.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && GarmentLabelParser.composition(composition) == nil
    }

    var hasInvalidURL: Bool {
        !productURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && GarmentLabelParser.verifiedProductURL(productURL) == nil
    }

    var hasInvalidText: Bool {
        let single = [(brand, 80), (size, 24), (reference, 64)]
        let invalidSingle = single.contains { value, limit in
            !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && GarmentLabelParser.clean(value, limit: limit) == nil
        }
        let lines = care.split(whereSeparator: \.isNewline).filter {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }
        return invalidSingle || lines.count > 12
            || lines.contains { GarmentLabelParser.clean(String($0), limit: 160) == nil }
    }

    /// The caller invokes this only on explicit draft confirmation.
    func confirmed() -> GarmentLabelEvidence? {
        guard !hasInvalidComposition, !hasInvalidURL, !hasInvalidText else { return nil }
        return GarmentLabelEvidence(
            brand: GarmentLabelParser.clean(brand, limit: 80),
            size: GarmentLabelParser.clean(size, limit: 24),
            fibers: GarmentLabelParser.composition(composition) ?? [],
            articleReference: GarmentLabelParser.clean(reference, limit: 64),
            careInstructions: Array(care.split(whereSeparator: \.isNewline).compactMap {
                GarmentLabelParser.clean(String($0), limit: 160)
            }.prefix(12)),
            identifiers: Array(identifiers.prefix(8).compactMap {
                GarmentLabelParser.identifier(kind: $0.kind, text: $0.value)
            }),
            productURL: GarmentLabelParser.verifiedProductURL(productURL)
        )
    }

    mutating func addScan(_ scan: GarmentLabelDraft) {
        // A second blurry label never silently replaces a reviewed/manual field.
        if brand.isEmpty { brand = scan.brand }
        if size.isEmpty { size = scan.size }
        if composition.isEmpty { composition = scan.composition }
        if reference.isEmpty { reference = scan.reference }
        if care.isEmpty { care = scan.care }
        for item in scan.identifiers where !identifiers.contains(item) && identifiers.count < 8 {
            identifiers.append(item)
        }
        // A camera QR does not silently become the user's authorized product URL.
    }
}

enum GarmentLabelParser {
    static func parse(lines: [String], identifiers: [GarmentLabelEvidence.ProductIdentifier] = []) -> GarmentLabelDraft {
        let lines = Array(lines.prefix(40).compactMap { clean($0, limit: 160) })
        var draft = GarmentLabelDraft()
        draft.brand = value(lines, prefixes: ["brand", "marca", "marque", "marke"]) ?? ""
        draft.size = value(lines, prefixes: ["size", "marime", "taille", "groesse", "größe", "taglia", "talla"]) ?? ""
        draft.reference = value(lines, prefixes: ["article", "articol", "reference", "referinta", "ref", "style no", "item no"]) ?? ""

        let compartmentWords = ["lining", "shell", "outer", "inner", "doublure", "captuseala",
                                "forro", "fodera", "exterior", "futter", "trim", "padding"]
        let compartments = lines.contains { line in
            let key = normalized(line)
            return compartmentWords.contains(where: { key.hasPrefix($0 + ":") || key.hasPrefix($0 + " ") || key == $0 })
        }
        // Avoid summing shell and lining or inferring a blend from partial evidence.
        if !compartments {
            let percentLines = lines.filter { $0.contains("%") }
            if let fibers = composition(percentLines.joined(separator: "\n")) {
                draft.composition = fibers.map { "\($0.percent)% \($0.id)" }.joined(separator: "\n")
            }
        }

        let carePatterns = [
            #"^(?:machine wash|hand wash|do not wash|wash with |wash separately|wash inside out|do not bleach|non-chlorine bleach|do not tumble dry|tumble dry|line dry|lay flat to dry|dry flat|do not iron|cool iron|iron at |do not dry clean|dry clean only|professional dry clean)"#,
            #"^(?:spalare manuala|spalati manual|spalati la |a nu se spala|nu se spala|a nu se inalbi|nu folositi inalbitor|nu uscati la uscator|nu calcati|curatare chimica|nu curatati chimic)"#
        ]
        draft.care = lines.filter { line in
            let candidate = normalized(line)
            return carePatterns.contains { candidate.range(of: $0, options: .regularExpression) != nil }
        }.prefix(12).joined(separator: "\n")
        draft.identifiers = Array(SetKey.unique(identifiers.compactMap { identifier(kind: $0.kind, text: $0.value) }).prefix(8))
        return draft
    }

    static func clean(_ raw: String, limit: Int) -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= limit,
              value.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return value
    }

    private static func normalized(_ raw: String) -> String {
        raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
    }

    private static func value(_ lines: [String], prefixes: [String]) -> String? {
        for line in lines {
            let pieces = line.split(maxSplits: 1, omittingEmptySubsequences: false, whereSeparator: { $0 == ":" || $0 == "#" })
            guard pieces.count == 2, prefixes.contains(normalized(pieces[0].trimmingCharacters(in: .whitespaces))) else { continue }
            if let capture = clean(String(pieces[1]), limit: 80) { return capture }
        }
        return nil
    }

    private static let aliases = [
        "cotton":"cotton", "bumbac":"cotton", "coton":"cotton", "baumwolle":"cotton", "cotone":"cotton",
        "polyester":"polyester", "poliester":"polyester", "poliestere":"polyester",
        "elastane":"elastane", "elastan":"elastane", "elastano":"elastane", "spandex":"elastane",
        "wool":"wool", "lana":"wool", "laine":"wool", "wolle":"wool",
        "viscose":"viscose", "viscoza":"viscose", "viskose":"viscose", "rayon":"viscose",
        "polyamide":"polyamide", "poliamida":"polyamide", "nylon":"polyamide",
        "linen":"linen", "in":"linen", "lino":"linen", "lin":"linen",
        "silk":"silk", "matase":"silk", "soie":"silk", "seide":"silk",
        "acrylic":"acrylic", "acril":"acrylic", "acryl":"acrylic",
        "cashmere":"cashmere", "casmir":"cashmere", "lyocell":"lyocell", "modal":"modal", "hemp":"hemp",
        "acetate":"acetate", "acetat":"acetate", "ramie":"ramie"
    ]

    static func composition(_ raw: String) -> [GarmentLabelEvidence.Fiber]? {
        let text = normalized(raw)
        guard !text.isEmpty, text.count <= 350 else { return nil }
        let aliasesPattern = aliases.keys.sorted().map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        guard let regex = try? NSRegularExpression(
            pattern: #"\b(?:(100|[1-9][0-9]?)\s*%\s*("# + aliasesPattern + #")\b|("#
            + aliasesPattern + #")\s+(100|[1-9][0-9]?)\s*%)"#
        ) else { return nil }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        // Decimal OCR must not be reinterpreted as a different integer.
        guard text.range(of: #"[0-9][.,][0-9]+\s*%"#, options: .regularExpression) == nil,
              matches.count == text.filter({ $0 == "%" }).count, !matches.isEmpty else { return nil }
        // A percent pair embedded in unrelated prose is not proof of a complete blend.
        let remainder = NSMutableString(string: text)
        for match in matches.reversed() { remainder.replaceCharacters(in: match.range, with: "") }
        let unexplained = (remainder as String).replacingOccurrences(
            of: #"(?m)^\s*(?:composition|compozitie|material|fibres|fiber content)\s*:"#,
            with: "", options: .regularExpression)
        guard unexplained.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(
            CharacterSet(charactersIn: ",;/+·-"))).isEmpty else { return nil }
        func capture(_ match: NSTextCheckingResult, _ i: Int) -> String? {
            Range(match.range(at: i), in: text).map { String(text[$0]) }
        }
        let fibers: [GarmentLabelEvidence.Fiber] = matches.compactMap { match in
            guard let rawPercent = capture(match, 1) ?? capture(match, 4), let percent = Int(rawPercent),
                  let alias = capture(match, 2) ?? capture(match, 3), let id = aliases[alias] else { return nil }
            return .init(id: id, percent: percent)
        }
        guard fibers.count == matches.count, Set(fibers.map(\.id)).count == fibers.count,
              fibers.map(\.percent).reduce(0, +) == 100 else { return nil }
        return fibers
    }

    static func identifier(kind: GarmentLabelEvidence.IdentifierKind, text: String) -> GarmentLabelEvidence.ProductIdentifier? {
        guard let value = clean(text, limit: 120) else { return nil }
        switch kind {
        case .ean8, .ean13:
            let digits = value.utf8.compactMap { (48...57).contains($0) ? Int($0 - 48) : nil }
            let length = kind == .ean8 ? 8 : 13
            guard digits.count == value.utf8.count, digits.count == length, let check = digits.last else { return nil }
            let sum = digits.dropLast().reversed().enumerated().reduce(0) { $0 + $1.element * ($1.offset.isMultiple(of: 2) ? 3 : 1) }
            guard (10 - sum % 10) % 10 == check else { return nil }
        case .upcE:
            // Verify by UPC-A expansion rather than trusting OCR or assuming its
            // compressed payload is a searchable cross-catalog product ID.
            let d = Array(value)
            guard d.count == 8, d.allSatisfy({ ("0"..."9").contains(String($0)) }),
                  d[0] == "0" || d[0] == "1" else { return nil }
            let payload: String
            switch d[6] {
            case "0", "1", "2": payload = "\(d[0])\(d[1])\(d[2])\(d[6])0000\(d[3])\(d[4])\(d[5])\(d[7])"
            case "3": payload = "\(d[0])\(d[1])\(d[2])\(d[3])00000\(d[4])\(d[5])\(d[7])"
            case "4": payload = "\(d[0])\(d[1])\(d[2])\(d[3])\(d[4])00000\(d[5])\(d[7])"
            default: payload = "\(d[0])\(d[1])\(d[2])\(d[3])\(d[4])\(d[5])0000\(d[6])\(d[7])"
            }
            guard identifier(kind: .ean13, text: "0" + payload) != nil else { return nil }
        case .qr:
            if let url = verifiedProductURL(value) {
                return .init(kind: kind, value: url.absoluteString)
            }
            fallthrough
        case .code128, .code39:
            // An arbitrary URL, contact card or tracking payload is not a
            // verified product identifier. Keep only a plain reference string.
            guard value.range(of: #"^[A-Za-z0-9][A-Za-z0-9 ._/-]{1,63}$"#, options: .regularExpression) != nil,
                  !value.contains("://"), !value.lowercased().hasPrefix("www.") else { return nil }
        }
        return .init(kind: kind, value: value)
    }

    static func verifiedProductURL(_ raw: String) -> URL? {
        guard let value = clean(raw, limit: 500), let parts = URLComponents(string: value),
              parts.scheme?.lowercased() == "https", let host = parts.host?.lowercased(),
              host.contains("."), !host.hasSuffix(".local"), !host.hasSuffix(".localhost"),
              host.last?.isLetter == true, parts.user == nil, parts.password == nil, parts.port == nil,
              parts.query == nil, parts.fragment == nil, parts.url?.host != nil else { return nil }
        // Store the URL as non-clickable text in this workflow. No fetch,
        // redirects, preview, credential or local file access is performed.
        return parts.url
    }
}

private enum SetKey {
    static func unique(_ ids: [GarmentLabelEvidence.ProductIdentifier]) -> [GarmentLabelEvidence.ProductIdentifier] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0.kind.rawValue + ":" + $0.value).inserted }
    }
}
