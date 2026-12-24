import Luminare
import SwiftUI
import TranslateKit

struct SectionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var section: BarSection
    @State private var smart: Bool
    @FocusState private var focused: Bool
    let model: Model

    init(section: BarSection, model: Model) {
        _section = State(initialValue: section)
        _smart = State(initialValue: !section.rule.isEmpty)
        self.model = model
    }

    private var draft: BarSection {
        var value = section
        value.name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
        value.rule = smart ? value.rule.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        return value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(
                model.sections.contains { $0.id == section.id }
                    ? settingsText("Edit Section") : settingsText("New Section")
            )
            .font(.title2.weight(.semibold))
            Picker(settingsText("Kind"), selection: $smart) {
                Text(settingsText("Custom")).tag(false)
                Text(settingsText("Smart")).tag(true)
            }
            .labelsHidden().pickerStyle(.segmented)
            LuminareSection {
                LuminareTextField(settingsText("Section Name"), text: Binding(
                    get: { section.name }, set: { section.name = $0 ?? "" }
                ))
                .focused($focused)
                .luminareRoundingBehavior(top: true, bottom: !smart)
                if smart {
                    LuminareTextField(settingsText("App name or bundle identifier contains…"), text: Binding(
                        get: { section.rule }, set: { section.rule = $0 ?? "" }
                    ))
                    .luminareRoundingBehavior(bottom: true)
                }
            }
            LuminareSection {
                LuminareToggle(settingsText("Show in Menu Bar"), isOn: Binding(
                    get: { !section.collapsed }, set: { section.collapsed = !$0 }
                ))
                .luminareRoundingBehavior(top: true)
                LuminareToggle(settingsText("Show newly appearing items"), isOn: $section.transient)
                    .luminareRoundingBehavior(bottom: true)
            }
            HStack {
                Spacer()
                Button(TK.Action.cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(TK.Action.save) {
                    model.save(draft)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.name.isEmpty || (smart && draft.rule.isEmpty))
            }
            .buttonStyle(.bordered)
        }
        .frame(width: 380)
        .padding(22)
        .onAppear { focused = true }
    }
}
