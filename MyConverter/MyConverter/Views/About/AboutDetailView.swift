import AppKit
import SwiftUI

struct AboutDetailView: View {
    @State private var isShowingOpenSourceLicenses = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            LiquidGlassCanvasBackdrop(
                primaryTint: LiquidGlassBrandPalette.cobaltTop,
                secondaryTint: LiquidGlassBrandPalette.tealTop
            )
            .equatable()

            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 16) {
                    aboutHeroCard

                    AboutInfoSection(
                        onOpenLicenses: {
                            isShowingOpenSourceLicenses = true
                        }
                    )

                    Text("Built with SwiftUI & FFmpeg")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 6)
                }
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 28)
                .frame(maxWidth: 780)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("About")
        .backgroundExtensionEffect()
        .sheet(isPresented: $isShowingOpenSourceLicenses) {
            OpenSourceLicensesSheet(
                isPresented: $isShowingOpenSourceLicenses
            )
        }
        .tint(LiquidGlassBrandPalette.cobaltTop)
    }

    private var aboutHeroCard: some View {
        AboutPanelCard(contentPadding: 24) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 22) {
                    heroIcon
                    heroDetails
                    Spacer(minLength: 0)
                }

                VStack(alignment: .leading, spacing: 18) {
                    heroIcon
                    heroDetails
                }
            }
        }
    }

    private var heroIcon: some View {
        Group {
            if let image = NSImage(named: "AppIcon") {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
            } else {
                MorphingLensAppMark(size: 100)
            }
        }
        .frame(width: 100, height: 100)
        .background {
            HStack(spacing: -12) {
                Circle()
                    .fill(LiquidGlassBrandPalette.cobaltTop.opacity(colorScheme == .dark ? 0.24 : 0.12))
                    .frame(width: 62, height: 62)
                    .blur(radius: 20)

                Circle()
                    .fill(LiquidGlassBrandPalette.tealTop.opacity(colorScheme == .dark ? 0.22 : 0.12))
                    .frame(width: 62, height: 62)
                    .blur(radius: 20)
            }
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.10), radius: 14, y: 7)
        .accessibilityHidden(true)
    }

    private var heroDetails: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("MyConverter")
                .font(.system(size: 28, weight: .bold, design: .rounded))

            Text("Personal Media Tool")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 10) {
                    versionBadge
                    heroTagline
                }

                VStack(alignment: .leading, spacing: 6) {
                    versionBadge
                    heroTagline
                }
            }
            .padding(.top, 2)
        }
    }

    private var versionBadge: some View {
        Text(appVersionText)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .glassEffect(.regular.interactive(false), in: Capsule())
    }

    private var heroTagline: some View {
        Text("Built for fast local media conversion")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var appVersionText: String {
        guard let shortVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              !shortVersion.isEmpty else {
            return String(localized: "Version")
        }
        return String(localized: "Version \(shortVersion)")
    }
}
