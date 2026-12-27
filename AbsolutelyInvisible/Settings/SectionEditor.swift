import Luminare
import SwiftUI
import TranslateKit

struct SectionEditor: View {
    @Environment(\.luminareDismiss) private var dismiss
    @State private var section: BarSection
    @State private var keywords: [String]
    @FocusState private var focused: Int?
    let model: Model

    init(section: BarSection, model: Model) {
        _section = State(initialValue: section)
        _keywords = State(initialValue: section.keywords)
        self.model = model
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(settingsText("Automatic Placement"))
                .font(.title3.weight(.semibold))
                .padding(.horizontal, 4)
            ScrollViewReader { proxy in
                ScrollView {
                    LuminareSection {
                        ForEach(keywords.indices, id: \.self) { index in
                            LuminareTextField(
                                settingsText("App name or bundle identifier contains…"),
                                text: Binding(
                                    get: { keywords[index] }, set: { keywords[index] = $0 ?? "" }
                                )
                            )
                            .focused($focused, equals: index)
                            .id(index)
                            .luminareRoundingBehavior(
                                top: index == keywords.startIndex,
                                bottom: index == keywords.index(before: keywords.endIndex)
                            )
                        }
                    }
                }
                .frame(height: CGFloat(min(4, keywords.count)) * 44)
                .onChange(of: focused) { _, index in
                    if let index { proxy.scrollTo(index) }
                }
            }
            Button(settingsText("Add Keyword")) {
                if let empty = keywords.firstIndex(where: { $0.allSatisfy(\.isWhitespace) }) {
                    focused = empty
                } else {
                    keywords.append("")
                    focused = keywords.count - 1
                }
            }
            .buttonStyle(.luminare)
            .luminareRoundingBehavior(top: true, bottom: true)
            let changes = model.placementChanges(for: draft)
            if changes.isEmpty {
                Text(settingsText("No current icons will move"))
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(changes, id: \.item.id) { change in
                            HStack {
                                Text(change.item.name).help(change.item.id)
                                Spacer()
                                Image(systemName: "arrow.right").accessibilityHidden(true)
                                Text(change.destination ?? settingsText("Always Visible"))
                                    .foregroundStyle(.secondary)
                            }
                            .lineLimit(1)
                            .frame(height: 28)
                        }
                    }
                }
                .frame(height: CGFloat(min(5, changes.count)) * 28)
            }
            HStack {
                Spacer()
                Button(TK.Action.cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(TK.Action.save) {
                    var updated = model.sections.first(where: { $0.id == section.id }) ?? section
                    updated.rule = draft.rule
                    model.save(updated)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .buttonStyle(.luminare)
            .luminareRoundingBehavior(top: true, bottom: true)
        }
        .frame(width: 380)
        .padding(12)
        .onAppear { focused = 0 }
    }

    private var draft: BarSection {
        var result = section
        result.keywords = keywords
        return result
    }
}
