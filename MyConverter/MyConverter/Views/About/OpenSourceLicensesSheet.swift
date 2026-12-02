import SwiftUI

struct OpenSourceLicensesSheet: View {
    @Binding var isPresented: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                LiquidGlassCanvasBackdrop(
                    primaryTint: LiquidGlassBrandPalette.cobaltTop,
                    secondaryTint: LiquidGlassBrandPalette.tealTop
                )
                .equatable()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        #if os(macOS)
                        licenseCard(
                            title: "FFmpeg",
                            description: "This app bundles an LGPL-only FFmpeg 9.1 build with permissive static codec libraries.",
                            licenseSummary: "License: GNU Lesser General Public License v2.1 or later.",
                            links: [
                                ("FFmpeg Project", "https://ffmpeg.org"),
                                ("GNU LGPL v2.1 Text", "https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html")
                            ]
                        )
                        #else
                        licenseCard(
                            title: "FFmpeg",
                            description: "This app uses LGPL-licensed FFmpeg libraries via FFmpeg-iOS for in-process media conversion.",
                            licenseSummary: "License: GNU Lesser General Public License v2.1 or later.",
                            links: [
                                ("FFmpeg Project", "https://ffmpeg.org"),
                                ("GNU LGPL v2.1 Text", "https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html")
                            ]
                        )
                        #endif

                        #if os(macOS)
                        licenseCard(
                            title: "Bundled Audio & Video Codec Libraries",
                            description: "The macOS FFmpeg binary statically links LAME (libmp3lame) under LGPL v2+, BSD-licensed codec libraries including libopus, libogg, libvorbis, libwebp, libvpx, dav1d, and SVT-AV1, and zimg (WTFPL).",
                            licenseSummary: "Licenses: GNU LGPL v2+ (LAME), BSD 2-Clause / 3-Clause (Xiph, WebM, VideoLAN, AOMedia), and WTFPL (zimg).",
                            links: [
                                ("LAME Project (LGPL)", "https://lame.sourceforge.io"),
                                ("Xiph.Org Foundation (Opus, Ogg, Vorbis)", "https://xiph.org"),
                                ("WebM Project (libvpx, libwebp)", "https://www.webmproject.org"),
                                ("VideoLAN dav1d", "https://code.videolan.org/videolan/dav1d"),
                                ("AOMedia SVT-AV1", "https://gitlab.com/AOMediaCodec/SVT-AV1"),
                                ("zimg (WTFPL)", "https://github.com/sekrit-twc/zimg")
                            ]
                        )
                        #endif

                        #if os(iOS)
                        licenseCard(
                            title: "FFmpeg-iOS",
                            description: "The iPad and iPhone app uses the FFmpeg-iOS and FFmpeg-iOS-Support packages to invoke FFmpeg in-process.",
                            licenseSummary: "License: GNU Lesser General Public License v2.1 or later.",
                            links: [
                                ("FFmpeg-iOS Package", "https://github.com/kewlbear/FFmpeg-iOS"),
                                ("FFmpeg-iOS-Support Package", "https://github.com/kewlbear/FFmpeg-iOS-Support")
                            ]
                        )
                        #endif

                        Text("The bundled ffmpeg binary is validated during build to reject GPL-enabled configurations.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4)
                            .padding(.top, 2)
                    }
                    .padding(22)
                    .frame(maxWidth: 720, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .navigationTitle("Open Source Licenses")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        isPresented = false
                    }
                    .buttonStyle(.glassProminent)
                    .tint(LiquidGlassBrandPalette.cobaltTop)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        #if os(macOS)
        .frame(minWidth: 540, minHeight: 440)
        #else
        .frame(minHeight: 420)
        #endif
    }

    @ViewBuilder
    private func licenseCard(
        title: LocalizedStringKey,
        description: LocalizedStringKey,
        licenseSummary: LocalizedStringKey,
        links: [(label: LocalizedStringKey, urlString: String)]
    ) -> some View {
        LiquidGlassSurfaceCard(
            tint: LiquidGlassBrandPalette.cobaltTop,
            secondaryTint: LiquidGlassBrandPalette.tealTop,
            cornerRadius: 20,
            contentPadding: 18
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.headline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)

                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(licenseSummary)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary.opacity(0.86))
                    .fixedSize(horizontal: false, vertical: true)

                LiquidGlassHairlineDivider()
                    .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                        if let url = URL(string: link.urlString) {
                            InteractiveLicenseLinkRow(label: link.label, url: url)
                        }
                    }
                }
            }
        }
    }
}

private struct InteractiveLicenseLinkRow: View {
    let label: LocalizedStringKey
    let url: URL

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Link(destination: url) {
            HStack(spacing: 6) {
                Text(label)
                    .font(.subheadline.weight(.medium))
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right")
                    .font(.caption2.weight(.semibold))
                    .offset(x: isHovered && !reduceMotion ? 2 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isHovered {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(
                            colorScheme == .dark
                                ? Color.white.opacity(0.065)
                                : Color.black.opacity(0.04)
                        )
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        #if os(macOS)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        #endif
    }
}
