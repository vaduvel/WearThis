import SwiftUI

struct WearHistoryView: View {
    var garment: Garment?

    @Environment(WardrobeStore.self) private var store
    @State private var removing: WearRecord?
    @State private var confirmingRemoval = false
    @State private var message: String?
    @State private var journal: WearJournalEntry?

    private var groups: [OutfitHistoryGroup] {
        let records = store.wearHistory.filter { record in
            garment.map { record.outfit.pieces.contains($0.id) } ?? true
        }
        return Dictionary(grouping: records, by: \.outfit.pieces).values.compactMap { records in
            let sorted = records.sorted { $0.day > $1.day }
            return sorted.first.map { OutfitHistoryGroup(latest: $0, records: sorted) }
        }.sorted {
            $0.latest.day == $1.latest.day ? $0.latest.id < $1.latest.id : $0.latest.day > $1.latest.day
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let garment {
                    WearHeader(title: garment.title)
                    GarmentPhoto(garment: garment)
                        .frame(height: 152)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    Text((store.wearByGarment[garment.id] ?? WearSummary()).detail)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(WearStyle.ink)
                        .accessibilityIdentifier("piece-wear-summary")
                    if garment.isSold {
                        Label("Vândută", systemImage: "tag")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(WearStyle.secondary)
                    }
                }
                if let message {
                    Text(message).foregroundStyle(WearStyle.secondary)
                }
                if groups.isEmpty {
                    Text("Ținutele apar aici după ce apeși „Port ținuta”.")
                        .foregroundStyle(WearStyle.secondary)
                }
                ForEach(groups) { group in historyCard(group) }
            }
            .padding(WearStyle.gutter)
        }
        .background(WearStyle.canvas.ignoresSafeArea())
        .navigationTitle("Istoric de purtare")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $journal) { WearJournalEditor(entry: $0) }
        .alert("Anulezi purtarea?", isPresented: $confirmingRemoval, presenting: removing) { record in
            Button("Păstrează purtarea", role: .cancel) {}
            Button("Anulează purtarea", role: .destructive) { remove(record) }
        } message: { record in
            Text(record.day.historyLabel)
        }
    }

    private func historyCard(_ group: OutfitHistoryGroup) -> some View {
        let byID = Dictionary(uniqueKeysWithValues: store.garments.map { ($0.id, $0) })
        let names = group.latest.outfit.garmentIDs.map { id in
            if let garment = byID[id] {
                return garment.isSold ? "\(garment.title) (vândută)" : garment.title
            }
            return "Piesă ștearsă"
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                ForEach(group.latest.outfit.garmentIDs, id: \.self) { id in
                    if let garment = byID[id] {
                        GarmentPhoto(garment: garment)
                            .frame(height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            Text(names.joined(separator: " · "))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(WearStyle.ink)
            Text(group.summary.detail)
                .font(.footnote)
                .foregroundStyle(WearStyle.secondary)
            ForEach(group.records) { record in
                HStack {
                    Text(record.day.historyLabel)
                        .font(.subheadline)
                        .foregroundStyle(WearStyle.ink)
                    Spacer(minLength: 4)
                    Button {
                        journal = store.wearJournalDraft(for: record)
                    } label: {
                        Image(systemName: "photo.on.rectangle")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Amintire din \(record.day.historyLabel)")
                    Button("Anulează") {
                        removing = record
                        confirmingRemoval = true
                    }
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: 44)
                    .accessibilityLabel("Anulează purtarea din \(record.day.historyLabel)")
                }
            }
        }
        .padding(14)
        .background(WearStyle.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(WearStyle.border).allowsHitTesting(false) }
    }

    private func remove(_ record: WearRecord) {
        do {
            try store.undoWear(record.outfit, on: record.day)
            message = nil
        } catch {
            message = "Purtarea nu a putut fi anulată. Încearcă din nou."
        }
    }
}

private struct OutfitHistoryGroup: Identifiable {
    let latest: WearRecord
    let records: [WearRecord]
    var id: Set<UUID> { latest.outfit.pieces }
    var summary: WearSummary { WearSummary(days: Set(records.map(\.day))) }
}
