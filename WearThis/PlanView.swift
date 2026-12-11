import Accessibility
import SwiftUI

struct PlanView: View {
    @Binding var requestedDay: String?

    @Environment(WardrobeStore.self) private var store
    @Environment(OfficeReminders.self) private var reminders
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var planSavedFeedback = 0
    @State private var week = CalendarDay.today.weekStart
    @State private var selected: Set<CalendarDay> = []
    @State private var editing: PlanEdit?
    @State private var editingSchedule = false
    @State private var feedback: Feedback?
    @State private var conditions = FashionConditions()
    @State private var editingConditions = false
    @State private var generation: Task<Void, Never>?
    @State private var showingJournal = false

    private enum Feedback: Equatable {
        case note(String)
        case saved(String, needsRepair: Bool)
    }

    private enum DayState {
        case open, selected, proposal, scheduled, needsRepair

        var symbol: String? {
            switch self {
            case .open: nil
            case .selected: "checkmark"
            case .proposal: "pencil"
            case .scheduled: "checkmark.circle.fill"
            case .needsRepair: "exclamationmark.triangle"
            }
        }

        var label: String {
            switch self {
            case .open: ""
            case .selected: "Selectată"
            case .proposal: "Propunere"
            case .scheduled: "În calendar"
            case .needsRepair: "Necesită ajustare"
            }
        }
    }

