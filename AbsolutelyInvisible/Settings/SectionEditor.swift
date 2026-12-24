import Luminare
import SwiftUI
import TranslateKit

struct SectionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var section: BarSection
    @FocusState private var focused: Bool
    let model: Model

    init(section: BarSection, model: Model) {
        _section = State(initialValue: section)
        self.model = model
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(settingsText("Automatic Placement"))
                .font(.title2.weight(.semibold))
            LuminareSection {
                LuminareTextField(settingsText("App name or bundle identifier contains…"), text: Binding(
                    get: { section.rule }, set: { section.rule = $0 ?? "" }
                ))
                .focused($focused)
                .luminareRoundingBehavior(top: true, bottom: true)
            }
            HStack {
                Spacer()
                Button(TK.Action.cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(TK.Action.save) {
                    var updated = model.sections.first(where: { $0.id == section.id }) ?? section
                    updated.rule = section.rule.trimmingCharacters(in: .whitespacesAndNewlines)
                    model.save(updated)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .buttonStyle(.bordered)
        }
        .frame(width: 380)
        .padding(22)
        .onAppear { focused = true }
    }
}
