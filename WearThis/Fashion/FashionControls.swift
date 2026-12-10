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
            Picker("Direcție stilistică", selection: $conditions.styleDirection) {
                Text("Automat").tag(nil as FashionStyle?)
                ForEach(FashionStyle.allCases) { Text($0.title).tag(Optional($0)) }
            }
            .accessibilityIdentifier("fashion-context-style-direction")
            DisclosureGroup("Activitate și preferințe") {
                Picker("Activitate", selection: $conditions.activity) {
                    Text("Nespecificată").tag(nil as FashionActivity?)
                    ForEach(FashionActivity.allCases) { Text($0.title).tag(Optional($0)) }
                }
                .accessibilityIdentifier("fashion-context-activity")
                Picker("Ce vrei să evidențiezi", selection: $conditions.stylingGoal) {
                    Text("Automat").tag(nil as FashionStylingGoal?)
                    ForEach(FashionStylingGoal.allCases) { Text($0.title).tag(Optional($0)) }
                }
                .accessibilityIdentifier("fashion-context-goal")
                Picker("Piese de bază acoperitoare", selection: $conditions.asksForMoreCoverage) {
                    Text("Automat").tag(nil as Bool?)
                    Text("Prefer acoperire mai mare").tag(Optional(true))
                }
                Picker("Volume ample", selection: $conditions.wantsOversizedVolume) {
                    Text("Automat").tag(nil as Bool?)
                    Text("Prefer volume ample").tag(Optional(true))
                    Text("Prefer echilibru").tag(Optional(false))
                }
                Picker("Strat suplimentar", selection: $conditions.wantsAdditionalLayer) {
                    Text("Automat").tag(nil as Bool?)
                    Text("Prefer un strat").tag(Optional(true))
                    Text("Prefer fără").tag(Optional(false))
                }
            }
            Text("Direcția este o preferință pentru această ținută, nu o regulă strictă.")
                .font(.footnote).foregroundStyle(WearStyle.secondary)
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