    private var weekDays: [CalendarDay] { (0..<7).map { week.adding($0) } }
    private var visiblePlan: [PlannedLook] { store.plan.filter { weekDays.contains($0.day) } }
    private var drafts: [PlannedLook] { store.drafts }
    private var readyCount: Int { store.publishableDrafts().count }
    private var daysToGenerate: Set<CalendarDay> {
        selected.subtracting((drafts + store.plan).map(\.day)).filter { $0 >= CalendarDay.today }
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(alignment: .top, spacing: 8) {
                        WearHeader(title: "Agenda de stil", detail: "Planifică ținutele în ritmul tău.", eyebrow: "The Weekly Edit")
                        WearCircleAction(symbol: "calendar", label: "Program și notificări") {
                            editingSchedule = true
                        }
                        .accessibilityIdentifier("plan-schedule")
                    }
                    weekPicker
                    if !daysToGenerate.isEmpty {
                        Button("Condiții pentru propuneri", systemImage: "slider.horizontal.3") {
                            editingConditions = true
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(WearStyle.editorialAccent)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("plan-conditions")
                        Button {
                            generate()
                        } label: {
                            Label(
                                daysToGenerate.count == 1 ? "Generează 1 ținută" : "Generează \(daysToGenerate.count) ținute",
                                systemImage: "sparkle"
                            )
                        }
                        .buttonStyle(WearButton(primary: readyCount == 0))
                        .disabled(generation != nil)
                        .accessibilityIdentifier("plan-generate")
                    }
                    if generation != nil { ProgressView("Căutăm ținute pentru datele alese…") }
                    planFeedback
                    if !drafts.isEmpty { proposalList.id("proposals") }
                    if !visiblePlan.isEmpty { savedList }
                    if visiblePlan.isEmpty && !drafts.contains(where: { weekDays.contains($0.day) }) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Săptămâna ta").font(WearStyle.title)
                            Text("Alege o zi pentru a pregăti prima ținută.").font(.subheadline).foregroundStyle(WearStyle.secondary)
                        }
                    }
                    Button { showingJournal = true } label: {
                        WearToolRow(title: "Cum arăt", detail: "Jurnalul privat al ținutelor purtate.", symbol: "photo.on.rectangle")
                    }
                    .buttonStyle(.plain)
                    .wearEditorialCard()
                    .accessibilityIdentifier("plan-open-journal")
                    scheduleButton
                    reminderStatus
                }
                .padding(WearStyle.gutter)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if readyCount > 0 {
                    WearActionBar {
                        Button(
                            readyCount == 1 ? "Salvează o ținută" : "Salvează \(readyCount) ținute",
                            systemImage: "checkmark",
                            action: savePlan
                        )
                        .buttonStyle(WearButton())
                        .accessibilityHint("Adaugă propunerile în calendar")
                        .accessibilityIdentifier("plan-save")
                    }
                }
            }
            .onChange(of: drafts.count) { oldCount, count in
                if count > oldCount { reader.scrollTo("proposals", anchor: .top) }
            }
            .onChange(of: feedback) { _, value in
                if case .saved? = value {
                    reader.scrollTo("plan-save-confirmation", anchor: .top)
                }
            }
        }
        .background(WearStyle.canvas.ignoresSafeArea())
        .sensoryFeedback(.success, trigger: planSavedFeedback)
        .onDisappear {
            generation?.cancel()
            generation = nil
        }
        .sheet(isPresented: $editingConditions) {
            FashionConditionsSheet(day: daysToGenerate.min() ?? week, onApply: { conditions = $0 }, conditions: conditions)
        }
        .sheet(item: $editing) { edit in
            let otherOutfits = (drafts + store.plan).filter { $0.day != edit.look.day }
                .map(\.selection.outfit)
            PlannedLookEditor(edit: edit, avoiding: otherOutfits) { updated, original in
                try apply(updated, toDraft: edit.isDraft, editedFrom: original)
            } onRemove: {
                if edit.isDraft {
                    try store.discardDraft(on: edit.look.day)
                } else {
                    try store.removeLook(on: edit.look.day)
                }
            } onMove: { destination, selection in
                try store.moveLook(from: edit.look.day, to: destination, selection: selection)
                week = destination.weekStart
                feedback = .note("Ținuta a fost mutată pe \(destination.label).")
                updateReminders(askPermission: true)
            }
        }
        .sheet(isPresented: $showingJournal) {
            NavigationStack {
                WearJournalView()
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Închide") { showingJournal = false } } }
            }
        }
        .sheet(isPresented: $editingSchedule) {
            OfficeScheduleEditor(current: store.schedule) { schedule in
                try store.updateSchedule(schedule)
                updateReminders(askPermission: !schedule.weekdays.isEmpty || !store.plan.isEmpty)
            }
        }
        .task(id: requestedDay) {
            guard let requestedDay else { return }
            if let look = store.plan.first(where: { $0.day.id == requestedDay }) {
                week = look.day.weekStart
                editing = PlanEdit(look: look, isDraft: false)
            }
            self.requestedDay = nil
        }
    }

    private var scheduleButton: some View {
        let schedule = store.schedule
        let detail = schedule.daysLabel.isEmpty
            ? "Alege zilele de birou recurente."
            : "\(schedule.daysLabel) · ora \(schedule.timeLabel)"

        return Button {
            editingSchedule = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "bell")
                    .font(.title3)
                    .foregroundStyle(WearStyle.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Program și notificări")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(WearStyle.ink)
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(WearStyle.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WearStyle.accent)
                    .accessibilityHidden(true)
            }
            .padding(12)
            .background(WearStyle.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16).strokeBorder(WearStyle.border)
                    .allowsHitTesting(false)
            }
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Program și notificări")
        .accessibilityValue(detail)
        .accessibilityIdentifier("plan-schedule-details")
    }

    @ViewBuilder
    private var planFeedback: some View {
        switch feedback {
        case .note(let message):
            Text(message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(WearStyle.secondary)
                .accessibilityIdentifier("plan-message")
        case .saved(let title, let needsRepair):
            WearConfirmation(sticker: .memojiLaptop) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .accessibilityIdentifier("plan-save-confirmation")
                    if needsRepair {
                        Text("Ajustează propunerile rămase.")
                            .font(.footnote)
                            .foregroundStyle(WearStyle.secondary)
                    }
                }
            }
            .id("plan-save-confirmation")
        case nil:
            EmptyView()
        }
    }

    private var weekPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                weekArrow("chevron.left", title: "Săptămâna anterioară", id: "plan-week-previous", offset: -7)
                    .disabled(week <= CalendarDay.today.weekStart)
                Spacer(minLength: 0)
                Text("\(week.shortLabel) – \(week.adding(6).shortLabel)")
                    .font(WearStyle.title)
                    .foregroundStyle(WearStyle.ink)
                    .accessibilityIdentifier("plan-week-label")
                Spacer(minLength: 0)
                weekArrow("chevron.right", title: "Săptămâna următoare", id: "plan-week-next", offset: 7)
            }
            ViewThatFits(in: .horizontal) {
                weekDates
                ScrollView(.horizontal) {
                    weekDates
                }
                .scrollIndicators(.hidden)
            }
            if drafts.contains(where: { weekDays.contains($0.day) }) || !visiblePlan.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { weekLegend }
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 4) { weekLegend }
                }
                .font(.caption)
                .foregroundStyle(WearStyle.secondary)
            }
            Text("\(visiblePlan.count) ținute în calendar · \(weekDays.filter { day in !visiblePlan.contains { $0.day == day } && !drafts.contains { $0.day == day } }.count) zile fără ținută")
                .font(.caption.weight(.medium))
                .foregroundStyle(WearStyle.secondary)
            Text("Alege date libere pentru ținute noi. Atinge o dată cu ținută pentru detalii.")
                .font(.footnote)
                .foregroundStyle(WearStyle.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 16)
        .background(WearStyle.muted, in: RoundedRectangle(cornerRadius: 24))
    }

    private var weekDates: some View {
        HStack(spacing: 0) {
            ForEach(weekDays, id: \.id) { day in dayButton(day) }
        }
    }

    private var weekLegend: some View {
        Group {
            Label("Propunere", systemImage: "pencil")
            Label("În calendar", systemImage: "checkmark.circle.fill")
            Label("De ajustat", systemImage: "exclamationmark.triangle")
        }
        .accessibilityHidden(true)
    }

    private func weekArrow(_ symbol: String, title: String, id: String, offset: Int) -> some View {
        Button {
            week = week.adding(offset)
            if case .saved? = feedback { feedback = nil }
        } label: {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }

    private func dayButton(_ day: CalendarDay) -> some View {
        let draft = drafts.first { $0.day == day }
        let look = store.plannedLook(on: day)
        let today = CalendarDay.today
        let past = day < today
        let state: DayState
        if let item = draft ?? look {
            state = item.selection.outfit.isComplete(in: store.garments)
                ? (draft != nil ? .proposal : .scheduled)
                : .needsRepair
        } else {
            state = selected.contains(day) ? .selected : .open
        }
        let picked = state == .selected
        let value = [day == today ? "Azi" : "", state.label].filter { !$0.isEmpty }.joined(separator: ", ")
        return Button {
            if let draft {
                editing = PlanEdit(look: draft, isDraft: true)
            } else if let look {
                editing = PlanEdit(look: look, isDraft: false)
            } else if selected.remove(day) == nil {
                selected.insert(day)
            }
            feedback = nil
        } label: {
            VStack(spacing: 4) {
                Text(day.weekdayShort)
                    .font(.caption2.weight(.medium))
                    .fixedSize(horizontal: true, vertical: false)
                Text(day.day.formatted())
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                ZStack {
                    if let symbol = state.symbol {
                        Image(systemName: symbol)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(picked ? WearStyle.onAccent : WearStyle.accent)
                    }
                }
                .frame(minHeight: 14)
                .accessibilityHidden(true)
            }
            .foregroundStyle(picked ? WearStyle.onAccent : WearStyle.ink)
            .padding(.horizontal, 4)
            .padding(.vertical, 8)
            .frame(minWidth: 44, maxWidth: .infinity, minHeight: 68)
            .background {
                Capsule()
                    .fill(picked ? WearStyle.accent : Color.clear)
                    .padding(.horizontal, 2)
            }
            .overlay {
                if day == today && !picked {
                    Capsule()
                        .strokeBorder(WearStyle.accent)
                        .padding(.horizontal, 2)
                        .allowsHitTesting(false)
                }
            }
            .opacity(past ? 0.45 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(past)
        .accessibilityLabel(day.label)
        .accessibilityValue(value)
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityIdentifier("plan-day-\(day.id)")
    }

    private var proposalList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ținute propuse")
                .font(WearStyle.title)
                .foregroundStyle(WearStyle.ink)
                .accessibilityAddTraits(.isHeader)
            Text("Atinge o propunere ca să o ajustezi înainte de salvare.")
                .font(.footnote)
                .foregroundStyle(WearStyle.secondary)
            if readyCount == 0 && drafts.contains(where: { $0.day >= CalendarDay.today }) {
                Text("Ajustează o propunere ca să o poți salva în calendar.")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(WearStyle.secondary)
            }
            if Set(drafts.map { Set($0.selection.outfit.garmentIDs) }).count < drafts.count {
                Text("Unele ținute se repetă. Deschide o dată pentru a încerca altă combinație.")
                    .font(.footnote)
                    .foregroundStyle(WearStyle.secondary)
            }
            ForEach(drafts) { look in
                lookRow(look, isDraft: true)
            }
        }
    }

    private var savedList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Săptămâna ta")
                .font(WearStyle.title)
                .foregroundStyle(WearStyle.ink)
                .accessibilityAddTraits(.isHeader)
            ForEach(visiblePlan) { look in lookRow(look, isDraft: false) }
        }
    }

    private func lookRow(_ look: PlannedLook, isDraft: Bool) -> some View {
        let pieces = look.selection.outfit.garments(in: store.garments)
        let status = isDraft && look.day < CalendarDay.today
            ? "Data a trecut."
            : (look.selection.outfit.isComplete(in: store.garments) ? nil : "Necesită ajustare")
        return Button {
            editing = PlanEdit(look: look, isDraft: isDraft)
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    planThumbnail(pieces)
                    planRowText(look, status: status, isDraft: isDraft)
                    Image(systemName: "chevron.right").font(.footnote.weight(.medium))
                        .foregroundStyle(WearStyle.secondary).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 8) {
                    planThumbnail(pieces)
                    planRowText(look, status: status, isDraft: isDraft)
                }
            }
            .wearEditorialCard(padding: 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(([look.day.label.capitalizedFirst] + pieces.map(\.title)).joined(separator: ", "))
        .accessibilityValue(status ?? "")
        .accessibilityHint("Deschide ținuta pentru ajustări")
        .accessibilityIdentifier("plan-\(isDraft ? "draft" : "saved")-\(look.day.id)")
    }

    private func planThumbnail(_ pieces: [Garment]) -> some View {
        ZStack(alignment: .bottomTrailing) {
            HStack(spacing: 2) {
                ForEach(Array(pieces.prefix(3))) { piece in
                    GarmentPhoto(garment: piece)
                        .frame(maxWidth: .infinity)
                }
            }
            if pieces.count > 3 {
                Text("+\(pieces.count - 3)")
                    .font(.caption2.weight(.semibold))
                    .padding(4)
                    .background(WearStyle.surface, in: Capsule())
            }
        }
        .frame(width: 92, height: 78)
        .background(WearStyle.photo, in: RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityHidden(true)
    }

    private func planRowText(_ look: PlannedLook, status: String?, isDraft: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            WearEyebrow(text: look.day.label.capitalizedFirst)
            Text(look.selection.outfit.occasion.title)
                .font(.subheadline.weight(.semibold)).foregroundStyle(WearStyle.ink)
            Text(status ?? (isDraft ? "Propunere" : "Planificată"))
                .font(.caption.weight(.medium))
                .foregroundStyle(status == nil ? WearStyle.onRoseSoft : WearStyle.warning)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(status == nil ? WearStyle.roseSoft : WearStyle.warningSurface, in: Capsule())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var reminderStatus: some View {
        let hasOfficeDays = !store.schedule.weekdays.isEmpty || store.plan.contains { $0.day >= CalendarDay.today }
        if reminders.permission == .denied, hasOfficeDays {
            Button("Activează notificările în Configurări", systemImage: "bell.slash") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .font(.footnote.weight(.semibold))
            .frame(minHeight: 44)
        } else if reminders.permission == .notDetermined, hasOfficeDays {
            Button("Permite notificările de birou", systemImage: "bell.badge") {
                updateReminders(askPermission: true)
            }
            .font(.footnote.weight(.semibold))
            .frame(minHeight: 44)
        } else if reminders.schedulingFailed {
            Text("Unele notificări nu au putut fi programate. Poți încerca din Program și notificări.")
                .font(.footnote)
                .foregroundStyle(WearStyle.secondary)
        } else if reminders.scheduledCount > 0 {
            let detail = store.schedule.weekdays.isEmpty
                ? "Notificări programate la \(store.schedule.timeLabel)"
                : "Notificări programate"
            Label(detail, systemImage: "bell")
                .font(.footnote)
                .foregroundStyle(WearStyle.secondary)
                .accessibilityIdentifier("plan-notifications-ready")
        }
        if !store.schedule.weekdays.isEmpty, let need = store.wardrobeNeed {
            Text("Programul este salvat. \(need)")
                .font(.footnote)
                .foregroundStyle(WearStyle.secondary)
        }
    }

    private func generate() {
        if let need = store.wardrobeNeed {
            feedback = .note(need)
            return
        }
        let requested = daysToGenerate
        let snapshot = store.draftSnapshot(for: requested, conditions: conditions)
        feedback = nil
        generation = Task {
            let proposals = await snapshot.recommend()
            guard !Task.isCancelled else { return }
            defer { generation = nil }
            guard snapshot.generator.revision == store.recommendationRevision else {
                feedback = .note("Dulapul s-a actualizat. Generează din nou propunerile.")
                return
            }
            do {
                let generated = try store.storeDraftProposals(proposals)
                selected.subtract(generated)
                let missing = requested.subtracting(generated).sorted()
                feedback = missing.isEmpty ? nil : .note(
                    "Nu am găsit ținute pentru \(missing.map(\.label).joined(separator: ", ")). Verifică sezoanele pieselor și condițiile alese."
                )
            } catch {
                feedback = .note("Propunerile nu au putut fi salvate. Încearcă din nou.")
            }
        }
    }

    private func savePlan() {
        do {
            let count = try store.publishDrafts()
            guard count > 0 else {
                feedback = .note("Deschide propunerile marcate pentru a le ajusta înainte de salvare.")
                return
            }
            let saved = count == 1 ? "O ținută salvată în calendar." : "\(count) ținute salvate în calendar."
            let needsRepair = drafts.contains { $0.day >= CalendarDay.today }
            feedback = .saved(saved, needsRepair: needsRepair)
            if !reduceMotion { planSavedFeedback &+= 1 }
            let announcement = needsRepair ? "\(saved) Ajustează propunerile rămase." : saved
            AccessibilityNotification.Announcement(announcement).post()
            updateReminders(askPermission: true)
        } catch {
            feedback = .note("Planul nu a putut fi salvat. Încearcă din nou.")
        }
    }

    private func apply(_ look: PlannedLook, toDraft isDraft: Bool, editedFrom original: Outfit?) throws {
        if isDraft {
            try store.saveDraft(look, editedFrom: original)
        } else {
            try store.editLook(look, editedFrom: original)
            updateReminders(askPermission: true)
        }
    }

    private func updateReminders(askPermission: Bool) {
        reminders.update(plan: store.plan, wardrobe: store.garments, schedule: store.schedule, askPermission: askPermission)
    }
}

private struct PlanEdit: Identifiable {
    let look: PlannedLook
    let isDraft: Bool
    var id: CalendarDay { look.day }
}

private struct PlannedLookEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(WardrobeStore.self) private var store
    let edit: PlanEdit
    let avoiding: [Outfit]
    let onSave: (PlannedLook, Outfit?) throws -> Void
    let onRemove: () throws -> Void
    let onMove: (CalendarDay, OutfitSelection) throws -> Void
    @State private var selection: OutfitSelection
    @State private var savedSelection: OutfitSelection
    @State private var choosingWithAI = false
    @State private var deleteConfirmation = false
    @State private var closeConfirmation = false
    @State private var moving = false
    @State private var moveDate = CalendarDay.today.date
    @State private var moveMessage: String?
    @State private var repairBlocked = false
    @State private var message: String?
    @State private var editingConditions = false
    @State private var conditions = FashionConditions()
    @State private var savedConditions = FashionConditions()
    @State private var comparison: Outfit?
    @State private var pendingRepair: Task<Void, Never>?

    private var context: RecommendationContext {
        .init(day: edit.look.day, occasion: selection.outfit.occasion, conditions: conditions)
    }

    init(
        edit: PlanEdit, avoiding: [Outfit], onSave: @escaping (PlannedLook, Outfit?) throws -> Void,
        onRemove: @escaping () throws -> Void,
        onMove: @escaping (CalendarDay, OutfitSelection) throws -> Void
    ) {
        self.edit = edit
        self.avoiding = avoiding
        self.onSave = onSave
        self.onRemove = onRemove
        self.onMove = onMove
        _selection = State(initialValue: edit.look.selection)
        _savedSelection = State(initialValue: edit.look.selection)
        _conditions = State(initialValue: edit.look.conditions ?? FashionConditions())
        _savedConditions = State(initialValue: edit.look.conditions ?? FashionConditions())
    }

    private var expired: Bool { edit.isDraft && edit.look.day < CalendarDay.today }
    private var complete: Bool { selection.outfit.isComplete(in: store.garments) }
    private var changed: Bool { selection != savedSelection || conditions != savedConditions }
    private var contextIssue: RecommendationIssue? {
        guard complete, UnifiedRuntime.enabled else { return nil }
        return store.recommender.contextualIssue(for: selection, in: context)
    }

    private var canWearToday: Bool {
        complete && !edit.isDraft && edit.look.day == CalendarDay.today
            && (contextIssue == nil || edit.look.personalOutfitID != nil || store.isWearing(selection, on: edit.look.day))
    }

    var body: some View {
        NavigationStack {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 16) {
                    WearHeader(title: edit.look.day.label.capitalizedFirst, detail: selection.outfit.occasion.title)
                    if expired {
                        Text("Data a trecut. Poți elimina propunerea.")
                            .foregroundStyle(WearStyle.secondary)
                    } else {
                        if let issue = contextIssue {
                            Label(issue.title, systemImage: "exclamationmark.circle")
                                .foregroundStyle(WearStyle.warning)
                                .accessibilityIdentifier("plan-context-conflict")
                        }
                        lookControls
                    }
                    if !edit.isDraft, edit.look.day >= CalendarDay.today {
                        Button("Mută pe altă dată", systemImage: "calendar.badge.clock", action: startMove)
                            .buttonStyle(WearButton(primary: false))
                            .accessibilityIdentifier("plan-move")
                    }
                    Button(edit.isDraft ? "Elimină propunerea" : "Scoate data din plan", role: .destructive) {
                        deleteConfirmation = true
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("plan-remove-look")
                    if let message {
                        Text(message).font(.footnote).foregroundStyle(WearStyle.secondary)
                    }
                    if pendingRepair != nil { ProgressView("Verificăm piesele disponibile…") }
                }
                .padding(WearStyle.gutter)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if canWearToday {
                    WearActionBar {
                        OutfitWearControl(selection: selection, day: edit.look.day, choosingWithAI: choosingWithAI, onConfirm: wear)
                    }
                }
            }
            .background(WearStyle.canvas.ignoresSafeArea())
            .navigationTitle(edit.isDraft ? "Propunere" : "Ținută planificată")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Închide") {
                        if changed { closeConfirmation = true } else { dismiss() }
                    }
                }
                if !expired {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(edit.isDraft ? "Aplică" : "Salvează", action: commit)
                            .disabled(!complete || !changed || choosingWithAI || (edit.look.personalOutfitID == nil && contextIssue != nil))
                            .accessibilityLabel(edit.isDraft ? "Aplică modificările" : "Salvează modificările")
                            .accessibilityIdentifier("plan-apply-look")
                    }
                }
            }
            .confirmationDialog(
                edit.isDraft ? "Elimini propunerea?" : "Scoți data din plan?",
                isPresented: $deleteConfirmation, titleVisibility: .visible
            ) {
                Button(edit.isDraft ? "Elimină" : "Scoate data", role: .destructive) {
                    do {
                        try onRemove()
                        dismiss()
                    } catch {
                        message = "Data nu a putut fi scoasă din plan."
                    }
                }
            }
            .alert("Renunți la modificări?", isPresented: $closeConfirmation) {
                Button("Continuă editarea", role: .cancel) {}
                Button("Renunță", role: .destructive) { dismiss() }
            }
            .sheet(isPresented: $moving) { moveSheet }
            .sheet(isPresented: $editingConditions) {
                FashionConditionsSheet(day: edit.look.day, onApply: { conditions = $0 }, conditions: conditions)
            }
            .onDisappear { pendingRepair?.cancel() }
        }
        .interactiveDismissDisabled(changed)
    }

    @ViewBuilder
    private var lookControls: some View {
        Button(context.season?.title ?? "Toate sezoanele", systemImage: "slider.horizontal.3") {
            editingConditions = true
        }
        .font(.subheadline.weight(.semibold))
        .frame(minHeight: 44)
        .accessibilityIdentifier("plan-look-conditions")
        if complete {
            OutfitEditor(selection: $selection, choosingWithAI: $choosingWithAI, avoiding: avoiding, context: context, comparison: $comparison, editorialBoard: true)
        } else {
            repairActions
        }
    }

    private var repairActions: some View {
        let garments = selection.outfit.garments(in: store.garments)
        let care = store.careBlockedGarments(in: selection.outfit)
        let blockedLocks = selection.keptIDs.subtracting(garments.filter(\.isAvailable).map(\.id))
        let sold = garments.filter(\.isSold)
        let missing = garments.count != selection.outfit.garmentIDs.count
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(care) { garment in
                Label("\(garment.title) · \(garment.availabilityTitle())", systemImage: "exclamationmark.circle")
                    .foregroundStyle(WearStyle.secondary)
                    .accessibilityIdentifier("plan-care-issue-\(garment.id.uuidString)")
            }
            if !sold.isEmpty {
                Text("Piese vândute · \(sold.map(\.title).joined(separator: ", "))")
                    .foregroundStyle(WearStyle.secondary)
            }
            if missing || (care.isEmpty && sold.isEmpty) {
                Text("Ținuta are piese șterse sau recategorizate.")
                    .foregroundStyle(WearStyle.secondary)
            }
            if !care.isEmpty {
                Text("Ținuta din plan rămâne neschimbată până salvezi o alternativă.")
                    .foregroundStyle(WearStyle.secondary)
                if blockedLocks.isEmpty {
                    Button("Caută o alternativă", systemImage: "arrow.trianglehead.clockwise") { repair() }
                        .buttonStyle(WearButton(primary: false))
                        .accessibilityIdentifier("plan-repair")
                } else {
                    Button("Deblochează piesele indisponibile și caută") { repair(allowingUnavailableLocks: true) }
                        .buttonStyle(WearButton(primary: false))
                        .accessibilityIdentifier("plan-care-unlock-preview")
                }
            } else {
                Button("Refă ținuta", systemImage: "arrow.trianglehead.clockwise") { repair() }
                    .buttonStyle(WearButton(primary: false))
                    .accessibilityIdentifier("plan-repair")
                if repairBlocked {
                    Button("Eliberează piesele și refă") {
                        selection.keptIDs.removeAll()
                        repair()
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                }
            }
        }
    }

    private var moveSheet: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Data nouă", selection: $moveDate,
                               in: CalendarDay.calendar.startOfDay(for: Date())..., displayedComponents: .date)
                        .environment(\.locale, Locale(identifier: "ro_RO"))
                        .datePickerStyle(.graphical)
                        .accessibilityIdentifier("plan-move-date")
                        .onChange(of: moveDate) { _, _ in moveMessage = nil }
                } footer: {
                    Text("Ținuta și notificarea trec pe data aleasă.")
                }
                if let moveMessage {
                    Text(moveMessage)
                        .foregroundStyle(WearStyle.secondary)
                        .accessibilityIdentifier("plan-move-message")
                }
            }
            .navigationTitle("Mută ținuta")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Înapoi") { moving = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Mută", action: move)
                        .accessibilityIdentifier("plan-move-confirm")
                }
            }
        }
    }

    private func startMove() {
        let occupied = Set((store.plan + store.drafts).map(\.day))
        var proposed = edit.look.day.adding(1)
        while occupied.contains(proposed) { proposed = proposed.adding(1) }
        moveDate = proposed.date
        moveMessage = nil
        moving = true
    }

    private func move() {
        let destination = CalendarDay(moveDate)
        guard destination >= CalendarDay.today, destination != edit.look.day else {
            moveMessage = "Alege o altă dată de azi încolo."
            return
        }
        do {
            try onMove(destination, selection)
            moving = false
            dismiss()
        } catch WardrobeStore.SelectionError.dateUnavailable {
            moveMessage = "Data are deja o ținută sau o propunere. Alege altă zi."
        } catch {
            moveMessage = "Ținuta nu a putut fi mutată. Încearcă din nou."
        }
    }

    private func wear() throws {
        try store.chooseToday(selection, on: edit.look.day, editedFrom: comparison,
                              conditions: UnifiedRuntime.enabled ? conditions : nil, personalOutfitID: edit.look.personalOutfitID)
        comparison = nil
        savedSelection = selection
        message = nil
    }

    private func commit() {
        do {
            try onSave(PlannedLook(day: edit.look.day, selection: selection, conditions: conditions == FashionConditions() ? nil : conditions,
                                   personalOutfitID: edit.look.personalOutfitID), comparison)
            dismiss()
        } catch {
            message = (error as? WardrobeStore.SelectionError)?.errorDescription ?? "Ținuta nu a putut fi salvată. Încearcă din nou."
        }
    }

    private func repair(allowingUnavailableLocks: Bool = false) {
        pendingRepair?.cancel()
        let care = store.careBlockedGarments(in: selection.outfit)
        if care.isEmpty && UnifiedRuntime.enabled {
            let original = selection
            let input = context
            let engine = store.recommender
            pendingRepair = Task {
                let result = await engine.recommendRepair(original, context: input, avoiding: avoiding)
                guard !Task.isCancelled else { return }
                pendingRepair = nil
                guard input == context, original == selection, engine.revision == store.recommendationRevision else { return }
                if let proposal = result.candidates.first {
                    selection = OutfitRecommender.repaired(proposal.outfit, original: original)
                    comparison = nil
                    repairBlocked = false
                    message = result.unifiedStatus?.title
                } else {
                    repairBlocked = store.canDress && !original.keptIDs.isEmpty
                    message = result.issue?.title
                }
            }
            return
        }
        let candidate = care.isEmpty ? store.recommender.repair(selection, context: context, avoiding: avoiding)
            : store.previewCareRepair(selection, context: context, avoiding: avoiding,
                                      allowingUnavailableLocks: allowingUnavailableLocks)
        guard let repaired = candidate else {
            repairBlocked = store.canDress && !selection.keptIDs.isEmpty
            message = store.wardrobeNeed ?? "Combinația nu poate fi completată cu piesele păstrate."
            return
        }
        selection = repaired
        comparison = nil
        repairBlocked = false
        message = nil
    }
}

