import SwiftUI

struct PackingView: View {
    var capsule = false
    @Environment(WardrobeStore.self) private var store
    @Environment(OfficeReminders.self) private var reminders
    @Environment(PersonalCollectionsStore.self) private var collections
    @State private var start = CalendarDay.today.date
    @State private var dayCount = 3
    @State private var maxItems = 10
    @State private var topUses = 2
    @State private var bottomUses = 3
    @State private var shoeUses: Int?
    @State private var destination = ""
    @State private var laundryAfterDays: Int?
    @State private var mustPack: Set<UUID> = []
    @State private var lockedByDay: [CalendarDay: Set<UUID>] = [:]
    @State private var occasions: [CalendarDay: Occasion] = [:]
    @State private var conditions = FashionConditions()
    @State private var dayConditions: [CalendarDay: FashionConditions] = [:]
    @State private var options = false
    @State private var confirmation = false
    @State private var reviewing = false
    @State private var editing: CalendarDay?
    @State private var work: Task<Void, Never>?
    @State private var result: PackingPlan?
    @State private var outcome: [PackingCalendarOutcome] = []
    @State private var savingCapsule = false
    @State private var capsuleMessage: String?

    private var title: String { capsule ? "Garderobă capsulă" : "Bagaj de călătorie" }
    private var defaultOccasion: Occasion { capsule ? .office : .vacation }

    private var days: [CalendarDay] { (0..<dayCount).map { CalendarDay(start).adding($0) } }

    private var request: PackingRequest {
        let contexts = days.map { day in
            RecommendationContext(day: day, occasion: occasions[day] ?? defaultOccasion, conditions: dayConditions[day] ?? conditions)
        }
        var limits: [FashionRole: Int] = [.top: topUses, .onePiece: topUses, .bottom: bottomUses]
        if let shoeUses { limits[.footwear] = shoeUses }
        let label = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        return PackingRequest(days: contexts, maxItems: maxItems, maxUses: limits, mustPack: mustPack,
                              lockedByDay: lockedByDay.filter { days.contains($0.key) },
                              destination: label.isEmpty ? nil : label, laundryAfterDays: laundryAfterDays)
    }

