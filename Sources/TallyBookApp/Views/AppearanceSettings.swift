import SwiftUI
import AppKit

enum AppAppearance: String, CaseIterable, Identifiable {
    // Keep the existing stored values so earlier preferences continue to work.
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    var id: String { rawValue }

    var nativeAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    var detail: String {
        switch self {
        case .system: return "Follows your Mac’s appearance, including automatic changes."
        case .light: return "Always use Tally Book’s light appearance."
        case .dark: return "Always use Tally Book’s dark appearance."
        }
    }
}

struct AppearanceSettings: View {
    @AppStorage("tallybook.appearance") private var appearance = AppAppearance.system

    var body: some View {
        TallyBookCard {
            VStack(alignment: .leading, spacing: 18) {
                SectionHeading(title: "Appearance", subtitle: "Make yourself comfortable. Applies to every environment on this Mac.")
                Picker("Appearance", selection: $appearance) {
                    ForEach(AppAppearance.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.large)
                .frame(maxWidth: 380)
                .accessibilityHint("Choose System to follow your Mac, or always use Light or Dark.")
                Text(appearance.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(TallyBookTheme.secondary)
            }
        }
    }
}
