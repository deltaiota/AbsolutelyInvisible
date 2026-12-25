import AppKit
import Luminare
import SFSafeSymbols
import SwiftUI

struct SearchView: View {
    @Bindable var session: SearchSession

    var body: some View {
        VStack(spacing: 0) {
            LuminareSearchField(
                String(localized: "Search menu bar apps", table: "Search"),
                text: $session.query,
                prompt: Text(String(localized: "Search apps or sections", table: "Search"))
            )
            .font(.system(size: 16))
            .luminareMinHeight(36)
            .luminareCornerRadius(11)
            .luminareRoundingBehavior(top: true, bottom: true)
            .onSubmit { session.submit() }
            .frame(height: SearchPanel.headerHeight)

            if session.results.isEmpty {
                emptyState
            } else {
                results
            }
        }
        .padding(.horizontal, SearchPanel.inset)
        .padding(.bottom, SearchPanel.inset)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .onChange(of: session.model.items) { session.refresh() }
        .onChange(of: session.model.sections) { session.refresh() }
    }

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(session.results) { entry in
                        row(entry)
                            .id(entry.id)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: session.selectedID) {
                if let id = session.selectedID { proxy.scrollTo(id) }
            }
            .onChange(of: session.query) {
                if let first = session.results.first { proxy.scrollTo(first.id, anchor: .top) }
            }
        }
    }

    private var emptyState: some View {
        Group {
            if session.model.items.isEmpty {
                if let message = session.model.error {
                    Button { SettingsController.shared.show(session.model) } label: {
                        HStack {
                            Text(message).lineLimit(2)
                            Image(systemSymbol: .chevronRight)
                        }
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(String(localized: "No menu bar apps", table: "Search"))
                }
            } else if session.query.isEmpty {
                Text(String(localized: "Search apps or sections", table: "Search"))
            } else {
                Text(String(localized: "No matches", table: "Search"))
            }
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ entry: SearchIndex.Entry) -> some View {
        let item = entry.item
        let selected = session.selectedID == item.id
        return Button { session.open(item) } label: {
            HStack(spacing: 9) {
                if let icon = session.model.icon(for: item) {
                    Image(nsImage: icon).resizable().scaledToFit().frame(width: 26, height: 26)
                } else {
                    Image(systemSymbol: .appDashed).font(.title2).frame(width: 26)
                }
                Text(item.name).fontWeight(.medium).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    if !item.visible {
                        Image(systemSymbol: .eyeSlash)
                            .accessibilityLabel(String(localized: "Hidden", table: "Search"))
                    }
                    if let section = entry.section { Text(section).lineLimit(1) }
                    if selected { Image(systemSymbol: .return).accessibilityHidden(true) }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: SearchPanel.rowHeight)
            .contentShape(Rectangle())
            .background(selected ? Color.primary.opacity(0.1) : .clear, in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityHint(item.id)
        .contextMenu {
            if item.manageable {
                Button(String(localized: "Show Temporarily")) { session.open(item, action: .reveal) }
                    .keyboardShortcut(.return, modifiers: .option)
                if !session.model.isSearchOnly(item) {
                    Button(
                        session.model
                            .isPinned(item) ? String(localized: "Unpin") : String(localized: "Pin Visible")
                    ) {
                        session.open(item, action: .pin)
                    }
                    .keyboardShortcut(.return, modifiers: .command)
                }
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onContinuousHover { phase in
            if case .active = phase { session.hover(item.id) }
        }
    }
}
