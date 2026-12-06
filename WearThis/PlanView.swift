import Accessibility
import SwiftUI

struct PlanView: View {
    @Binding var requestedDay: String?

    @Environment(WardrobeStore.self) private var store
    @Environment(OfficeReminders.self) private var reminders
    @Environment(\.openURL) private var openURL
    @State private var week = CalendarDay.today.weekStart
    @State private var selected: Set<CalendarDay> = []
    @State private var editing: PlanEdit?
    @State private var editingSchedule = false
    @State private var feedback: Feedback?

    private enum Feedback: Equatable {
        case note(String)
        case saved(String, needsRepair: Bool)
    }

    private var weekDays: [CalendarDay] { (0..<7).map { week.adding($0) } }
    private var visiblePlan: [PlannedLook] { store.plan.filter { weekDays.contains($0.day) } }
    private var drafts: [PlannedLook] { store.drafts }
    private var daysToGenerate: Set<CalendarDay> {
        selected.subtracting((drafts + store.plan).map(\.day)).filter { $0 >= CalendarDay.today }
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 24) {
                    WearHeader(title: "Planul de birou")
                    Button("Program și notificări", systemImage: "bell") { editingSchedule = true }
                        .buttonStyle(WearButton(primary: false))
                        .accessibilityIdentifier("plan-schedule")
                    weekPicker
                    if !daysToGenerate.isEmpty {
                        Button {
                            generate()
                        } label: {
                            Label(
                                daysToGenerate.count == 1 ? "Generează 1 ținută" : "Generează \(daysToGenerate.count) ținute",
                                systemImage: "sparkle"
                            )
                        }
                        .buttonStyle(WearButton())
                        .accessibilityIdentifier("plan-generate")
                    }
                    planFeedback
                    if !drafts.isEmpty { proposalList.id("proposals") }
                    if !visiblePlan.isEmpty { savedList }
                    reminderStatus
                }
                .padding(WearStyle.gutter)
            }
            .onChange(of: drafts.isEmpty) { _, isEmpty in
                if !isEmpty { reader.scrollTo("proposals", anchor: .top) }
            }
            .onChange(of: feedback) { _, value in
                if case .saved? = value {
                    reader.scrollTo("plan-save-confirmation", anchor: .top)
                }
            }
        }
        .background(WearStyle.canvas.ignoresSafeArea())
        .sheet(item: $editing) { edit in
            let otherOutfits = (drafts + store.plan).filter { $0.day != edit.look.day }
                .map(\.selection.outfit)
            PlannedLookEditor(edit: edit, avoiding: otherOutfits) { updated in
                try apply(updated, toDraft: edit.isDraft)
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
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(WearStyle.ink)
                    .accessibilityIdentifier("plan-week-label")
                Spacer(minLength: 0)
                weekArrow("chevron.right", title: "Săptămâna următoare", id: "plan-week-next", offset: 7)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(weekDays, id: \.id) { day in dayButton(day) }
                }
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            Text("Selectează datele de birou sau atinge o dată programată pentru a vedea ținuta.")
                .font(.footnote)
                .foregroundStyle(WearStyle.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 12)
        .background(WearStyle.surface, in: RoundedRectangle(cornerRadius: 20))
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
        let picked = selected.contains(day) || draft != nil
        let past = day < CalendarDay.today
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
                Text(day.day.formatted())
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                Circle()
                    .fill(look != nil || draft != nil ? (picked ? WearStyle.onAccent : WearStyle.accent) : .clear)
                    .frame(width: 4, height: 4)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(picked ? WearStyle.onAccent : WearStyle.ink)
            .frame(minWidth: 44, minHeight: 64)
            .background(picked ? WearStyle.accent : WearStyle.photo, in: RoundedRectangle(cornerRadius: 12))
            .opacity(past ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .disabled(past)
        .accessibilityLabel(day.label)
        .accessibilityValue(draft != nil ? "Propunere" : (look != nil ? "Programată" : ""))
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityIdentifier("plan-day-\(day.id)")
    }

    private var proposalList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ținute propuse")
                .font(WearStyle.title)
                .foregroundStyle(WearStyle.ink)
                .accessibilityAddTraits(.isHeader)
            Text("Propunerile rămân aici. Primești notificări pentru aceste date după ce salvezi planul.")
                .font(.footnote)
                .foregroundStyle(WearStyle.secondary)
            if Set(drafts.map { Set($0.selection.outfit.garmentIDs) }).count < drafts.count {
                Text("Unele ținute se repetă. Deschide o dată pentru a încerca altă combinație.")
                    .font(.footnote)
                    .foregroundStyle(WearStyle.secondary)
            }
            ForEach(drafts) { look in
                lookRow(look, isDraft: true)
            }
            Button("Salvează planul", systemImage: "checkmark", action: savePlan)
                .buttonStyle(WearButton())
                .disabled(!drafts.contains { $0.day >= CalendarDay.today })
                .accessibilityIdentifier("plan-save")
        }
    }

    private var savedList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("În calendar")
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
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text(look.day.label.capitalizedFirst)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(WearStyle.ink)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(WearStyle.accent)
                        .accessibilityHidden(true)
                }
                HStack(spacing: 8) {
                    ForEach(pieces) { piece in
                        GarmentPhoto(garment: piece)
                            .frame(height: 52)
                            .frame(maxWidth: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
                if let status {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(WearStyle.secondary)
                }
            }
            .padding(12)
            .background(WearStyle.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16).strokeBorder(WearStyle.border)
            }
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(([look.day.label.capitalizedFirst] + pieces.map(\.title)).joined(separator: ", "))
        .accessibilityValue(status ?? "")
        .accessibilityHint("Deschide ținuta pentru ajustări")
        .accessibilityIdentifier("plan-\(isDraft ? "draft" : "saved")-\(look.day.id)")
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
            Label("Notificări la \(store.schedule.timeLabel) pentru datele din calendar", systemImage: "bell")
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
        } else {
            do {
                try store.generateDrafts(for: daysToGenerate)
                selected.subtract(drafts.map(\.day))
                feedback = nil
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
            let announcement = needsRepair ? "\(saved) Ajustează propunerile rămase." : saved
            AccessibilityNotification.Announcement(announcement).post()
            updateReminders(askPermission: true)
        } catch {
            feedback = .note("Planul nu a putut fi salvat. Încearcă din nou.")
        }
    }

    private func apply(_ look: PlannedLook, toDraft isDraft: Bool) throws {
        if isDraft {
            try store.saveDraft(look)
        } else {
            try store.saveLooks([look])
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
    let onSave: (PlannedLook) throws -> Void
    let onRemove: () throws -> Void
    let onMove: (CalendarDay, OutfitSelection) throws -> Void
    @State private var selection: OutfitSelection
    @State private var savedSelection: OutfitSelection
    @State private var deleteConfirmation = false
    @State private var closeConfirmation = false
    @State private var moving = false
    @State private var moveDate = CalendarDay.today.date
    @State private var moveMessage: String?
    @State private var repairBlocked = false
    @State private var message: String?

    init(
        edit: PlanEdit, avoiding: [Outfit], onSave: @escaping (PlannedLook) throws -> Void,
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
    }

    private var expired: Bool { edit.isDraft && edit.look.day < CalendarDay.today }
    private var complete: Bool { selection.outfit.isComplete(in: store.garments) }
    private var changed: Bool { selection != savedSelection }

    var body: some View {
        NavigationStack {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 16) {
                    WearHeader(title: edit.look.day.label.capitalizedFirst, detail: "Birou")
                    if expired {
                        Text("Data a trecut. Poți elimina propunerea.")
                            .foregroundStyle(WearStyle.secondary)
                    } else {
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
                }
                .padding(WearStyle.gutter)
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
        }
        .interactiveDismissDisabled(changed)
    }

    @ViewBuilder
    private var lookControls: some View {
        if complete {
            if edit.look.day == CalendarDay.today && !edit.isDraft {
                OutfitEditor(selection: $selection, avoiding: avoiding, wearDay: edit.look.day, confirmWear: wear)
            } else {
                OutfitEditor(selection: $selection, avoiding: avoiding)
            }
        } else {
            repairActions
        }
        Button(edit.isDraft ? "Aplică modificările" : "Salvează modificările", systemImage: "checkmark", action: commit)
            .buttonStyle(WearButton())
            .disabled(!complete || !changed)
            .accessibilityIdentifier("plan-apply-look")
    }

    private var repairActions: some View {
        let unavailable = selection.outfit.garments(in: store.garments).filter { !$0.isAvailable }.map(\.title)
        return VStack(alignment: .leading, spacing: 12) {
            if unavailable.isEmpty {
                Text("Ținuta are piese șterse sau recategorizate.")
                    .foregroundStyle(WearStyle.secondary)
            } else {
                Text("Piese indisponibile · \(unavailable.joined(separator: ", "))")
                    .foregroundStyle(WearStyle.secondary)
            }
            Button("Refă ținuta", systemImage: "arrow.trianglehead.clockwise", action: repair)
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
        try store.chooseToday(selection, on: edit.look.day)
        savedSelection = selection
        message = nil
    }

    private func commit() {
        do {
            try onSave(PlannedLook(day: edit.look.day, selection: selection))
            dismiss()
        } catch {
            message = "Ținuta nu a putut fi salvată. Încearcă din nou."
        }
    }

    private func repair() {
        guard let repaired = store.recommender.repair(selection, avoiding: avoiding) else {
            repairBlocked = store.canDress && !selection.keptIDs.isEmpty
            message = store.wardrobeNeed ?? "Combinația nu poate fi completată cu piesele păstrate."
            return
        }
        selection = repaired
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
                Section("Zile de birou recurente") {
                    ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { weekday in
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
                }
                Section {
                    DatePicker("Ora notificării", selection: $time, displayedComponents: .hourAndMinute)
                        .environment(\.locale, Locale(identifier: "ro_RO"))
                        .accessibilityIdentifier("schedule-time")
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
