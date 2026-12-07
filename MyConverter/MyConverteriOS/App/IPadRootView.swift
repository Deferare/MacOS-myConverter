#if os(iOS)
import SwiftUI

struct IOSRegularRootContent: View {
    let viewModel: ContentViewModel
    @Binding var selectedTab: ConverterTab
    @State private var tabActivationTokens: [ConverterTab: Int] = [:]
    @State private var hasTriggeredInitialTabReaction = false

    private var activeTint: Color {
        if selectedTab == .studio {
            return StudioWorkspaceView.studioPrimaryTint
        }
        return selectedTab.mediaKind?.liquidGlassTint ?? LiquidGlassBrandPalette.cobaltTop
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

                if ConverterTab.isStudioSupported {
                    Tab(ConverterTab.studio.title, systemImage: ConverterTab.studio.systemImage, value: ConverterTab.studio) {
                        NavigationStack {
                            StudioWorkspaceView(
                                model: viewModel.studioModel,
                                tabActivationToken: tabActivationTokens[.studio, default: 0]
                            )
                        }
                    }
                    .badge(viewModel.studioModel.attachedURLs.count)
                }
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
        .task {
            guard !hasTriggeredInitialTabReaction else { return }
            hasTriggeredInitialTabReaction = true
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled, selectedTab.mediaKind != nil || selectedTab == .studio else { return }
            guard tabActivationTokens[selectedTab, default: 0] == 0 else { return }
            tabActivationTokens[selectedTab, default: 0] += 1
        }
        .onChange(of: selectedTab) { _, newTab in
            guard newTab.mediaKind != nil || newTab == .studio else { return }
            tabActivationTokens[newTab, default: 0] += 1
        }
    }
}
#endif
