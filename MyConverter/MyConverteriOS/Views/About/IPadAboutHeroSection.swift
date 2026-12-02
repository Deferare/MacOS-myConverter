#if os(iOS)
import SwiftUI

struct IPadAboutHeroSection: View {
    let appVersionText: String

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var iconSize: CGFloat {
        horizontalSizeClass == .compact
            ? IPadAboutThemeMetrics.compactHeroIconSize
            : IPadAboutThemeMetrics.heroIconSize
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
        InteractiveAboutAppIcon(size: iconSize) {
            if let appIconImage = IOSAppIconProvider.primaryIconImage() {
                Image(uiImage: appIconImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                MorphingLensAppMark(size: iconSize)
            }
        }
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
