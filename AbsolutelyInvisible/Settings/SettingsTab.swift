import Luminare
import SFSafeSymbols
import SwiftUI

enum SettingsTab: LuminareTabItem {
    case sections, general, about

    var id: Self { self }
    var title: String {
        switch self {
        case .sections: settingsText("Sections")
        case .general: settingsText("General")
        case .about: settingsText("About")
        }
    }

    var icon: some View {
        let style: (SFSymbol, Color) = switch self {
        case .sections: (.rectangleSplit3x1Fill, .indigo)
        case .general: (.gearshapeFill, .gray)
        case .about: (.infoCircleFill, .blue)
        }
        return RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(style.1.gradient)
            .overlay {
                Image(systemSymbol: style.0)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 22, height: 22)
    }
}
