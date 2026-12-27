import Luminare
import SwiftUI

struct SectionIconPicker: View {
    let section: BarSection
    let model: Model
    @State private var presented = false

    private static let symbols = [
        "bell", "square.grid.2x2", "eye.slash", "eye", "timer", "folder",
        "star", "heart", "bookmark", "flag", "pin", "tag",
        "briefcase", "hammer", "terminal", "wrench.and.screwdriver", "gearshape", "cpu",
        "network", "wifi", "cloud", "lock", "shield", "bolt",
        "house", "moon", "music.note", "headphones", "camera", "gamecontroller"
    ]

    var body: some View {
        Button { presented.toggle() } label: {
            Image(systemName: section.symbol)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.luminareIcon(isActive: presented))
        .help(settingsText("Change Icon"))
        .accessibilityLabel(String(format: settingsText("Change icon for %@"), section.name))
        .popover(isPresented: $presented) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 4), count: 6), spacing: 4) {
                ForEach(Self.symbols, id: \.self) { symbol in
                    Button {
                        presented = false
                        guard var current = model.sections.first(where: { $0.id == section.id }),
                              current.symbol != symbol else { return }
                        current.symbol = symbol
                        model.save(current)
                    } label: {
                        Image(systemName: symbol)
                            .font(.system(size: 15))
                            .foregroundStyle(section.symbol == symbol ? Color.accentColor : .primary)
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                            .overlay {
                                if section.symbol == symbol {
                                    RoundedRectangle(cornerRadius: 6)
                                        .strokeBorder(.tint, lineWidth: 1.5)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(section.symbol == symbol ? .isSelected : [])
                }
            }
            .frame(width: 212)
            .padding(10)
        }
    }
}
