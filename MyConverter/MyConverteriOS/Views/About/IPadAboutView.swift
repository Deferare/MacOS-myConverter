#if os(iOS)
import SwiftUI
import UIKit

struct IPadAboutView: View {
    @State private var isShowingLicenses = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var horizontalPadding: CGFloat {
        horizontalSizeClass == .compact
            ? IPadAboutThemeMetrics.compactHorizontalPadding
            : IPadAboutThemeMetrics.horizontalPadding
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                IPadAboutHeroSection(appVersionText: appVersionText)

                AboutInfoSection {
                    isShowingLicenses = true
                }

                Text("Built with SwiftUI & FFmpeg")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 6)
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, 12)
            .padding(.bottom, IPadAboutThemeMetrics.verticalPadding)
            .frame(maxWidth: 780)
            .frame(maxWidth: .infinity)
        }
        .background {
            IPadAboutBackground()
                .equatable()
        }
        .backgroundExtensionEffect()
        .navigationTitle("About")
        .sheet(isPresented: $isShowingLicenses) {
            OpenSourceLicensesSheet(isPresented: $isShowingLicenses)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .tint(LiquidGlassBrandPalette.cobaltTop)
    }

    private var appVersionText: String {
        guard let shortVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              !shortVersion.isEmpty else {
            return String(localized: "Version")
        }

        return String(localized: "Version \(shortVersion)")
    }
}
#endif