private struct OfficeScheduleEditor: View {
    @Environment(\.dismiss) private var dismiss
    let onSave: (OfficeSchedule) throws -> Void
    @State private var days: Set<Int>
    @State private var time: Date
    @State private var message: String?

    init(current: OfficeSchedule, onSave: @escaping (OfficeSchedule) throws -> Void) {
        self.onSave = onSave
        _days = State(initialValue: current.weekdays)
        _time = State(initialValue: CalendarDay.today.time(hour: current.hour, minute: current.minute))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Ora notificării", selection: $time, displayedComponents: .hourAndMinute)
                        .environment(\.locale, Locale(identifier: "ro_RO"))
                        .accessibilityIdentifier("schedule-time")
                }
                Section {
                    ForEach(OfficeSchedule.weekdayOrder, id: \.self) { weekday in
                        let selected = days.contains(weekday)
                        Button {
                            if days.remove(weekday) == nil { days.insert(weekday) }
                        } label: {
                            HStack {
                                Text(CalendarDay.calendar.weekdaySymbols[weekday - 1].capitalizedFirst)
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
                        .accessibilityIdentifier("schedule-weekday-\(weekday)")
                    }
                } header: {
                    Text("Zile de birou recurente")
                } footer: {
                    Text("Pentru zilele recurente, ținutele se pregătesc pe următoarele patru săptămâni când deschizi aplicația.")
                }
                if let message { Text(message).foregroundStyle(.red) }
            }
            .scrollContentBackground(.hidden)
            .background(WearStyle.canvas)
            .navigationTitle("Program și notificări")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Închide") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salvează", action: save)
                        .accessibilityIdentifier("schedule-save")
                }
            }
        }
    }

    private func save() {
        let components = CalendarDay.calendar.dateComponents([.hour, .minute], from: time)
        do {
            try onSave(OfficeSchedule(weekdays: days, hour: components.hour ?? 7, minute: components.minute ?? 30))
            dismiss()
        } catch {
            message = "Programul nu a putut fi salvat. Încearcă din nou."
        }
    }
}
