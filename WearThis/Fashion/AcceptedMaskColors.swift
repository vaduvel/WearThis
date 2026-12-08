import Foundation

/// Only called after a successful explicit cutout commit. This policy neither changes the shipping
/// color path nor performs a second image extraction; use the alpha-aware palette of that candidate.
/// It emits reviewable decisions, never garment mutations until the separate explicit confirmation.
enum AcceptedMaskColors {
    enum Withheld: String, Sendable, Equatable {
        case noReliableForeground, ambiguousDenim, pairedAccentUnverified
        case absenceIsNotEvidence, confirmedOrLegacy

        var explanation: String {
            switch self {
            case .noReliableForeground: "Decupajul nu oferă suficiente informații despre culoare."
            case .ambiguousDenim: "Lumina și fundalul pot face denimul să pară gri. Verifică nuanța manual."
            case .pairedAccentUnverified: "Umbrele și marginile perechii pot apărea ca accente. Verifică-le manual."
            case .absenceIsNotEvidence: "Nu am confirmat alte accente; păstrez culorile existente."
            case .confirmedOrLegacy: "Păstrez valoarea confirmată sau salvată anterior."
            }
        }
    }

    enum Decision<Value: Equatable & Sendable>: Equatable, Sendable {
        case unchanged
        case change(from: Value, to: Value)
        case withheld(Withheld)

        var suggestion: Value? {
            guard case .change(_, let value) = self else { return nil }
            return value
        }
    }

    /// The caller must pass the same accepted token while this review is visible. Replace it on
    /// image/cutout change or Undo. Wardrobe paths should additionally use current photo/cutout IDs.
    struct Proposal: Equatable, Sendable {
        let acceptedToken: UUID
        let photoRevision: UUID
        let primary: Decision<GarmentColor>
        let secondary: Decision<Set<GarmentColor>>
        let measuredCoverage: [Coverage]

        fileprivate let snapshot: Snapshot
        fileprivate let existing: Bool

        var hasSuggestion: Bool { primary.suggestion != nil || secondary.suggestion != nil }

        /// Returns nil for cancellation, stale photo/gesture/field changes, no selected change,
        /// or a change that would duplicate primary and a retained accent. Never strips an
        /// accent as a side effect of agreeing to a primary-color change.
        func applying(to current: Garment, acceptedToken currentToken: UUID?,
                      approvePrimary: Bool, approveSecondary: Bool,
                      at date: Date = Date()) -> Garment? {
            guard currentToken == acceptedToken, snapshot == Snapshot(current) else { return nil }
            let primary = approvePrimary && !AcceptedMaskColors.protected(.color, current: current, existing: existing)
                ? self.primary.suggestion : nil
            let secondary = approveSecondary && !AcceptedMaskColors.protected(.secondaryColors, current: current, existing: existing)
                ? self.secondary.suggestion : nil
            guard primary != nil || secondary != nil else { return nil }
            let finalPrimary = primary ?? current.color
            let finalSecondary = secondary ?? current.fashionAttributes?.secondaryColors ?? []
            guard !finalSecondary.contains(finalPrimary) else { return nil }
            var result = current
            var records = current.attributeProvenance ?? [:]
            if let primary {
                result.color = primary
                records[.color] = confirmed(primary.rawValue, date: date)
            }
            if let secondary {
                var attributes = current.fashionAttributes ?? FashionAttributes()
                attributes.secondaryColors = secondary
                result.fashionAttributes = attributes
                if let encoded = Garment.encode(secondary) {
                    records[.secondaryColors] = confirmed(encoded, date: date)
                }
            }
            result.attributeProvenance = records
            return result
        }

        private func confirmed(_ value: String, date: Date) -> GarmentAttributeRecord {
            .init(source: .userConfirmed, updatedAt: date,
                  original: .init(value: value, source: .colorAnalysis, photoRevision: photoRevision,
                                  modelVersion: nil))
        }
    }

    struct Coverage: Equatable, Sendable {
        let color: GarmentColor
        let fraction: Double
    }

    fileprivate struct Snapshot: Equatable, Sendable {
        let garmentID: UUID
        let photoID: UUID?
        let photoDigest: String?
        let cutoutRevision: UUID?
        let primary: GarmentColor
        let secondary: Set<GarmentColor>?
        let primarySource: GarmentAttributeRecord?
        let secondarySource: GarmentAttributeRecord?
        let category: GarmentCategory
        let subtype: FashionSubtype?
        let material: String?

        init(_ value: Garment) {
            garmentID = value.id; photoID = value.photoID; photoDigest = value.photoDigest
            cutoutRevision = value.cutoutRevision; primary = value.color
            secondary = value.fashionAttributes?.secondaryColors
            primarySource = value.attributeProvenance?[.color]
            secondarySource = value.attributeProvenance?[.secondaryColors]
            category = value.category; subtype = value.fashionAttributes?.subtype
            material = value.fashionAttributes?.material
        }
    }

    /// Use nil before Apply, on failed persistence or on canceled/discarded candidates.
    /// No new thresholds or training: gray denim with no existing confident blue proposal, and
    /// novel pair accents, are declined as product-safety decisions rather than reclassified.
    static func evaluate(palette: [FashionSwatch], current: Garment,
                         acceptedToken: UUID?, photoRevision: UUID,
                         isExisting: Bool, pairedFootwear: Bool) -> Proposal? {
        guard let acceptedToken else { return nil }
        let coverage = FashionColor.labelCoverage(palette).map { Coverage(color: $0.color, fraction: $0.fraction) }
        let colors = FashionColor.photoColors(from: palette, estimated: false, policy: .separated)
        let oldPrimary = current.color
        let oldSecondary = current.fashionAttributes?.secondaryColors ?? []
        let primary: Decision<GarmentColor>
        let secondary: Decision<Set<GarmentColor>>
        if let colors {
            if isDenim(current), colors.primary == .gray, !protected(.color, current: current, existing: isExisting) {
                primary = .withheld(.ambiguousDenim)
            } else if colors.primary == oldPrimary {
                primary = .unchanged
            } else if protected(.color, current: current, existing: isExisting) {
                primary = .withheld(.confirmedOrLegacy)
            } else {
                primary = .change(from: oldPrimary, to: colors.primary)
            }

            if colors.secondary == oldSecondary {
                secondary = .unchanged
            } else if protected(.secondaryColors, current: current, existing: isExisting) {
                secondary = .withheld(.confirmedOrLegacy)
            } else if pairedFootwear {
                secondary = .withheld(.pairedAccentUnverified)
            } else if colors.secondary.isEmpty {
                secondary = .withheld(.absenceIsNotEvidence)
            } else {
                secondary = .change(from: oldSecondary, to: colors.secondary)
            }
        } else {
            primary = .withheld(.noReliableForeground)
            secondary = .withheld(.noReliableForeground)
        }
        return Proposal(acceptedToken: acceptedToken, photoRevision: photoRevision,
                        primary: primary, secondary: secondary, measuredCoverage: coverage,
                        snapshot: Snapshot(current), existing: isExisting)
    }

    private static func protected(_ field: GarmentAttribute, current: Garment, existing: Bool) -> Bool {
        if let record = current.attributeProvenance?[field] { return record.source.isUserValue }
        return existing && current.attributeValue(field) != nil
    }

    private static func isDenim(_ garment: Garment) -> Bool {
        garment.fashionAttributes?.subtype == .jeans
            || garment.fashionAttributes?.subtype == .denimSkirt
            || garment.fashionAttributes?.material?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "denim"
    }
}
