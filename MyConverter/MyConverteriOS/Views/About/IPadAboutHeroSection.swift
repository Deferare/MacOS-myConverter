#if os(iOS)
import SwiftUI

struct IPadAboutHeroSection: View {
    let appVersionText: String

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme

    private var iconSize: CGFloat {
        horizontalSizeClass == .compact
            ? IPadAboutThemeMetrics.compactHeroIconSize
            : IPadAboutThemeMetrics.heroIconSize
    }

    private var iconCornerRadius: CGFloat {
        iconSize * 0.225
    }

    var body: some View {
        IPadAboutPanelCard(contentPadding: horizontalSizeClass == .compact ? 20 : 24) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 22) {
                    heroIcon
                    heroDetails
                    Spacer(minLength: 0)
                }

                VStack(alignment: .leading, spacing: 16) {
                    heroIcon
                    heroDetails
                }
            }
        }
    }

    private var heroIcon: some View {
        Group {
            if let appIconImage = IOSAppIconProvider.primaryIconImage() {
                Image(uiImage: appIconImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: iconCornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: iconCornerRadius, style: .continuous)
                            .strokeBorder(.white.opacity(colorScheme == .dark ? 0.14 : 0.80), lineWidth: 1)
                    )
            } else {
                MorphingLensAppMark(size: iconSize)
            }
        }
        .frame(width: iconSize, height: iconSize)
        .background {
            HStack(spacing: -12) {
                Circle()
                    .fill(LiquidGlassBrandPalette.cobaltTop.opacity(colorScheme == .dark ? 0.24 : 0.12))
                    .frame(width: iconSize * 0.62, height: iconSize * 0.62)
                    .blur(radius: 20)

                Circle()
                    .fill(LiquidGlassBrandPalette.tealTop.opacity(colorScheme == .dark ? 0.22 : 0.12))
                    .frame(width: iconSize * 0.62, height: iconSize * 0.62)
                    .blur(radius: 20)
            }
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.10), radius: 14, y: 7)
        .accessibilityHidden(true)
    }

    private var heroDetails: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("MyConverter")
                .font(.system(size: horizontalSizeClass == .compact ? 24 : 28, weight: .bold, design: .rounded))

            Text("Personal Media Tool")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    versionBadge
                    tagline
                }

                VStack(alignment: .leading, spacing: 6) {
                    versionBadge
                    tagline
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

    private var tagline: some View {
        Text("Built for fast local media conversion")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
#endif
