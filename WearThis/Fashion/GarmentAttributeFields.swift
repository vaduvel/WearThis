import SwiftUI

struct GarmentAttributeFields: View {
    @Binding var draft: GarmentAttributeDraft
    var importing = true
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale
    @State private var advanced = false
    @State private var choosingCanonicalType = false

    private var garment: Garment { draft.garment }
    private var english: Bool { locale.language.languageCode?.identifier == "en" }

    private func localized(_ ro: String, _ en: String) -> String { english ? en : ro }

    /// Keep legacy picker routes and labels stable; expanded data is never a new mandatory field.
    private var canonicalType: CanonicalGarmentType? {
        garment.resolvedOntology?.typeID.flatMap { CanonicalGarmentTaxonomy.shared?.type(id: $0) }
    }


    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SmartImportCard {
                category
                if garment.resolvedOntology?.familyID == nil { subtype }
                ontologyTypePicker
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Denumire").font(.caption).foregroundStyle(WearStyle.editorialSecondary)
                    TextField("Denumire (opțional)", text: garmentValue(\.name))
                        .submitLabel(.done)
                        .font(WearStyle.editorialTitle)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("garment-name")
                    sourceLabel(for: .name)
                }
                Divider()
                colors
            }
            SmartImportCard {
                GarmentSeasonLink(title: "Sezoane", suggested: garment.suggestedSeasons, seasons: garmentValue(\.seasons))
                sourceLabel(for: .seasons)
                Divider()
                styles
                if importing {
                    Divider()
                    Toggle("Disponibilă pentru ținute", isOn: Binding(
                        get: { garment.isAvailable },
                        set: { available in change { $0.unavailable = available ? nil : true } }
                    ))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("garment-available")
                }
            }
            SmartImportCard {
                DisclosureGroup(isExpanded: $advanced) {
                    advancedFields
                        .padding(.top, 8)
                } label: {
                    Text("Alte detalii").font(WearStyle.editorialTitle)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("garment-extra-attributes")
                }
            }
        }
        .foregroundStyle(WearStyle.editorialInk)
    }

    @ViewBuilder private var category: some View {
        let title = localized("Categorie", "Category")
        let current = garment.category
        let alternatives = draft.categoryAlternatives
        if let taxonomy = CanonicalGarmentTaxonomy.shared {
            let value = current == .unknown ? localized("Alege", "Choose")
                : GarmentOntologyUI.garmentCategoryLabel(garment, english: english)
            VStack(alignment: .leading, spacing: 0) {
                NavigationLink {
                    GarmentFamilyPicker(title: title, selectedID: garment.resolvedOntology?.familyID,
                                        preferredCategories: alternatives) { family in
                        guard let family else { return }
                        change { _ = $0.setCanonicalFamily(family.id, registry: taxonomy) }
                    }
                } label: {
                    SmartAttributeRow(title: title, value: value)
                }
                .accessibilityLabel(title)
                .accessibilityValue(value)
                .accessibilityIdentifier(importing ? "import-item-category" : "garment-category")
                sourceLabel(for: .category)
            }
        } else {
            let categories = GarmentCategory.importCategories
            let ranked = alternatives + categories.filter { !alternatives.contains($0) }
            let choices = ranked.contains(current) ? ranked : [current] + ranked
            VStack(alignment: .leading, spacing: 0) {
                fieldPicker(.category, selection: garmentValue(\.category), choices: choices.map { ($0, GarmentOntologyUI.categoryLabel($0, english: english)) },
                            id: importing ? "import-item-category" : "garment-category", proposed: Set(alternatives))
                sourceLabel(for: .category)
            }
        }
    }

    @ViewBuilder private var subtype: some View {
        let allowed = FashionSubtype.importOptions(for: garment.category)
        if !allowed.isEmpty {
            let alternatives = draft.subtypeAlternatives
            let ranked = alternatives + allowed.filter { !alternatives.contains($0) }
            let legacy = garment.fashionAttributes?.subtype.flatMap { ranked.contains($0) ? nil : [$0] } ?? []
            let choices = legacy + ranked
            fieldPicker(.subtype, selection: detailValue(\.subtype),
                        choices: [(nil, "Necunoscut")] + choices.map { (Optional($0), $0.definition.title) },
                        proposed: Set(alternatives.map(Optional.some)))
            sourceLabel(for: .subtype)
        }
    }

    @ViewBuilder private var ontologyTypePicker: some View {
        if let taxonomy = CanonicalGarmentTaxonomy.shared, garment.category != .unknown {
            let family = garment.resolvedOntology?.familyID
            let options = family.map(taxonomy.types(inFamily:)) ?? taxonomy.types(for: garment.category)
            if !options.isEmpty {
                let rankedSubtypes = Set(draft.subtypeAlternatives)
                let localIDs = options.filter { $0.legacySubtype.map { rankedSubtypes.contains($0) } ?? false }.map(\.id)
                let suggested = Set(localIDs + draft.taxonomySuggestedTypeIDs)
                let value = canonicalType.map { english ? $0.labels.en : $0.labels.ro } ?? localized("Opțional", "Optional")
                let title = family == nil ? localized("Tip detaliat", "Detailed type") : localized("Tipul piesei", "Garment type")
                Button {
                    choosingCanonicalType = true
                } label: {
                    SmartAttributeRow(title: title, value: value)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityValue(value)
                .accessibilityIdentifier(family == nil ? "garment-ontology-type" : "garment-subtype")
                .sheet(isPresented: $choosingCanonicalType) {
                    NavigationStack {
                        GarmentOntologyPicker(
                            title: title, types: options,
                            familyTitle: { GarmentOntologyUI.familyLabel($0, english: english) },
                            selectedID: canonicalType?.id, suggestionIDs: suggested,
                            clearLabel: localized("Folosește tipul de bază", "Use basic type")
                        ) { choice in
                            change { item in
                                guard (item.ontology?.version ?? 2) == 2,
                                      choice.map({ selected in
                                          family.map { selected.familyID == $0 }
                                              ?? taxonomy.isCompatible(selected, category: item.category)
                                      }) != false else { return }
                                if let choice {
                                    _ = item.setCanonicalType(choice.id, registry: taxonomy)
                                } else if var details = item.ontology {
                                    details.typeID = nil
                                    details.typeSource = nil
                                    details.setMemberIDs = []
                                    if family != nil { item.setAttribute(.subtype, value: nil) }
                                    item.ontology = details.hasContent ? details : nil
                                }
                            }
                        }
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button(localized("Închide", "Close")) { choosingCanonicalType = false }
                            }
                        }
                    }
                }
            }
        }
    }

    private var colors: some View {
        VStack(alignment: .leading, spacing: 0) {
            fieldPicker(.color, selection: garmentValue(\.color),
                        choices: GarmentColor.allCases.map { ($0, $0 == .other ? "Necunoscută / altă culoare" : $0.title) })
            sourceLabel(for: .color)
            let secondary = detailValue(\.secondaryColors)
            NavigationLink {
                GarmentMultiSelection(title: GarmentAttribute.secondaryColors.title,
                                      choices: GarmentColor.allCases.filter { $0 != .other && $0 != garment.color }.map { ($0, $0.title) },
                                      selected: secondary)
            } label: {
                SmartAttributeRow(title: GarmentAttribute.secondaryColors.title,
                                  value: secondary.wrappedValue?.map(\.title).sorted().joined(separator: ", ") ?? "Adaugă",
                                  colors: GarmentColor.allCases.filter { secondary.wrappedValue?.contains($0) == true })
            }
            .accessibilityIdentifier("garment-secondaryColors")
            sourceLabel(for: .secondaryColors)
            GarmentOntologyColorLink(draft: $draft)
        }
    }

    private var styles: some View {
        let selected = detailValue(\.styles)
        return VStack(alignment: .leading, spacing: 0) {
            NavigationLink {
                GarmentMultiSelection(title: GarmentAttribute.styles.title,
                                      choices: FashionStyle.allCases.map { ($0, $0.title) },
                                      selected: selected)
            } label: {
                SmartAttributeRow(title: GarmentAttribute.styles.title,
                                  value: selected.wrappedValue?.map(\.title).sorted().joined(separator: ", ") ?? "Alege")
            }
            .accessibilityIdentifier("garment-styles")
            sourceLabel(for: .styles)
            fieldPicker(.style, selection: garmentValue(\.style), choices: GarmentStyle.allCases.map { ($0, $0.title) })
        }
    }

    @ViewBuilder private var advancedFields: some View {
        fieldPicker(.pattern, selection: detailValue(\.pattern),
                    choices: [(nil, "Necunoscut")] + FashionPattern.allCases.map { (Optional($0), $0.title) })
        sourceLabel(for: .pattern)
        fieldPicker(.formality, selection: detailValue(\.formality),
                    choices: [(nil, "Automat")] + FashionFormalityHint.allCases.map { (Optional($0), $0.title) })
        sourceLabel(for: .formality)
        fieldPicker(.silhouette, selection: detailValue(\.silhouette),
                    choices: [(nil, "Necunoscută")] + FashionSilhouette.allCases.map { (Optional($0), $0.title) })
        textField(.fit, key: \.fit)
        textField(.material, key: \.material)
        fieldPicker(.warmth, selection: detailValue(\.warmth),
                    choices: [(nil, "Automat"), (0, "Foarte ușoară"), (1, "Ușoară"), (2, "Medie"), (3, "Groasă")])
        sourceLabel(for: .warmth)
        fieldPicker(.rainSuitable, selection: detailValue(\.rainSuitable),
                    choices: [(nil, "Necunoscut"), (true, "Da"), (false, "Nu")])
        if !importing {
            Picker("Piesă de accent", selection: detailValue(\.statementPiece)) {
                Text("Nespecificat").tag(nil as Bool?)
                Text("Da").tag(Optional(true))
                Text("Nu").tag(Optional(false))
            }
            .accessibilityIdentifier("garment-statement-piece")
        }
        if !importing && garment.fashionRole == .accessory {
            Picker("Accesoriu esențial", selection: detailValue(\.accessoryEssential)) {
                Text("Nespecificat").tag(nil as Bool?)
                Text("Da").tag(Optional(true))
                Text("Nu").tag(Optional(false))
            }
            .accessibilityIdentifier("garment-essential-accessory")
        }
        if !importing && garment.fashionRole == .footwear {
            Picker("Comodă la mers lung", selection: detailValue(\.walkingComfort)) {
                Text("Necunoscut").tag(nil as Bool?)
                Text("Da").tag(Optional(true))
                Text("Nu").tag(Optional(false))
            }
            .accessibilityIdentifier("garment-walking-comfort")
        }
        fieldPicker(.length, selection: detailValue(\.length),
                    choices: [(nil, "Necunoscută")] + FashionLength.allCases.map { (Optional($0), $0.title) })
        fieldPicker(.texture, selection: detailValue(\.texture),
                    choices: [(nil, "Necunoscută")] + FashionTexture.allCases.map { (Optional($0), $0.title) })
        textField(.size, key: \.size)
        if let taxonomy = CanonicalGarmentTaxonomy.shared, let identity = canonicalType?.id {
            GarmentOntologyAttributesView(
                attributes: taxonomy.applicableAttributes(for: identity),
                value: { self.draft.garment.resolvedOntology?.attributes[$0] ?? self.draft.suggestedAttribute($0) },
                update: { key, evidence in
                    self.change { item in
                        guard (item.ontology?.version ?? 2) == 2 else { return }
                        var detail = item.ontology ?? GarmentOntologyMetadata()
                        detail.attributes[key] = evidence
                        item.ontology = detail.hasContent ? detail : nil
                    }
                }
            )
        }
    }

    private func fieldPicker<Value: Hashable>(
        _ field: GarmentAttribute, selection: Binding<Value>, choices: [(Value, String)], id: String? = nil,
        proposed: Set<Value> = []
    ) -> some View {
        let selected = selection.wrappedValue
        let label = choices.first(where: { $0.0 == selected })?.1 ?? "Alege"
        let swatches = (selected as? GarmentColor).map { $0 == .other ? [] : [$0] } ?? []
        let opensList = typeSize.isAccessibilitySize || field == .category || field == .subtype
        let row = SmartAttributeRow(title: field.title, value: label, colors: swatches,
                                    icon: opensList ? "chevron.right" : "chevron.up.chevron.down")
        return Group {
            if opensList {
                NavigationLink {
                    WearSingleSelection(title: field.title, choices: choices, selected: selection, proposed: proposed)
                } label: {
                    row
                }
            } else {
                Menu {
                    ForEach(choices, id: \.0) { choice in
                        Button {
                            selection.wrappedValue = choice.0
                        } label: {
                            if selected == choice.0 {
                                Label(choice.1, systemImage: "checkmark")
                            } else if proposed.contains(choice.0) {
                                Label(choice.1, systemImage: "viewfinder")
                            } else {
                                Text(choice.1)
                            }
                        }
                    }
                } label: {
                    row
                }
            }
        }
        .accessibilityLabel(field.title)
        .accessibilityValue(label)
        .accessibilityIdentifier(id ?? "garment-\(field.rawValue)")
    }

    private func textField(_ field: GarmentAttribute, key: WritableKeyPath<FashionAttributes, String?>) -> some View {
        let value = detailValue(key)
        return TextField(field.title, text: Binding {
            value.wrappedValue ?? ""
        } set: { value.wrappedValue = $0.isEmpty ? nil : $0 })
        .submitLabel(.done)
        .frame(minHeight: 44)
        .accessibilityIdentifier("garment-\(field.rawValue)")
    }

    @ViewBuilder private func sourceLabel(for field: GarmentAttribute) -> some View {
        if let source = garment.attributeProvenance?[field]?.source {
            let estimated = field == .color && source == .colorAnalysis && draft.assessment?.paletteEstimated == true
            let inferred = (field == .styles || field == .formality) && source == .visionModel
            Text(estimated || inferred ? "Estimat din fotografie" : source.label)
                .font(.caption)
                .foregroundStyle(WearStyle.editorialSecondary)
        }
    }

    private func change(_ update: (inout Garment) -> Void) {
        var changed = garment
        update(&changed)
        draft.edit(changed)
    }

    private func garmentValue<Value>(_ key: WritableKeyPath<Garment, Value>) -> Binding<Value> {
        Binding { garment[keyPath: key] } set: { value in
            change { garment in
                garment[keyPath: key] = value
                if key == \Garment.category,
                   let id = garment.ontology?.typeID,
                   let taxonomy = CanonicalGarmentTaxonomy.shared,
                   let type = taxonomy.type(id: id),
                   !taxonomy.isCompatible(type, category: garment.category) {
                    garment.ontology?.typeID = nil
                    garment.ontology?.typeSource = nil
                }
                if key == \Garment.color, let selected = value as? GarmentColor {
                    if garment.fashionAttributes?.secondaryColors?.contains(selected) == true {
                        garment.fashionAttributes?.secondaryColors?.remove(selected)
                    }
                    // A coarse manual edit must not leave the old detailed shade displayed as current.
                    if let id = garment.ontology?.colors?.primary?.familyID,
                       CanonicalGarmentTaxonomy.shared?.legacyColor(for: id) != selected {
                        garment.ontology?.colors?.primary = nil
                    }
                }
            }
        }
    }

    private func detailValue<Value>(_ key: WritableKeyPath<FashionAttributes, Value>) -> Binding<Value> {
        Binding { (garment.fashionAttributes ?? FashionAttributes())[keyPath: key] } set: { value in
            change { garment in
                var attributes = garment.fashionAttributes ?? FashionAttributes()
                attributes[keyPath: key] = value
                if key == \FashionAttributes.subtype,
                   let id = garment.ontology?.typeID,
                   let type = CanonicalGarmentTaxonomy.shared?.type(id: id),
                   attributes.subtype != type.legacySubtype {
                    garment.ontology?.typeID = nil
                    garment.ontology?.typeSource = nil
                }
                garment.fashionAttributes = attributes == FashionAttributes() ? nil : attributes
            }
        }
    }
}

