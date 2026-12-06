import SwiftUI

struct GarmentSeasonLink: View {
    let title: String
    let suggested: Set<WearSeason>
    @Binding var seasons: Set<WearSeason>?

    var body: some View {
        NavigationLink {
            SeasonSelectionView(suggested: suggested, seasons: $seasons)
        } label: {
            LabeledContent(title, value: WearSeason.label(for: seasons ?? suggested))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("garment-seasons")
    }
}

private struct SeasonSelectionView: View {
    let suggested: Set<WearSeason>
    @Binding var seasons: Set<WearSeason>?

    var body: some View {
        List {
            Section {
                choice("Automat", selected: seasons == nil, id: "season-automatic") { seasons = nil }
                choice("Tot anul", selected: seasons == WearSeason.all, id: "season-all") { seasons = WearSeason.all }
            } footer: {
                Text("Sugestie din categorie și denumire · \(WearSeason.label(for: suggested))")
            }
            Section {
                ForEach(WearSeason.allCases) { season in
                    choice(season.title, selected: seasons?.contains(season) == true, id: "season-\(season.rawValue)") {
                        var selected = seasons ?? []
                        if selected.remove(season) == nil { selected.insert(season) }
                        seasons = selected.isEmpty ? nil : selected
                    }
                }
            } header: {
                Text("Alege una sau mai multe")
            }
        }
        .scrollContentBackground(.hidden)
        .background(WearStyle.canvas)
        .navigationTitle("Sezoane")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choice(_ label: String, selected: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label)
                    .foregroundStyle(WearStyle.ink)
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? WearStyle.accent : WearStyle.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

struct FashionAttributeEditor: View {
    @Binding var garment: Garment

    var body: some View {
        Form {
            Section("Piesă") {
                let subtypes = FashionSubtype.options(for: garment.category)
                if !subtypes.isEmpty {
                    Picker("Tip", selection: binding(\.subtype)) {
                        Text("Automat").tag(FashionSubtype?.none)
                        ForEach(subtypes) { Text($0.definition.title).tag(Optional($0)) }
                    }
                }
                Picker("Model", selection: binding(\.pattern)) {
                    Text("Necunoscut").tag(FashionPattern?.none)
                    ForEach(FashionPattern.allCases) { Text($0.title).tag(Optional($0)) }
                }
                Picker("Grosime", selection: binding(\.warmth)) {
                    Text("Automat").tag(Int?.none)
                    Text("Foarte ușoară").tag(Optional(0))
                    Text("Ușoară").tag(Optional(1))
                    Text("Medie").tag(Optional(2))
                    Text("Groasă").tag(Optional(3))
                }
                Picker("Grad de eleganță", selection: binding(\.formality)) {
                    Text("Automat").tag(FashionFormalityHint?.none)
                    ForEach(FashionFormalityHint.allCases) { Text($0.title).tag(Optional($0)) }
                }
                Picker("Potrivită pentru ploaie", selection: binding(\.rainSuitable)) {
                    Text("Necunoscut").tag(Bool?.none)
                    Text("Da").tag(Optional(true))
                    Text("Nu").tag(Optional(false))
                }
            }
            Section("Stiluri") {
                ForEach(FashionStyle.allCases) { style in
                    Toggle(style.title, isOn: Binding {
                        garment.fashionAttributes?.styles?.contains(style) == true
                    } set: { enabled in
                        let accessor = binding(\.styles)
                        var selected = accessor.wrappedValue ?? []
                        if enabled { selected.insert(style) } else { selected.remove(style) }
                        accessor.wrappedValue = selected.isEmpty ? nil : selected
                    })
                }
            }
            Section("Detalii opționale") {
                TextField("Material", text: text(\.material))
                TextField("Croială", text: text(\.fit))
                Picker("Silueta piesei", selection: binding(\.silhouette)) {
                    Text("Necunoscută").tag(FashionSilhouette?.none)
                    ForEach(FashionSilhouette.allCases) { Text($0.title).tag(Optional($0)) }
                }
                Picker("Lungime", selection: binding(\.length)) {
                    Text("Necunoscută").tag(FashionLength?.none)
                    ForEach(FashionLength.allCases) { Text($0.title).tag(Optional($0)) }
                }
                Picker("Textură", selection: binding(\.texture)) {
                    Text("Necunoscută").tag(FashionTexture?.none)
                    ForEach(FashionTexture.allCases) { Text($0.title).tag(Optional($0)) }
                }
                TextField("Mărime", text: text(\.size))
            }
        }
        .scrollContentBackground(.hidden)
        .background(WearStyle.canvas)
        .navigationTitle("Atribute pentru sugestii")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func binding<Value>(_ key: WritableKeyPath<FashionAttributes, Value>) -> Binding<Value> {
        Binding {
            (garment.fashionAttributes ?? FashionAttributes())[keyPath: key]
        } set: { value in
            var attributes = garment.fashionAttributes ?? FashionAttributes()
            attributes[keyPath: key] = value
            garment.fashionAttributes = attributes == FashionAttributes() ? nil : attributes
        }
    }

    private func text(_ key: WritableKeyPath<FashionAttributes, String?>) -> Binding<String> {
        let value = binding(key)
        return Binding {
            value.wrappedValue ?? ""
        } set: {
            value.wrappedValue = $0.isEmpty ? nil : $0
        }
    }
}

struct FashionConditionsForm: View {
    @Binding var conditions: FashionConditions
    let day: CalendarDay

    private enum SeasonSelection: Hashable {
        case date, all, fixed(WearSeason)
    }

    private var season: Binding<SeasonSelection> {
        Binding {
            if conditions.allSeasons { return .all }
            return conditions.seasonOverride.map(SeasonSelection.fixed) ?? .date
        } set: { value in
            conditions.allSeasons = value == .all
            if case .fixed(let season) = value {
                conditions.seasonOverride = season
            } else {
                conditions.seasonOverride = nil
            }
            if value == .all { conditions.strictSeason = nil }
        }
    }

    private var strictSeason: Binding<Bool> {
        Binding { conditions.strictSeason == true } set: { conditions.strictSeason = $0 ? true : nil }
    }

    private var exactTemperature: Binding<Bool> {
        Binding { conditions.temperatureCelsius != nil } set: { enabled in
            conditions.temperatureCelsius = enabled ? Int(conditions.currentTemperature ?? 20) : nil
        }
    }

    private var warmth: Binding<FashionWarmthPreference> {
        Binding { conditions.warmthPreference ?? .standard } set: { conditions.warmthPreference = $0 == .standard ? nil : $0 }
    }

    var body: some View {
        Section {
            Picker("Anotimp", selection: season) {
                Text("După dată (\(day.season.title.lowercased()))").tag(SeasonSelection.date)
                ForEach(WearSeason.allCases) { Text($0.title).tag(SeasonSelection.fixed($0)) }
                Text("Toate sezoanele").tag(SeasonSelection.all)
            }
            .accessibilityIdentifier("fashion-context-season")
            if !conditions.allSeasons {
                Toggle("Doar piese de sezon", isOn: strictSeason)
                    .accessibilityIdentifier("fashion-context-strict-season")
            }
            Toggle("Introdu temperatura în grade", isOn: exactTemperature)
            if let temperature = conditions.temperatureCelsius {
                Stepper("\(temperature) °C", value: Binding {
                    conditions.temperatureCelsius ?? temperature
                } set: {
                    conditions.temperatureCelsius = $0
                }, in: -55...60)
                .accessibilityIdentifier("fashion-context-temperature")
            } else {
                Picker("Cum e afară", selection: $conditions.temperature) {
                    Text("Nespecificat").tag(FashionTemperature?.none)
                    ForEach(FashionTemperature.allCases) { Text($0.title).tag(Optional($0)) }
                }
            }
            Picker("Confort termic", selection: warmth) {
                ForEach(FashionWarmthPreference.allCases) { Text($0.title).tag($0) }
            }
            Picker("Unde mergi", selection: $conditions.exposure) {
                ForEach(FashionExposure.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Ploaie", isOn: $conditions.rain)
        } footer: {
            Text("Aplicația folosește condițiile alese aici.")
        }
        Section {
            Picker("Cod vestimentar", selection: $conditions.dressCode) {
                Text("După ocazie").tag(FashionDressCode?.none)
                ForEach(FashionDressCode.allCases) { Text($0.title).tag(Optional($0)) }
            }
            if conditions.dressCode != nil {
                Toggle("Aplică strict", isOn: $conditions.strictDressCode)
            }
        }
    }
}

struct FashionConditionsSheet: View {
    let day: CalendarDay
    let onApply: (FashionConditions) -> Void
    @State var conditions: FashionConditions
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form { FashionConditionsForm(conditions: $conditions, day: day) }
                .scrollContentBackground(.hidden)
                .background(WearStyle.canvas)
                .navigationTitle("Condiții pentru ținută")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Închide") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Aplică") {
                            onApply(conditions)
                            dismiss()
                        }
                        .accessibilityIdentifier("fashion-apply-context")
                    }
                }
        }
    }
}

struct FashionLookRow: View {
    let candidate: OutfitCandidate
    let wardrobe: [Garment]
    var previewID: UUID?
    var previewImage: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                photoLine
                ScrollView(.horizontal) { photoLine }.scrollIndicators(.hidden)
            }
            Text(candidate.outfit.garments(in: wardrobe).map(\.title).joined(separator: " · "))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(WearStyle.ink)
            ForEach(candidate.reasons.prefix(2).map(\.title), id: \.self) { reason in
                Text(reason).font(.footnote).foregroundStyle(WearStyle.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private var photoLine: some View {
        HStack(spacing: 6) {
            ForEach(candidate.outfit.garments(in: wardrobe)) { garment in
                Group {
                    if garment.id == previewID, let previewImage {
                        Image(uiImage: previewImage).resizable().scaledToFit()
                    } else {
                        GarmentPhoto(garment: garment)
                    }
                }
                .frame(width: 44, height: 54)
                .background(WearStyle.photo)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            }
        }
    }
}
