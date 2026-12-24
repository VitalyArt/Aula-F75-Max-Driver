import Foundation

/// One row in the sidebar. The sidebar list and the detail `switch` in
/// `ContentView` are both driven by this enum, so adding a page means adding
/// a case here and a view for it.
enum SidebarPage: String, CaseIterable, Identifiable, Hashable {
    case home
    case lighting
    case screen
    case performance
    case settings
    case diagnostics
    case activityLog
    case guide
    case keymap

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return L10n.text("Overview")
        case .lighting: return L10n.text("Lighting")
        case .screen: return L10n.text("Screen")
        case .performance: return L10n.text("Response & Sleep")
        case .settings: return L10n.text("Settings")
        case .diagnostics: return L10n.text("Diagnostics")
        case .activityLog: return L10n.text("Activity Log")
        case .guide: return L10n.text("guide.title")
        case .keymap: return L10n.text("Keys")
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "house"
        case .lighting: return "sparkles"
        case .screen: return "display"
        case .performance: return "speedometer"
        case .settings: return "gearshape"
        case .diagnostics: return "stethoscope"
        case .activityLog: return "list.bullet.rectangle"
        case .guide: return "book.closed"
        case .keymap: return "keyboard"
        }
    }

    static let mainPages: [SidebarPage] = [.home, .lighting, .keymap, .screen, .performance]
    static let helpPages: [SidebarPage] = [.guide, .diagnostics, .activityLog]

    var sidebarItem: SidebarPage {
        Self.helpPages.contains(self) ? .guide : self
    }

    var sidebarTitle: String { self == .guide ? L10n.text("Help") : title }
}
