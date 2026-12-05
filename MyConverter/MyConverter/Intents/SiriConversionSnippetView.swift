import SwiftUI

struct SiriConversionSnippetView: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    let badges: [String]
    let progress: Double?

    nonisolated init(
        title: String,
        subtitle: String,
        systemImage: String,
        tint: Color = .accentColor,
        badges: [String] = [],
        progress: Double? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.tint = tint
        self.badges = badges
        self.progress = progress
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 32, height: 32)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }

            if !badges.isEmpty {
                HStack(spacing: 6) {
                    ForEach(badges.prefix(4), id: \.self) { badge in
                        Text(badge)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(tint.opacity(0.14), in: Capsule())
                    }
                }
            }

            if let progress {
                let clamped = min(max(progress, 0), 1)
                let percent = Int((clamped * 100).rounded())
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: clamped)
                        .tint(tint)

                    HStack {
                        Text("Progress")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(percent)%")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
