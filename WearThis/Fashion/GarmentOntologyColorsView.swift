import SwiftUI

struct GarmentOntologyColorsView: View {
    let taxonomy: CanonicalGarmentTaxonomy
    let read: () -> OntologyColors?
    let onChange: (OntologyColors, Bool) -> Void

    @Environment(\.locale) private var locale

    private enum Slot: String, CaseIterable, Identifiable {
        case primary, secondary, accent, pattern
        var id: String { rawValue }
        func title(_ english: Bool) -> String {
            switch self {
            case .primary: return english ? "Primary color" : "Culoare principală"
            case .secondary: return english ? "Secondary colors" : "Culori secundare"
            case .accent: return english ? "Accent colors" : "Culori de accent"
            case .pattern: return english ? "Pattern colors" : "Culorile imprimeului"
            }
        }
    }

    private var english: Bool { locale.language.languageCode?.identifier == "en" }
    private var current: OntologyColors? { read() }

    private func labels(_ slot: Slot) -> [OntologyColor] {
        switch slot {
        case .primary: current?.primary.map { [$0] } ?? []
        case .secondary: current?.secondary ?? []
        case .accent: current?.accent ?? []
        case .pattern: current?.pattern ?? []
        }
    }

    private func title(_ value: OntologyColor) -> String {
        guard let family = taxonomy.colorFamilies.first(where: { $0.id == value.familyID }) else {
            return GarmentOntologyUI.fallbackLabel(value.familyID)
        }
        let shade = family.shades.first { $0.id == value.shadeID }
        return shade.map { english ? $0.labels.en : $0.labels.ro } ?? (english ? family.labels.en : family.labels.ro)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(english ? "Choose a family and, optionally, a shade. This does not change the photograph."
                             : "Alege o familie și, opțional, o nuanță. Fotografia rămâne neschimbată.")
                    .font(.subheadline)
                    .foregroundStyle(WearStyle.editorialSecondary)
                ForEach(Slot.allCases) { slot in
                    SmartImportCard {
                        let values = labels(slot)
                        Text(slot.title(english))
                            .font(.subheadline.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        NavigationLink {
                            selectColor(slot: slot)
                        } label: {
                            Label(slot == .primary && !values.isEmpty
                                  ? (english ? "Change color" : "Schimbă culoarea")
                                  : (english ? "Choose color" : "Alege culoarea"), systemImage: "paintpalette")
                                .frame(minHeight: 44, alignment: .leading)
                        }
                        .accessibilityIdentifier("ontology-color-select-\(slot.rawValue)")
                        ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                            HStack {
                                Text(title(value))
                                Spacer()
                                Button(role: .destructive) { edit(slot, value, remove: true) } label: {
                                    Image(systemName: "minus.circle")
                                        .frame(minWidth: 44, minHeight: 44)
                                }
                                .accessibilityLabel(english ? "Remove \(title(value))" : "Elimină \(title(value))")
                            }
                        }
                    }
                }
            }
            .padding(WearStyle.gutter)
        }
        .background(WearStyle.editorialCanvas)
        .foregroundStyle(WearStyle.editorialInk)
        .navigationTitle(english ? "Color details" : "Detalii de culoare")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func selectColor(slot: Slot) -> some View {
        GarmentColorFamilySelection(taxonomy: taxonomy, english: english, heading: slot.title(english)) {
            edit(slot, $0, remove: false)
        }
    }

    private func edit(_ slot: Slot, _ value: OntologyColor, remove: Bool) {
        var next = current ?? OntologyColors()
        func changing(_ colors: [OntologyColor]) -> [OntologyColor] {
            let removed = colors.filter { $0.familyID != value.familyID || $0.shadeID != value.shadeID }
            return remove ? removed : removed + [value]
        }
        switch slot {
        case .primary:
            next.primary = remove ? nil : value
            if !remove { next.secondary = next.secondary.filter {
                $0.familyID != value.familyID || $0.shadeID != value.shadeID
            } }
        case .secondary:
            guard next.primary?.familyID != value.familyID || next.primary?.shadeID != value.shadeID else { return }
            next.secondary = changing(next.secondary)
        case .accent: next.accent = changing(next.accent)
        case .pattern: next.pattern = changing(next.pattern)
        }
        onChange(next, slot == .primary)
    }
}