struct SmartImportCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(WearStyle.editorialSurface, in: RoundedRectangle(cornerRadius: 24))
            .overlay {
                RoundedRectangle(cornerRadius: 24).strokeBorder(WearStyle.editorialBorder).allowsHitTesting(false)
            }
    }
}

struct SmartAttributeRow: View {
    let title: String
    let value: String
    var colors: [GarmentColor] = []
    var icon = "chevron.right"

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                Text(title)
                Spacer(minLength: 4)
                trailing
            }
            .fixedSize(horizontal: true, vertical: false)
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                trailing
            }
        }
        .foregroundStyle(WearStyle.editorialInk)
        // Leave a small margin above the 44pt accessibility minimum.
        // Fractional screen coordinates can round a nominal 44pt frame down.
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var trailing: some View {
        HStack(spacing: 5) {
            ForEach(colors) { color in
                Circle().fill(color.swatch).overlay { Circle().strokeBorder(WearStyle.editorialBorder, lineWidth: 1) }
                    .frame(width: 14, height: 14)
                    .accessibilityHidden(true)
            }
            Text(value).foregroundStyle(WearStyle.editorialAccent)
            Image(systemName: icon)
                .font(.caption.weight(.medium))
                .foregroundStyle(WearStyle.editorialAccent)
                .accessibilityHidden(true)
        }
    }
}

