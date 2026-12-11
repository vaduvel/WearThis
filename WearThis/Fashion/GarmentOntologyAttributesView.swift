import SwiftUI

struct GarmentOntologyAttributesView: View {
    let attributes: [OntologyAttributeDefinition]
    let value: (String) -> OntologyAttributeEvidence?
    let update: (String, OntologyAttributeEvidence?) -> Void

    @Environment(\.locale) private var locale

    private var english: Bool { locale.language.languageCode?.identifier == "en" }

    private var groups: [(id: String, definitions: [OntologyAttributeDefinition])] {
        let keys = attributes.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
        return keys.map { id in (id: id, definitions: attributes.filter { $0.group == id }) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(groups, id: \.id) { group in
                DisclosureGroup {
                    ForEach(group.definitions) { definition in
                        field(definition)
                    }
                } label: {
                    Text(GarmentOntologyUI.attributeGroupLabel(group.id, english: english))
                        .frame(minHeight: 44, alignment: .leading)
                }
                .accessibilityIdentifier("ontology-attributes-\(group.id)")
            }
        }
        .foregroundStyle(WearStyle.editorialInk)
    }

    private func field(_ definition: OntologyAttributeDefinition) -> some View {
        let label = english ? definition.labels.en : definition.labels.ro
        let evidence = value(definition.id)
        return NavigationLink {
            OntologyAttributeSetting(
                definition: definition, incoming: evidence?.value, english: english
            ) { selected in
                if let selected {
                    let evidence = OntologyAttributeEvidence(value: selected, source: .userConfirmed)
                    guard definition.accepts(evidence) else { return }
                    update(definition.id, evidence)
                } else { update(definition.id, nil) }
            }
        } label: {
            HStack(spacing: 8) {
                Text(label)
                Spacer(minLength: 4)
                Text(display(evidence))
                    .foregroundStyle(WearStyle.editorialSecondary)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(WearStyle.editorialAccent)
                    .accessibilityHidden(true)
            }
            .font(.subheadline)
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityValue(display(evidence))
        .accessibilityIdentifier("ontology-attribute-\(definition.id)")
    }

    private func display(_ evidence: OntologyAttributeEvidence?) -> String {
        guard let evidence else { return english ? "Unknown" : "Necunoscut" }
        let label: String
        switch evidence.value {
        case .choice(let item): label = GarmentOntologyUI.choiceLabel(item, english: english)
        case .choices(let list): label = list.map { GarmentOntologyUI.choiceLabel($0, english: english) }.joined(separator: ", ")
        case .level(let level): label = GarmentOntologyUI.levelLabel(level, english: english)
        case .boolean(let value): label = english ? (value ? "Yes" : "No") : (value ? "Da" : "Nu")
        case .millimeters(let value): label = "\(value.formatted()) mm"
        case .fiberBlend(let items):
            label = items.map {
                "\($0.percentage.formatted())% \(GarmentOntologyUI.choiceLabel($0.fiberID, english: english))"
            }.joined(separator: ", ")
        }
        if evidence.source == .gemini { return label + " · Gemini" }
        if evidence.source == .marqo { return label + " · Marqo" }
        return evidence.source.isPhotoEstimate ? label + (english ? " · Suggested" : " · Sugerat") : label
    }
}

private struct EditableFiber: Identifiable {
    let id = UUID()
    var fiber = ""
    var percent = ""
}

private struct OntologyAttributeSetting: View {
    let definition: OntologyAttributeDefinition
    let english: Bool
    let apply: (OntologyAttributeValue?) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var choices: Set<String>
    @State private var decimal: String
    @State private var fibers: [EditableFiber]

    init(definition: OntologyAttributeDefinition, incoming: OntologyAttributeValue?, english: Bool,
         apply: @escaping (OntologyAttributeValue?) -> Void) {
        self.definition = definition
        self.english = english
        self.apply = apply
        var selected: Set<String> = []
        var number = ""
        var composition: [EditableFiber] = []
        switch incoming {
        case .choice(let id): selected = [id]
        case .choices(let ids): selected = Set(ids)
        case .level(let level): selected = [String(level)]
        case .boolean(let isOn): selected = [String(isOn)]
        case .millimeters(let mm): number = mm.formatted()
        case .fiberBlend(let items): composition = items.map { .init(fiber: $0.fiberID, percent: $0.percentage.formatted()) }
        case nil: break
        }
        self._choices = State(initialValue: selected)
        self._decimal = State(initialValue: number)
        self._fibers = State(initialValue: composition)
    }

