import AppKit
import Luminare
import SFSafeSymbols
import SwiftUI

struct SearchView: View {
    @Bindable var session: SearchSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                Image(systemSymbol: .magnifyingglass)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField(
                    String(localized: "Search menu bar apps", table: "Search"),
                    text: $session.query,
                    prompt: Text(String(localized: "Search apps or sections", table: "Search"))
                )
                .textFieldStyle(.plain)
                .font(.system(size: 18))
                .onSubmit { session.submit() }
            }
            .padding(.horizontal, 14)
            .frame(height: SearchPanel.headerHeight)
            .overlay(alignment: .bottom) { Divider().opacity(0.45) }

            if let failure = session.failure {
                Text(failure).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading).padding(.horizontal, 10)
                    .help(failure)
            }
            if session.results.isEmpty {
                emptyState
            } else {
                results
            }
        }
        .padding(.horizontal, SearchPanel.inset)
        .padding(.bottom, SearchPanel.inset)
        .blur(radius: appeared || reduceMotion ? 0 : 6)
        .opacity(appeared || reduceMotion ? 1 : 0.35)
        .onAppear {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { appeared = true }
        }
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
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
            .onChange(of: session.selectedID, initial: true) {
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
                    .buttonStyle(.luminare)
                    .accessibilityHint(String(localized: "Settings…"))
                } else {
                    Text(String(localized: "No menu bar apps", table: "Search"))
                }
            } else if session.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(String(localized: "Search apps or sections", table: "Search"))
            } else {
                Text(String(localized: "No matches", table: "Search"))
            }
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func metadata(_ entry: SearchIndex.Entry, selected: Bool) -> some View {
        HStack(spacing: 6) {
            if !entry.item.visible {
                Image(systemSymbol: .eyeSlash)
                    .accessibilityLabel(String(localized: "Hidden", table: "Search"))
            }
            if selected, let hint = modifierHint(entry.item) {
                Text(hint).lineLimit(1).fixedSize()
            } else if let section = entry.section {
                Text(section).lineLimit(1).truncationMode(.tail).frame(maxWidth: 126, alignment: .trailing)
            }
            Image(systemSymbol: .return)
                .frame(width: 16)
                .opacity(selected ? 1 : 0)
                .accessibilityHidden(true)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    private func modifierHint(_ item: BarItem) -> String? {
        guard item.manageable, session.model.authorized, !session.model.paused else { return nil }
        if session.modifiers == .option { return String(localized: "Show Temporarily") + " ⌥" }
        guard session.modifiers == .command, !session.model.isSearchOnly(item) else { return nil }
        return (session.model.isPinned(item) ? String(localized: "Unpin") : String(
            localized: "Pin Visible"
        )) + " ⌘"
    }

    private func row(_ entry: SearchIndex.Entry) -> some View {
        let item = entry.item
        let selected = session.selectedID == item.id
        return Button { session.open(item) } label: {
            HStack(spacing: 10) {
                if let icon = session.model.icon(for: item) {
                    Image(nsImage: icon).resizable().scaledToFit().frame(width: 26, height: 26)
                } else {
                    Image(systemSymbol: .appDashed).font(.title2).frame(width: 26)
                }
                Text(item.name).fontWeight(.medium).lineLimit(1)
                Spacer(minLength: 0)
                metadata(entry, selected: selected)
                    .layoutPriority(1)
            }
            .padding(.horizontal, 11)
            .frame(height: SearchPanel.rowHeight)
            .background {
                if selected {
                    MenuSelectionHighlight()
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.12), value: selected)
        .focusable(false)
        .help([item.name, entry.section, item.id].compactMap { $0 }.joined(separator: " · "))
        .contextMenu {
            if item.manageable, session.model.authorized, !session.model.paused {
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