    var body: some View {
        Form {
            Section {
                WearHeader(title: title, detail: "Mai puține piese. Mai multe ținute.",
                           eyebrow: capsule ? "Colecțiile tale" : "Smart Packing")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { tripSummary }
                    VStack(alignment: .leading, spacing: 12) { tripSummary }
                }
            }
            .listRowBackground(WearStyle.canvas)
            Section(capsule ? "Selecția ta" : "Călătorie") {
                TextField(capsule ? "Denumirea colecției" : "Destinație (opțional)", text: $destination)
                    .accessibilityIdentifier("packing-destination")
                DatePicker("Prima zi", selection: $start, in: CalendarDay.today.date..., displayedComponents: .date)
                Stepper("\(dayCount) zile", value: $dayCount, in: 1...14)
                Stepper("Maximum \(maxItems) piese", value: $maxItems, in: 3...30)
                Button(capsule ? "Condiții pentru capsulă" : "Condiții pentru călătorie", systemImage: "slider.horizontal.3") { options = true }
                    .frame(minHeight: 44)
                NavigationLink {
                    PackingItemSelection(title: "Piese obligatorii", selected: $mustPack)
                } label: {
                    LabeledContent("Piese obligatorii", value: mustPack.count.formatted()).frame(minHeight: 44)
                }
                DisclosureGroup("Limite de reutilizare") {
                    Stepper("Topuri și rochii · \(topUses)", value: $topUses, in: 1...14)
                    Stepper("Pantaloni și fuste · \(bottomUses)", value: $bottomUses, in: 1...14)
                    Picker("Încălțăminte", selection: $shoeUses) {
                        Text("În toate zilele").tag(Int?.none)
                        ForEach(1...14, id: \.self) { Text("\($0) zile").tag(Optional($0)) }
                    }
                    Picker("Spăl hainele", selection: $laundryAfterDays) {
                        Text("Fără spălare").tag(Int?.none)
                        ForEach(1...13, id: \.self) { Text("La fiecare \($0) zile").tag(Optional($0)) }
                    }
                }
            }
            Section("Zile") {
                ForEach(days) { day in
                    Button {
                        editing = day
                    } label: {
                        LabeledContent(day.label.capitalizedFirst, value: (occasions[day] ?? defaultOccasion).title)
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("packing-day-\(day.id)")
                }
            }
            Section {
                Button(capsule ? "Construiește capsula" : "Pregătește bagajul", systemImage: "sparkles", action: generate)
                    .buttonStyle(WearButton())
                    .disabled(work != nil)
                    .accessibilityIdentifier("packing-generate")
                if work != nil { ProgressView("Combinăm piesele pentru zilele alese…") }
            }
            if let result { report(result) }
        }
        .scrollContentBackground(.hidden)
        .background(WearStyle.canvas)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: request) { _, _ in invalidate() }
        .onChange(of: store.garments) { _, _ in invalidate() }
        .onDisappear {
            work?.cancel()
            work = nil
        }
        .sheet(isPresented: $options) {
            FashionConditionsSheet(day: CalendarDay(start), onApply: { conditions = $0 }, conditions: conditions)
        }
        .sheet(item: $editing) { day in
            PackingDayEditor(day: day, defaultConditions: conditions, occasion: value($occasions, day, default: defaultOccasion),
                             selected: value($lockedByDay, day, default: []), conditions: Binding {
                dayConditions[day]
            } set: { dayConditions[day] = $0 })
        }
        .sheet(isPresented: $reviewing) {
            let looks = result?.plannedLooks(for: request) ?? []
            NavigationStack {
                List {
                    ForEach(outcome.isEmpty ? store.reviewPackingDates(looks) : outcome) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.day.label.capitalizedFirst).font(.subheadline.weight(.semibold))
                            Text(row.state.title).font(.footnote).foregroundStyle(WearStyle.secondary)
                        }
                        .accessibilityIdentifier("packing-calendar-\(row.day.id)")
                    }
                }
                .scrollContentBackground(.hidden)
                .background(WearStyle.canvas)
                .navigationTitle("Adaugă în calendar")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Închide") { reviewing = false } }
                    if store.reviewPackingDates(looks).contains(where: { $0.state == .ready }) {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(outcome.contains(where: { $0.state == .failed }) ? "Reîncearcă" : "Confirmă") { confirmation = true }
                                .accessibilityIdentifier("packing-calendar-confirm")
                        }
                    }
                }
                .confirmationDialog("Adaugi ținutele în zilele libere?", isPresented: $confirmation, titleVisibility: .visible) {
                    Button("Adaugă în zilele libere") {
                        outcome = store.savePackingDates(looks)
                        reminders.update(plan: store.plan, wardrobe: store.garments, schedule: store.schedule)
                    }
                }
            }
        }
    }

    @ViewBuilder private var tripSummary: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(dayCount.formatted()).font(WearStyle.display).foregroundStyle(WearStyle.ink)
            Text(capsule ? "Zile planificate" : "Zile de călătorie").font(.footnote).foregroundStyle(WearStyle.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WearStyle.muted, in: RoundedRectangle(cornerRadius: 20))
        VStack(alignment: .leading, spacing: 4) {
            Text(maxItems.formatted()).font(WearStyle.display).foregroundStyle(WearStyle.ink)
            Text("Piese maximum").font(.footnote).foregroundStyle(WearStyle.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WearStyle.muted, in: RoundedRectangle(cornerRadius: 20))
    }

    @ViewBuilder private func report(_ plan: PackingPlan) -> some View {
        Section(request.destination.map { "Ținute pentru \($0)" } ?? (capsule ? "Ținute din capsulă" : "Ținute pentru călătorie")) {
            VStack(alignment: .leading, spacing: 8) {
                WearEyebrow(text: "Planul tău")
                Text("\(plan.outfits.count) din \(days.count) zile acoperite")
                    .font(WearStyle.title)
                    .accessibilityIdentifier("packing-coverage")
                ProgressView(value: Double(plan.outfits.count), total: Double(max(1, days.count)))
                    .tint(WearStyle.editorialAccent)
                Text("\(plan.checklist.count) piese · limită \(maxItems)")
                    .font(.footnote).foregroundStyle(WearStyle.secondary)
            }
            .padding(.vertical, 8)
            if capsule && !plan.outfits.isEmpty {
                Button("Salvează selecția ca o colecție", systemImage: "folder.badge.plus") { savingCapsule = true }
                    .frame(minHeight: 44)
                    .confirmationDialog("Salvezi capsula în Dulap?", isPresented: $savingCapsule, titleVisibility: .visible) {
                        Button("Salvează colecția") {
                            let name = request.destination ?? "Capsulă de sezon"
                            do {
                                try collections.save(name: name, garmentIDs: plan.checklist)
                                capsuleMessage = "Colecția este disponibilă în Dulap."
                            } catch {
                                capsuleMessage = "Alege o denumire unică, de maximum 40 de caractere."
                            }
                        }
                        Button("Anulează", role: .cancel) {}
                    }
                if let capsuleMessage { Text(capsuleMessage).font(.footnote).foregroundStyle(WearStyle.secondary) }
            }
            ForEach(days) { day in
                VStack(alignment: .leading, spacing: 4) {
                    Text(day.label.capitalizedFirst).font(.subheadline.weight(.semibold))
                    if let candidate = plan.outfits[day] {
                        FashionLookRow(candidate: candidate, wardrobe: store.garments)
                        DisclosureGroup("Vezi ținuta") {
                            WearOutfitBoard(garments: candidate.outfit.garments(in: store.garments),
                                            occasion: candidate.outfit.occasion.title, layering: candidate.outfit.layering)
                        }
                        .accessibilityIdentifier("packing-outfit-board")
                    } else if let gap = plan.gaps[day] {
                        Text(gap.title).font(.footnote).foregroundStyle(WearStyle.secondary)
                    }
                    if let status = plan.statusByDay[day] {
                        Text(status.title).font(.caption).foregroundStyle(WearStyle.secondary)
                    }
                }
            }
        }
        if !plan.checklist.isEmpty {
            let groups = Dictionary(grouping: store.garments.filter { plan.checklist.contains($0.id) }, by: \.category)
            Section("Lista de bagaj · \(plan.checklist.count) piese") {
                ForEach(GarmentCategory.allCases.filter { groups[$0] != nil }) { category in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(category.title).font(.subheadline.weight(.semibold))
                        ForEach(groups[category, default: []]) { garment in Text(garment.title) }
                    }
                }
            }
        }
        if !plan.outfits.isEmpty {
            Section {
                Button("Verifică datele în calendar", systemImage: "calendar.badge.plus") {
                    outcome = []
                    reviewing = true
                }
                .buttonStyle(WearButton())
                .accessibilityIdentifier("packing-calendar-review")
            }
        }
    }

    private func value<Value>(_ dictionary: Binding<[CalendarDay: Value]>, _ day: CalendarDay, default fallback: Value) -> Binding<Value> {
        Binding { dictionary.wrappedValue[day] ?? fallback } set: { dictionary.wrappedValue[day] = $0 }
    }

    private func generate() {
        invalidate()
        let input = request
        let engine = store.recommender
        work = Task {
            let plan = await FashionPacking.recommend(input, with: engine)
            guard !Task.isCancelled, request == input, engine.revision == store.recommendationRevision else {
                if !Task.isCancelled { work = nil }
                return
            }
            result = plan
            work = nil
        }
    }

    private func invalidate() {
        work?.cancel()
        work = nil
        result = nil
        outcome = []
        capsuleMessage = nil
    }
}