private struct GarmentColorFamilySelection: View {
    let taxonomy: CanonicalGarmentTaxonomy
    let english: Bool
    let heading: String
    let choose: (OntologyColor) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var activeFamily: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(taxonomy.colorFamilies, id: \.id) { family in
                    let name = english ? family.labels.en : family.labels.ro
                    SmartImportCard {
                        if family.shades.isEmpty {
                            selection(name, familyID: family.id, shadeID: nil)
                        } else {
                            DisclosureGroup(isExpanded: Binding(
                                get: { activeFamily == family.id },
                                set: { activeFamily = $0 ? family.id : nil }
                            )) {
                                selection(english ? name + " (no shade)" : name + " (fără nuanță)",
                                          familyID: family.id, shadeID: nil)
                                ForEach(family.shades, id: \.id) { shade in
                                    selection(english ? shade.labels.en : shade.labels.ro,
                                              familyID: family.id, shadeID: shade.id)
                                }
                            } label: {
                                Text(name)
                                    .frame(minHeight: 44, alignment: .leading)
                            }
                            .accessibilityIdentifier("ontology-color-family-\(family.id)")
                        }
                    }
                }
            }
            .padding(WearStyle.gutter)
        }
        .background(WearStyle.editorialCanvas)
        .foregroundStyle(WearStyle.editorialInk)
        .navigationTitle(heading)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func selection(_ label: String, familyID: String, shadeID: String?) -> some View {
        Button {
            choose(OntologyColor(familyID: familyID, shadeID: shadeID, source: .userConfirmed))
            dismiss()
        } label: {
            Text(label)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("ontology-color-\(shadeID ?? familyID)")
    }
}

struct GarmentOntologyColorLink: View {
    @Binding var draft: GarmentAttributeDraft
    var focusedReview = false
    @Environment(\.locale) private var locale

    private var english: Bool { locale.language.languageCode?.identifier == "en" }

    var body: some View {
        if let taxonomy = CanonicalGarmentTaxonomy.shared {
            NavigationLink {
                GarmentOntologyColorSurface(draft: $draft, taxonomy: taxonomy, focusedReview: focusedReview)
            } label: {
                Label(english ? "Family and shade" : "Familie și nuanță", systemImage: "paintpalette")
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("garment-ontology-color")
        }
    }
}

private struct GarmentOntologyColorSurface: View {
    @Binding var draft: GarmentAttributeDraft
    let taxonomy: CanonicalGarmentTaxonomy
    let focusedReview: Bool

    var body: some View {
        GarmentOntologyColorsView(taxonomy: taxonomy,
            read: { draft.garment.resolvedOntology?.colors }
        ) { colors, primaryChanged in
            var item = draft.garment
            guard (item.ontology?.version ?? 2) == 2 else { return }
            var detail = item.ontology ?? GarmentOntologyMetadata()
            var persistedColors = colors
            if persistedColors.primary?.source == .legacyMapping { persistedColors.primary = nil }
            let hasColors = persistedColors.primary != nil || !persistedColors.secondary.isEmpty
                || !persistedColors.accent.isEmpty || !persistedColors.pattern.isEmpty
            detail.colors = hasColors ? persistedColors : nil
            item.ontology = detail.hasContent ? detail : nil
            if primaryChanged, let family = colors.primary?.familyID,
               let legacy = taxonomy.legacyColor(for: family) {
                item.color = legacy
                item.fashionAttributes?.secondaryColors?.remove(legacy)
            }
            // Only project a manually adjusted secondary array. Accent/pattern edits
            // keep independently authored legacy secondary-color designations.
            if !primaryChanged, colors.secondary != (draft.garment.resolvedOntology?.colors?.secondary ?? []) {
                let projected = Set(colors.secondary.compactMap { taxonomy.legacyColor(for: $0.familyID) })
                    .subtracting([.other, item.color])
                if !projected.isEmpty || item.fashionAttributes?.secondaryColors != nil {
                    item.fashionAttributes = item.fashionAttributes ?? FashionAttributes()
                    item.fashionAttributes?.secondaryColors = projected.isEmpty ? nil : projected
                }
            }
            if focusedReview {
                draft.editDuringBatchReview(item, field: primaryChanged ? .color : .secondaryColors)
            } else { draft.edit(item) }
        }
    }
}
