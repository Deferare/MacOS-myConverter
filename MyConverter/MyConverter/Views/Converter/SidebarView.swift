import SwiftUI

struct SidebarTabStatus: Equatable {
    let fileCount: Int
    let isConverting: Bool
}

struct SidebarView: View {
    @Binding var selectedTab: ConverterTab
    let statusByKind: [ContentViewModel.MediaKind: SidebarTabStatus]
    var studioStatus: SidebarTabStatus = SidebarTabStatus(fileCount: 0, isConverting: false)

    @Environment(\.colorScheme) private var colorScheme

    private var sidebarSelectionTint: Color {
        if selectedTab == .studio {
            return StudioWorkspaceView.studioPrimaryTint
        }
        return selectedTab.mediaKind?.liquidGlassTint ?? LiquidGlassBrandPalette.cobaltTop
    }

    var body: some View {
        List(selection: $selectedTab) {
            Section("Media") {
                sidebarTabItems(for: ConverterTab.mediaTabs)
            }

            Section("App") {
                sidebarTabItems(for: ConverterTab.appTabs)
            }
        }
        .listStyle(.sidebar)
        .tint(sidebarSelectionTint)
        .navigationTitle("MyConverter")
        .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 272)
    }

    @ViewBuilder
    private func sidebarTabItems(for tabs: [ConverterTab]) -> some View {
        ForEach(tabs) { tab in
            let status: SidebarTabStatus? = if tab == .studio {
                studioStatus
            } else {
                tab.mediaKind.flatMap { statusByKind[$0] }
            }
            let isSelected = selectedTab == tab
            let badgeCount = (status?.isConverting == false) ? (status?.fileCount ?? 0) : 0

            HStack(spacing: 8) {
                Label {
                    Text(tab.title)
                        .font(.body.weight(.medium))
                } icon: {
                    Image(systemName: tab.systemImage)
                        .foregroundStyle(iconColor(for: tab, isSelected: isSelected))
                }

                if status?.isConverting == true {
                    Spacer(minLength: 6)
                    ProgressView()
                        .controlSize(.mini)
                }
            }
            .padding(.vertical, 2)
            .badge(badgeCount)
            .tag(tab)
        }
    }

    private func iconColor(for tab: ConverterTab, isSelected: Bool) -> Color {
        if isSelected {
            return .primary
        }
        if tab == .studio {
            return StudioWorkspaceView.accessibleTint(for: colorScheme)
        }
        if let kind = tab.mediaKind {
            return kind.accessibleTint(for: colorScheme)
        }
        return .secondary
    }
}
