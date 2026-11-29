import SwiftUI

struct OpenSourceLicensesSheet: View {
    @Binding var isPresented: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    #if os(macOS)
                    licenseSection(
                        title: "FFmpeg",
                        description: "This app bundles an LGPL-only FFmpeg 9.1 build with permissive static codec libraries.",
                        licenseSummary: "License: GNU Lesser General Public License v2.1 or later.",
                        links: [
                            ("FFmpeg Project", "https://ffmpeg.org"),
                            ("GNU LGPL v2.1 Text", "https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html")
                        ]
                    )
                    #else
                    licenseSection(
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
                    Divider()

                    licenseSection(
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
                    Divider()

                    licenseSection(
                        title: "FFmpeg-iOS",
                        description: "The iPad and iPhone app uses the FFmpeg-iOS and FFmpeg-iOS-Support packages to invoke FFmpeg in-process.",
                        licenseSummary: "License: GNU Lesser General Public License v2.1 or later.",
                        links: [
                            ("FFmpeg-iOS Package", "https://github.com/kewlbear/FFmpeg-iOS"),
                            ("FFmpeg-iOS-Support Package", "https://github.com/kewlbear/FFmpeg-iOS-Support")
                        ]
                    )
                    #endif

                    Divider()

                    Text("The bundled ffmpeg binary is validated during build to reject GPL-enabled configurations.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(24)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Open Source Licenses")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        isPresented = false
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
#if os(macOS)
        .frame(minWidth: 560, minHeight: 420)
#else
        .frame(minHeight: 420)
#endif
    }

    @ViewBuilder
    private func licenseSection(
        title: LocalizedStringKey,
        description: LocalizedStringKey,
        licenseSummary: LocalizedStringKey,
        links: [(label: LocalizedStringKey, urlString: String)]
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            Text(description)
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text(licenseSummary)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                if let url = URL(string: link.urlString) {
                    Link(link.label, destination: url)
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}