private struct PackingDayEditor: View {
    @Environment(\.dismiss) private var dismiss
    let day: CalendarDay
    let defaultConditions: FashionConditions
    @Binding var occasion: Occasion
    @Binding var selected: Set<UUID>
    @Binding var conditions: FashionConditions?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Ocazie", selection: $occasion) {
                        ForEach(Occasion.allCases) { Text($0.title).tag($0) }
                    }
                    NavigationLink {
                        PackingItemSelection(title: "Piese pentru această zi", selected: $selected)
                    } label: {
                        LabeledContent("Piese păstrate", value: selected.count.formatted()).frame(minHeight: 44)
                    }
                    Toggle("Condiții specifice zilei", isOn: Binding {
                        conditions != nil
                    } set: { conditions = $0 ? defaultConditions : nil })
                    .accessibilityIdentifier("packing-day-conditions")
                }
                if conditions != nil {
                    FashionConditionsForm(conditions: Binding {
                        conditions ?? defaultConditions
                    } set: {
                        if conditions != nil { conditions = $0 }
                    }, day: day)
                }
            }
            .scrollContentBackground(.hidden)
            .background(WearStyle.canvas)
            .navigationTitle(day.label.capitalizedFirst)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Gata") { dismiss() } } }
        }
    }
}

private struct PackingItemSelection: View {
    @Environment(WardrobeStore.self) private var store
    let title: String
    @Binding var selected: Set<UUID>
    @State private var search = ""

    var body: some View {
        let terms = search.split(whereSeparator: \.isWhitespace)
        let garments = store.garments.filter { (selected.contains($0.id) || $0.isAvailable) && $0.matchesSearch(terms) && $0.category != .unknown }
        List {
            if garments.isEmpty { Text("Nu sunt piese disponibile.").foregroundStyle(WearStyle.secondary) }
            ForEach(garments) { garment in
                Toggle(isOn: Binding {
                    selected.contains(garment.id)
                } set: { enabled in
                    if enabled { selected.insert(garment.id) } else { selected.remove(garment.id) }
                }) {
                    HStack {
                        GarmentPhoto(garment: garment).frame(width: 36, height: 45).accessibilityHidden(true)
                        Text(garment.title)
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Caută o piesă")
        .scrollContentBackground(.hidden)
        .background(WearStyle.canvas)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