struct WearSingleSelection<Value: Hashable>: View {
    let title: String
    let choices: [(Value, String)]
    @Binding var selected: Value
    let proposed: Set<Value>
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            SmartImportCard {
                ForEach(choices, id: \.0) { value, label in
                    Button {
                        selected = value
                        dismiss()
                    } label: {
                        HStack {
                            Text(label).foregroundStyle(WearStyle.editorialInk)
                            Spacer(minLength: 4)
                            if selected == value {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(WearStyle.editorialAccent)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected == value ? .isSelected : [])
                    .accessibilityHint(proposed.contains(value) ? "Sugestie din fotografie" : "")
                }
            }
            .padding(WearStyle.gutter)
        }
        .background(WearStyle.editorialCanvas)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct GarmentMultiSelection<Value: Hashable>: View {
    let title: String
    let choices: [(Value, String)]
    @Binding var selected: Set<Value>?

    var body: some View {
        ScrollView {
            SmartImportCard {
                ForEach(choices, id: \.0) { choice in
                    let current = selected?.contains(choice.0) == true
                    Button {
                        var values = selected ?? []
                        if current { values.remove(choice.0) } else { values.insert(choice.0) }
                        selected = values.isEmpty ? nil : values
                    } label: {
                        HStack {
                            if let color = choice.0 as? GarmentColor {
                                Circle().fill(color.swatch).overlay { Circle().strokeBorder(WearStyle.editorialBorder, lineWidth: 1) }
                                    .frame(width: 20, height: 20).accessibilityHidden(true)
                            }
                            Text(choice.1).foregroundStyle(WearStyle.editorialInk)
                            Spacer()
                            Image(systemName: current ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(WearStyle.editorialAccent)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(current ? .isSelected : [])
                }
            }
            .padding(WearStyle.gutter)
        }
        .background(WearStyle.editorialCanvas)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private extension GarmentColor {
    var swatch: Color {
        switch self {
        case .black: .black
        case .white: .white
        case .gray: .gray
        case .beige: Color(red: 0.79, green: 0.69, blue: 0.53)
        case .navy: Color(red: 0.12, green: 0.20, blue: 0.36)
        case .brown: .brown
        case .blue: .blue
        case .green: .green
        case .red: .red
        case .pink: .pink
        case .yellow: Color(red: 224.0 / 255, green: 184.0 / 255, blue: 45.0 / 255)
        case .other: .clear
        }
    }
}

struct GarmentSuggestionComparison: View {
    @Binding var draft: GarmentAttributeDraft
    var excluding: Set<GarmentAttribute> = []

    var body: some View {
        let changes = GarmentAttribute.allCases.filter {
            guard !excluding.contains($0), let proposal = draft.suggestions[$0] else { return false }
            return draft.garment.attributeValue($0) != proposal.value
        }
        SmartImportCard {
            Text("Sugestii din fotografie")
                .font(WearStyle.editorialTitle)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("garment-suggestion-comparison")
            if changes.isEmpty {
                Text("Nu sunt detalii noi de adăugat.").font(.subheadline).foregroundStyle(WearStyle.editorialSecondary)
            }
            ForEach(changes) { field in
                if let proposal = draft.suggestions[field] {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(field.title).font(.subheadline.weight(.semibold))
                        Text("Acum: \(label(field, draft.garment.attributeValue(field)))")
                        Text("Sugestie: \(label(field, proposal.value)) · \(proposal.source.label)")
                        Button("Folosește sugestia") { draft.useSuggestion(field) }
                            .frame(minHeight: 44)
                            .accessibilityLabel("Folosește sugestia pentru \(field.title.lowercased())")
                            .accessibilityIdentifier("garment-use-suggestion-\(field.rawValue)")
                    }
                    .font(.subheadline)
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func label(_ field: GarmentAttribute, _ raw: String?) -> String {
        guard let raw else { return "Necunoscut" }
        switch field {
        case .category: return GarmentCategory(rawValue: raw)?.title ?? raw
        case .subtype: return FashionSubtype(rawValue: raw)?.definition.title ?? raw
        case .color: return GarmentColor(rawValue: raw)?.title ?? raw
        case .secondaryColors: return raw.split(separator: ",").compactMap { GarmentColor(rawValue: String($0))?.title }.joined(separator: ", ")
        case .seasons: return WearSeason.label(for: Set(raw.split(separator: ",").compactMap { WearSeason(rawValue: String($0)) }))
        case .pattern: return FashionPattern(rawValue: raw)?.title ?? raw
        case .styles: return raw.split(separator: ",").compactMap { FashionStyle(rawValue: String($0))?.title }.joined(separator: ", ")
        case .formality: return FashionFormalityHint(rawValue: raw)?.title ?? raw
        case .warmth: return ["0": "Foarte ușoară", "1": "Ușoară", "2": "Medie", "3": "Groasă"][raw] ?? raw
        default: return raw
        }
    }
}
