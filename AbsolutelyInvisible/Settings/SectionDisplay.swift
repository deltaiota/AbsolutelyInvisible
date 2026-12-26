import Luminare
import SwiftUI

private extension DisplayPolicy {
    static let conditions: [Self] = [.whenAppearing, .temporarily, .foreground, .running, .externalDisplay]
    var smart: Bool { Self.conditions.contains(self) }
}

extension SettingsView {
    @ViewBuilder
    func displaySettings(_ section: BarSection) -> some View {
        let policy = policyBinding(for: section)
        let smart = section.policy.smart
        let timed = section.policy.conditional || section.policy == .temporarily
        let mode = Binding<DisplayPolicy?>(
            get: { policy.wrappedValue.smart ? nil : policy.wrappedValue },
            set: { value in
                if let value {
                    policy.wrappedValue = value
                } else if !policy.wrappedValue.smart {
                    policy.wrappedValue = .whenAppearing
                }
            }
        )
        displayRow(settingsText("Display"), selection: mode) {
            Text(policyTitle(.always)).tag(DisplayPolicy.always as DisplayPolicy?)
            Text(policyTitle(.onDemand)).tag(DisplayPolicy.onDemand as DisplayPolicy?)
            Text(settingsText("Smart")).tag(nil as DisplayPolicy?)
            Text(policyTitle(.searchOnly)).tag(DisplayPolicy.searchOnly as DisplayPolicy?)
        }
        .luminareRoundingBehavior(top: true, bottom: !smart)
        if smart {
            displayRow(settingsText("Condition"), selection: policy) {
                ForEach(DisplayPolicy.conditions, id: \.self) { value in
                    Text(policyTitle(value)).tag(value)
                }
            }
            .luminareRoundingBehavior(bottom: !timed)
        }
        if section.policy == .foreground || section.policy == .running {
            TriggerApps(model: model, section: section)
        }
        if timed {
            let title = section.policy.conditional ? settingsText("Hide after leaving") : settingsText("Duration")
            displayRow(title, selection: durationBinding(for: section)) {
                ForEach(durationChoices(for: section), id: \.self) { duration in
                    Text(durationTitle(duration)).tag(duration)
                }
            }
            .luminareRoundingBehavior(bottom: true)
        }
    }

    private func displayRow(
        _ title: String,
        selection: Binding<some Hashable>,
        @ViewBuilder options: () -> some View
    ) -> some View {
        HStack {
            Text(title)
            Spacer()
            Picker(title, selection: selection, content: options)
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
        }
        .padding(10)
    }

    private func policyBinding(for section: BarSection) -> Binding<DisplayPolicy> {
        Binding(
            get: { model.sections.first(where: { $0.id == section.id })?.policy ?? section.policy },
            set: { policy in
                var updated = model.sections.first(where: { $0.id == section.id }) ?? section
                updated.policy = policy
                model.save(updated)
            }
        )
    }

    private func durationBinding(for section: BarSection) -> Binding<Int> {
        Binding(
            get: { model.sections.first(where: { $0.id == section.id })?.duration ?? section.duration },
            set: { duration in
                var updated = model.sections.first(where: { $0.id == section.id }) ?? section
                updated.duration = duration
                model.save(updated)
            }
        )
    }

    private func durationChoices(for section: BarSection) -> [Int] {
        Array(Set([5, 10, 15, 30, 60, section.duration])).sorted()
    }

    private func policyTitle(_ policy: DisplayPolicy) -> String {
        switch policy {
        case .always: settingsText("Always Visible")
        case .onDemand: settingsText("On Demand")
        case .whenAppearing: settingsText("When Appearing")
        case .temporarily: settingsText("Temporarily")
        case .foreground: settingsText("App in Foreground")
        case .running: settingsText("App Running")
        case .externalDisplay: settingsText("External Display Connected")
        case .searchOnly: settingsText("Search Only")
        }
    }

    private func durationTitle(_ duration: Int) -> String {
        if duration == 60 { return settingsText("1 minute") }
        return String.localizedStringWithFormat(settingsText("%lld seconds"), Int64(duration))
    }
}
