#if os(iOS)
import SwiftUI

struct IOSRegularRootContent: View {
    let viewModel: ContentViewModel
    @Binding var selectedTab: ConverterTab
    @State private var tabActivationTokens: [ContentViewModel.MediaKind: Int] = [:]

    private var activeTint: Color {
        selectedTab.mediaKind?.liquidGlassTint ?? LiquidGlassBrandPalette.cobaltTop
    }

    private func badgeCount(for kind: ContentViewModel.MediaKind) -> Int {
        kind.mediaStateSnapshot(in: viewModel).selectedFileCount
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            TabSection("Media") {
                Tab(ConverterTab.video.title, systemImage: ConverterTab.video.systemImage, value: ConverterTab.video) {
                    NavigationStack {
                        IPadMediaConverterView(
                            kind: .video,
                            viewModel: viewModel,
                            tabActivationToken: tabActivationTokens[.video, default: 0]
                        )
                    }
                }
                .badge(badgeCount(for: .video))

                Tab(ConverterTab.audio.title, systemImage: ConverterTab.audio.systemImage, value: ConverterTab.audio) {
                    NavigationStack {
                        IPadMediaConverterView(
                            kind: .audio,
                            viewModel: viewModel,
                            tabActivationToken: tabActivationTokens[.audio, default: 0]
                        )
                    }
                }
                .badge(badgeCount(for: .audio))

                Tab(ConverterTab.image.title, systemImage: ConverterTab.image.systemImage, value: ConverterTab.image) {
                    NavigationStack {
                        IPadMediaConverterView(
                            kind: .image,
                            viewModel: viewModel,
                            tabActivationToken: tabActivationTokens[.image, default: 0]
                        )
                    }
                }
                .badge(badgeCount(for: .image))
            }

            TabSection("App") {
                Tab(ConverterTab.about.title, systemImage: ConverterTab.about.systemImage, value: ConverterTab.about) {
                    NavigationStack {
                        IPadAboutView()
                    }
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabBarMinimizeBehavior(.onScrollDown)
        .tint(activeTint)
        .sensoryFeedback(.selection, trigger: selectedTab)
        .onChange(of: selectedTab) { _, newTab in
            guard let kind = newTab.mediaKind else { return }
            tabActivationTokens[kind, default: 0] += 1
        }
    }
}
#endif
