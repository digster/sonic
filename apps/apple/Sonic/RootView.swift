import SwiftUI

/// The places in the sidebar, as the plan's Mac window draws them: the phone's
/// tabs become sidebar items, and followed shows are listed below them.
enum SidebarItem: String, CaseIterable, Identifiable {
    case home
    case upNext
    case saved
    case downloads

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .home: "Home"
        case .upNext: "Up Next"
        case .saved: "Saved"
        case .downloads: "Downloads"
        }
    }

    var systemImage: String {
        switch self {
        case .home: "house"
        case .upNext: "text.line.first.and.arrowtriangle.forward"
        case .saved: "bookmark"
        case .downloads: "arrow.down.circle"
        }
    }
}

/// One window holding the library, the episodes and (from phase 2) the player bar.
struct RootView: View {
    @State private var selection: SidebarItem? = .home

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(SidebarItem.allCases) { item in
                    Label(item.title, systemImage: item.systemImage)
                        .tag(item)
                }
                Section("Shows") {
                    Text("Followed shows appear here.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220)
        } detail: {
            if let selection {
                ContentUnavailableView(
                    selection.title, systemImage: selection.systemImage,
                    description: Text("This screen arrives with the Mac MVP (phase 2)."))
            } else {
                ContentUnavailableView("Choose a place in the sidebar", systemImage: "sidebar.left")
            }
        }
    }
}

#Preview {
    RootView()
        .frame(width: 900, height: 600)
}
