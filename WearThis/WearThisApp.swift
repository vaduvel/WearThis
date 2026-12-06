import SwiftUI

@main
struct WearThisApp: App {
    @UIApplicationDelegateAdaptor(WearThisDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = WardrobeStore()
    @State private var reminders = OfficeReminders()
    @State private var tab: Tab = .today
    @State private var requestedDay: String?
    @State private var requestedGarment: UUID?

    private enum Tab { case today, wardrobe, plan }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $tab) {
                TodayView(requestedGarment: $requestedGarment) {
                    tab = .wardrobe
                } openPlan: { day in
                    showPlan(for: day.id)
                }
                    .tabItem { Label("Azi", systemImage: "sun.max") }
                    .tag(Tab.today)
                WardrobeView { garment in
                    requestedGarment = garment.id
                    tab = .today
                }
                    .tabItem { Label("Dulap", systemImage: "tshirt") }
                    .tag(Tab.wardrobe)
                PlanView(requestedDay: $requestedDay)
                    .tabItem { Label("Plan", systemImage: "calendar") }
                    .tag(Tab.plan)
            }
            .environment(store)
            .environment(reminders)
            .tint(WearStyle.accent)
            .task { refreshRecurringPlan() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { refreshRecurringPlan() }
            }
            .onChange(of: store.plan) { _, _ in synchronizeReminders() }
            .onChange(of: store.garments) { _, _ in synchronizeReminders() }
            .onChange(of: delegate.openDay, initial: true) { _, day in
                if let day {
                    showPlan(for: day)
                    delegate.openDay = nil
                }
            }
        }
    }

    private func showPlan(for day: String) {
        requestedDay = day
        tab = .plan
    }

    private func refreshRecurringPlan() {
        try? store.refreshSchedule()
        synchronizeReminders()
    }

    private func synchronizeReminders() {
        reminders.update(plan: store.plan, wardrobe: store.garments, schedule: store.schedule)
    }
}