    private var options: [(String, String)] {
        switch definition.kind {
        case .choice, .choices:
            return definition.values.map { ($0, GarmentOntologyUI.choiceLabel($0, english: english)) }
        case .level: return (0...3).map { (String($0), GarmentOntologyUI.levelLabel($0, english: english)) }
        case .boolean: return [("true", english ? "Yes" : "Da"), ("false", english ? "No" : "Nu")]
        case .millimeters, .fiberBlend: return []
        }
    }

    private var editorValue: OntologyAttributeValue? {
        switch definition.kind {
        case .choice: return choices.first.map(OntologyAttributeValue.choice)
        case .choices: return !choices.isEmpty ? .choices(definition.values.filter(choices.contains)) : nil
        case .level: return choices.first.flatMap(Int.init).map(OntologyAttributeValue.level)
        case .boolean: return choices.first.flatMap(Bool.init).map(OntologyAttributeValue.boolean)
        case .millimeters: return parse(decimal).map(OntologyAttributeValue.millimeters)
        case .fiberBlend:
            guard !fibers.isEmpty else { return nil }
            let items = fibers.compactMap { row -> OntologyFiberComponent? in
                guard !row.fiber.isEmpty, let percent = parse(row.percent) else { return nil }
                return OntologyFiberComponent(fiberID: row.fiber, percentage: percent)
            }
            return items.count == fibers.count ? .fiberBlend(items) : nil
        }
    }

    private var valid: Bool {
        guard let editorValue else { return false }
        return definition.accepts(OntologyAttributeEvidence(value: editorValue, source: .userConfirmed))
    }

    private func parse(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SmartImportCard {
                    Button(english ? "Leave unknown" : "Lasă necunoscut") { apply(nil); dismiss() }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("ontology-attribute-unknown")
                    switch definition.kind {
                    case .choice, .choices, .level, .boolean:
                        ForEach(options, id: \.0) { id, title in
                            Button {
                                if definition.kind == .choices {
                                    if choices.contains(id) { choices.remove(id) } else { choices.insert(id) }
                                } else { choices = [id] }
                            } label: {
                                HStack {
                                    Text(title)
                                    Spacer(minLength: 4)
                                    if choices.contains(id) { Image(systemName: "checkmark").accessibilityHidden(true) }
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(choices.contains(id) ? .isSelected : [])
                            .accessibilityIdentifier("ontology-value-\(id)")
                        }
                    case .millimeters:
                        TextField(english ? "Millimeters" : "Milimetri", text: $decimal)
                            .keyboardType(.decimalPad)
                            .frame(minHeight: 44)
                    case .fiberBlend:
                        Text(english ? "Use the garment label. Enter percentages totaling 100%."
                                     : "Folosește eticheta piesei. Procentele trebuie să însumeze 100%.")
                            .font(.caption)
                            .foregroundStyle(WearStyle.editorialSecondary)
                        ForEach($fibers) { $fiber in
                            VStack(alignment: .leading, spacing: 2) {
                                Picker(english ? "Fiber" : "Fibră", selection: $fiber.fiber) {
                                    Text(english ? "Choose" : "Alege").tag("")
                                    ForEach(definition.values, id: \.self) { id in
                                        Text(GarmentOntologyUI.choiceLabel(id, english: english)).tag(id)
                                    }
                                }
                                .frame(minHeight: 44)
                                TextField(english ? "Percentage" : "Procent", text: $fiber.percent)
                                    .keyboardType(.decimalPad)
                                    .frame(minHeight: 44)
                                let id = fiber.id
                                Button(english ? "Remove fiber" : "Elimină fibra", role: .destructive) {
                                    fibers.removeAll { $0.id == id }
                                }
                                .frame(minHeight: 44)
                            }
                            Divider()
                        }
                        Button(english ? "Add fiber" : "Adaugă fibră", systemImage: "plus") {
                            fibers.append(.init())
                        }
                        .frame(minHeight: 44)
                        .disabled(fibers.count >= min(definition.values.count, 12))
                    }
                }
                Button(english ? "Apply detail" : "Aplică detaliul") { apply(editorValue); dismiss() }
                    .buttonStyle(WearButton(editorial: true))
                    .disabled(!valid)
                    .accessibilityIdentifier("ontology-attribute-apply")
            }
            .padding(WearStyle.gutter)
        }
        .background(WearStyle.editorialCanvas)
        .foregroundStyle(WearStyle.editorialInk)
        .navigationTitle(english ? definition.labels.en : definition.labels.ro)
        .navigationBarTitleDisplayMode(.inline)
    }
}
