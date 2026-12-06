import CoreGraphics
import Foundation
import ImageIO
import SwiftUI

// MARK: - Nebula Chameleon Liquid Glass Adaptive Result Stages
// 1. StudioInteractiveOfficeDocStage (.xlsx tactile sheet lens w/ live numeric Sum/Avg + .docx paper-on-glass reader)
// 2. StudioInteractiveVaultStage (.myvault zero-knowledge AES-256-GCM holographic lock seal w/ live inline unlock)
// 3. StudioInteractiveCertificateStage (.pem/.cer/.crt/.der animated TLS trust ring, days-remaining arc & SAN chips)
// 4. StudioInteractiveNotebookStage (.ipynb clean cell stream reader w/ inline Base64 PNG plot rendering)
// 5. StudioInteractiveEmailStage (.eml airy Liquid Glass envelope w/ SPF/DKIM/DMARC auth pills & attachment chips)
// 6. StudioInteractiveComicBookStage (.cbz swipeable comic & RTL manga stage w/ 2-page spread & live aura morphing)
// 7. StudioInteractiveMermaidStage (.mmd 100% offline interactive SwiftUI vector diagram w/ path highlight & zoom/pan)
// 8. StudioAudioSpectrogramStrip (Audio stage — toggleable Accelerate vDSP FFT spectrogram w/ lossless cutoff badge)

private nonisolated enum StudioNebulaVisualHelper {
    static func decodeCGImage(from data: Data) -> CGImage? {
        guard !data.isEmpty, let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static func sampleDominantAura(from cg: CGImage) -> (primary: (Double, Double, Double), secondary: (Double, Double, Double)) {
        let size = 16
        var rgba = [UInt8](repeating: 0, count: size * size * 4)
        guard let ctx = CGContext(
            data: &rgba, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return ((0.35, 0.48, 0.96), (0.20, 0.78, 0.88))
        }
        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))

        var bestSat = -1.0
        var pRGB = (0.35, 0.48, 0.96)
        var sRGB = (0.20, 0.78, 0.88)
        var sumR = 0.0, sumG = 0.0, sumB = 0.0, cnt = 0.0

        for i in 0..<(size * size) {
            let r = Double(rgba[i * 4]) / 255.0
            let g = Double(rgba[i * 4 + 1]) / 255.0
            let b = Double(rgba[i * 4 + 2]) / 255.0
            let mx = max(r, g, b), mn = min(r, g, b)
            let sat = mx > 0.05 ? (mx - mn) / mx : 0
            let lum = 0.299 * r + 0.587 * g + 0.114 * b
            if lum > 0.14 && lum < 0.88 {
                sumR += r; sumG += g; sumB += b; cnt += 1
                if sat > bestSat {
                    sRGB = pRGB
                    bestSat = sat
                    pRGB = (r, g, b)
                }
            }
        }
        if bestSat < 0.18 && cnt > 0 {
            let ar = sumR / cnt, ag = sumG / cnt, ab = sumB / cnt
            return ((max(0.24, ar), max(0.32, ag), max(0.55, ab)), (0.26, 0.70, 0.88))
        }
        return (pRGB, sRGB)
    }

    static func renderSpectrogramCGImage(grid: [[Float]], palette: String) -> CGImage? {
        let cols = grid.count
        guard cols > 0, let rows = grid.first?.count, rows > 0 else { return nil }
        var pix = [UInt8](repeating: 255, count: cols * rows * 4)
        for c in 0..<cols {
            for r in 0..<rows {
                let (cr, cg, cb) = StudioNebulaAppleEngines.colorMapRGB(grid[c][r], palette: palette)
                let flippedY = rows - 1 - r
                let idx = (flippedY * cols + c) * 4
                pix[idx] = cr
                pix[idx + 1] = cg
                pix[idx + 2] = cb
                pix[idx + 3] = 255
            }
        }
        guard let provider = CGDataProvider(data: Data(pix) as CFData) else { return nil }
        return CGImage(
            width: cols, height: rows, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: cols * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }
}

// MARK: - 1. Office OpenXML Adaptive Stage (.xlsx & .docx)

struct StudioInteractiveOfficeDocStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color, Color) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var sheetPillNS
    @State private var workbook: StudioParsedXLSXWorkbook?
    @State private var document: StudioParsedDOCXDocument?
    @State private var isLoading = true
    @State private var selectedSheetIndex = 0
    @State private var searchQuery = ""
    @State private var selectedColumnStat: String?
    @State private var copiedFeedback: String?
    @State private var hapticTick = 0

    private var isExcel: Bool {
        url.pathExtension.lowercased() == "xlsx"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: 110)
            } else if let wb = workbook {
                excelView(wb)
            } else if let doc = document {
                wordView(doc)
            } else {
                Label(String(localized: "Preview unavailable for this Office archive."), systemImage: "doc.questionmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .sensoryFeedback(.selection, trigger: hapticTick)
        .task(id: url) {
            isLoading = true
            let target = url
            let excel = target.pathExtension.lowercased() == "xlsx"
            if excel {
                let loaded = await Task.detached(priority: .userInitiated) {
                    StudioParsedXLSXWorkbook.inspect(url: target, maxRowsPerSheet: 120)
                }.value
                workbook = loaded
                document = nil
                selectedSheetIndex = 0
                onAccentChanged(Color(red: 0.08, green: 0.66, blue: 0.42), .teal)
            } else {
                let loaded = await Task.detached(priority: .userInitiated) {
                    StudioParsedDOCXDocument.inspect(url: target)
                }.value
                document = loaded
                workbook = nil
                onAccentChanged(Color(red: 0.16, green: 0.46, blue: 0.94), .indigo)
            }
            isLoading = false
        }
    }

    @ViewBuilder
    private func excelView(_ wb: StudioParsedXLSXWorkbook) -> some View {
        let safeIdx = min(max(0, selectedSheetIndex), max(0, wb.sheets.count - 1))
        let sheet = wb.sheets[safeIdx]
        let headers = sheet.rows.first ?? []
        let bodyRows = sheet.rows.count > 1 ? Array(sheet.rows.dropFirst()) : []
        let trimmedQ = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filteredRows = trimmedQ.isEmpty
            ? bodyRows
            : bodyRows.filter { row in row.contains(where: { $0.lowercased().contains(trimmedQ) }) }

        // Whisper-clean header bar
        HStack(spacing: 8) {
            Text("XLSX")
                .font(.caption2.weight(.bold))
                .foregroundStyle(accentColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(accentColor.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())

            Text(String(localized: "\(wb.sheets.count) sheets · \(sheet.totalRows) rows"))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 4)

            if let stat = copiedFeedback ?? selectedColumnStat {
                Text(stat)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(accentColor.opacity(0.12), in: Capsule())
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }
        }

        // Tactile sheet selector pills + inline search
        HStack(spacing: 6) {
            if wb.sheets.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(wb.sheets) { s in
                            let active = s.id == safeIdx
                            Button {
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.80)) {
                                    selectedSheetIndex = s.id
                                    selectedColumnStat = nil
                                }
                                hapticTick += 1
                            } label: {
                                Text(s.name)
                                    .font(.caption2.weight(active ? .bold : .medium))
                                    .foregroundStyle(active ? .white : .primary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4.5)
                                    .background {
                                        if active {
                                            Capsule()
                                                .fill(accentColor)
                                                .matchedGeometryEffect(id: "xlsxSheetPill", in: sheetPillNS)
                                        } else {
                                            Capsule().fill(.primary.opacity(0.06))
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField(String(localized: "Filter rows"), text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.caption2)
                if !searchQuery.isEmpty {
                    Button { searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: wb.sheets.count > 1 ? 150 : .infinity)
            .background(.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), in: Capsule())
        }

        // Crisp translucent grid surface
        let visibleCols = min(max(1, headers.count), 10)
        ScrollView([.horizontal, .vertical], showsIndicators: true) {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(Array(filteredRows.prefix(60).enumerated()), id: \.offset) { rIdx, row in
                        HStack(spacing: 0) {
                            ForEach(0..<visibleCols, id: \.self) { cIdx in
                                let val = cIdx < row.count ? row[cIdx] : ""
                                let isNum = Double(val.replacingOccurrences(of: ",", with: "")) != nil && !val.isEmpty
                                Button {
                                    onCopyText(val)
                                    hapticTick += 1
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                        copiedFeedback = String(localized: "Copied cell")
                                    }
                                    Task {
                                        try? await Task.sleep(for: .seconds(1.4))
                                        withAnimation { copiedFeedback = nil }
                                    }
                                } label: {
                                    Text(val.isEmpty ? "—" : val)
                                        .font(.system(size: 11, design: isNum ? .monospaced : .default))
                                        .foregroundStyle(val.isEmpty ? .tertiary : .primary)
                                        .lineLimit(1)
                                        .frame(width: isCompact ? 96 : 118, alignment: isNum ? .trailing : .leading)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 6)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .background(rIdx % 2 == 1 ? Color.primary.opacity(colorScheme == .dark ? 0.045 : 0.028) : .clear)
                    }
                } header: {
                    HStack(spacing: 0) {
                        ForEach(0..<visibleCols, id: \.self) { cIdx in
                            let h = cIdx < headers.count ? headers[cIdx] : "Col \(cIdx + 1)"
                            Button {
                                computeColumnStat(colIndex: cIdx, header: h, rows: filteredRows)
                            } label: {
                                Text(h)
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(accentColor)
                                    .lineLimit(1)
                                    .frame(width: isCompact ? 96 : 118, alignment: .leading)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 7)
                            }
                            .buttonStyle(.plain)
                            .help(String(localized: "Tap column to inspect Sum / Avg"))
                        }
                    }
                    .background(
                        (colorScheme == .dark ? Color(white: 0.14) : Color(white: 0.96))
                            .opacity(0.95)
                    )
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(accentColor.opacity(0.28)).frame(height: 0.75)
                    }
                }
            }
        }
        .frame(maxHeight: isCompact ? 200 : 240)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 0.75)
        )
    }

    private func computeColumnStat(colIndex: Int, header: String, rows: [[String]]) {
        let nums = rows.compactMap { row -> Double? in
            guard colIndex < row.count else { return nil }
            let clean = row[colIndex].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "")
            return Double(clean)
        }
        hapticTick += 1
        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
            if !nums.isEmpty {
                let sum = nums.reduce(0, +)
                let avg = sum / Double(nums.count)
                selectedColumnStat = String(format: "Σ %.2f · μ %.2f", sum, avg)
            } else {
                let distinct = Set(rows.compactMap { colIndex < $0.count ? $0[colIndex] : nil }.filter { !$0.isEmpty }).count
                selectedColumnStat = String(localized: "\(distinct) unique")
            }
        }
    }

    @ViewBuilder
    private func wordView(_ doc: StudioParsedDOCXDocument) -> some View {
        let readMin = max(1, Int((Double(doc.wordCount) / 210.0).rounded(.up)))
        HStack(spacing: 8) {
            Text("DOCX")
                .font(.caption2.weight(.bold))
                .foregroundStyle(accentColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(accentColor.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())

            Text(String(localized: "\(doc.wordCount) words · \(readMin) min read"))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)

            if doc.tableCount > 0 {
                Text(String(localized: "· \(doc.tableCount) tables"))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Button {
                onCopyText(doc.plainText)
                hapticTick += 1
            } label: {
                Label(String(localized: "Copy Text"), systemImage: "doc.on.doc")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .glassEffect(.regular.interactive(), in: Capsule())
            }
            .buttonStyle(TactileGlassButtonStyle())
        }

        // Paper-on-glass airy typography sheet
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(doc.blocks.prefix(60)) { blk in
                    switch blk.kind {
                    case .heading1:
                        Text(blk.text)
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundStyle(.primary)
                            .padding(.top, 2)
                    case .heading2:
                        Text(blk.text)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(accentColor)
                            .padding(.top, 4)
                    case .heading3:
                        Text(blk.text)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                    case .bullet:
                        HStack(alignment: .top, spacing: 6) {
                            Circle()
                                .fill(accentColor.opacity(0.75))
                                .frame(width: 4.5, height: 4.5)
                                .padding(.top, 5)
                            Text(blk.text)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.primary.opacity(0.88))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    case .paragraph:
                        Text(blk.text)
                            .font(.system(size: 11.5))
                            .lineSpacing(2.5)
                            .foregroundStyle(.primary.opacity(0.88))
                            .fixedSize(horizontal: false, vertical: true)
                    case .table(let rows):
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(rows.prefix(12).enumerated()), id: \.offset) { rIdx, row in
                                HStack(spacing: 8) {
                                    ForEach(Array(row.prefix(6).enumerated()), id: \.offset) { _, cell in
                                        Text(cell)
                                            .font(.system(size: 10.5, weight: rIdx == 0 ? .bold : .regular))
                                            .foregroundStyle(rIdx == 0 ? accentColor : .primary)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .lineLimit(2)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4.5)
                                .background(rIdx == 0 ? accentColor.opacity(0.10) : (rIdx % 2 == 0 ? Color.primary.opacity(0.03) : .clear))
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: isCompact ? 200 : 250)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(colorScheme == .dark ? Color.white.opacity(0.045) : Color.white.opacity(0.76))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(.primary.opacity(colorScheme == .dark ? 0.11 : 0.08), lineWidth: 0.75)
        )
    }
}

// MARK: - 2. Zero-Knowledge AES-256-GCM Vault Stage (.myvault)

struct StudioInteractiveVaultStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color, Color) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var manifest: StudioParsedVaultManifest?
    @State private var passphraseInput = ""
    @State private var isUnlocking = false
    @State private var unlockedFiles: [StudioOutputFile] = []
    @State private var errorMessage: String?
    @State private var ringPulse = false
    @State private var successTick = 0

    private var isUnlocked: Bool { !unlockedFiles.isEmpty }

    var body: some View {
        let activeTint = isUnlocked ? Color(red: 0.10, green: 0.74, blue: 0.48) : accentColor
        VStack(spacing: 14) {
            // Minimalist floating cryptographic lock seal
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .strokeBorder(
                            AngularGradient(
                                colors: [activeTint.opacity(0.18), activeTint.opacity(0.85), .cyan.opacity(0.5), activeTint.opacity(0.18)],
                                center: .center
                            ),
                            lineWidth: 2.2
                        )
                        .frame(width: 54, height: 54)
                        .rotationEffect(.degrees(ringPulse && !reduceMotion ? 360 : 0))
                        .animation(
                            reduceMotion ? nil : .linear(duration: isUnlocked ? 18 : 10).repeatForever(autoreverses: false),
                            value: ringPulse
                        )

                    Circle()
                        .fill(activeTint.opacity(colorScheme == .dark ? 0.22 : 0.12))
                        .frame(width: 44, height: 44)

                    Image(systemName: isUnlocked ? "lock.open.fill" : "lock.shield.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(activeTint)
                        .contentTransition(.symbolEffect(.replace))
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(manifest?.originalFilename ?? url.lastPathComponent)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                    if let m = manifest {
                        let sizeStr = ByteCountFormatter.string(fromByteCount: m.originalByteCount, countStyle: .file)
                        Text("\(m.cipherSuite) · PBKDF2 \(m.kdfIterations / 1000)k · \(sizeStr)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    HStack(spacing: 6) {
                        Text(isUnlocked ? String(localized: "Verified & Unlocked") : String(localized: "Zero-Knowledge Sealed"))
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(activeTint)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(activeTint.opacity(0.14), in: Capsule())

                        if let sha = manifest?.plaintextSHA256Prefix {
                            Button {
                                onCopyText(sha)
                            } label: {
                                Text("SHA \(sha.prefix(8))…")
                                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            if isUnlocked {
                // Clean unlocked files pill list with native ShareLink
                VStack(spacing: 6) {
                    ForEach(unlockedFiles) { f in
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(activeTint)
                                .font(.caption)
                            Text(f.filename)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if let b = f.sizeBytes {
                                Text(ByteCountFormatter.string(fromByteCount: b, countStyle: .file))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            ShareLink(item: f.url) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 11, weight: .semibold))
                                    .padding(6)
                                    .glassEffect(.regular.interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(activeTint.opacity(colorScheme == .dark ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else {
                // Minimal inline passphrase unlock bar
                HStack(spacing: 8) {
                    SecureField(String(localized: "Enter passphrase to unlock inline…"), text: $passphraseInput)
                        .textFieldStyle(.plain)
                        .font(.caption)
                        .onSubmit { performInlineUnlock() }
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), in: Capsule())

                    Button {
                        performInlineUnlock()
                    } label: {
                        Group {
                            if isUnlocking {
                                ProgressView().controlSize(.mini).tint(.white)
                            } else {
                                Label(String(localized: "Unlock"), systemImage: "key.fill")
                                    .font(.caption.weight(.semibold))
                            }
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background(
                            LinearGradient(colors: [accentColor, .cyan], startPoint: .leading, endPoint: .trailing),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.03, pressedScale: 0.95))
                    .disabled(isUnlocking || passphraseInput.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if let err = errorMessage {
                    Text(err)
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(activeTint.opacity(colorScheme == .dark ? 0.08 : 0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(activeTint.opacity(0.24), lineWidth: 0.85)
        )
        .sensoryFeedback(.success, trigger: successTick)
        .onAppear { ringPulse = true }
        .task(id: url) {
            let target = url
            manifest = await Task.detached(priority: .userInitiated) {
                StudioParsedVaultManifest.inspect(url: target)
            }.value
            unlockedFiles = []
            errorMessage = nil
            onAccentChanged(Color(red: 0.28, green: 0.36, blue: 0.92), .cyan)
        }
    }

    private func performInlineUnlock() {
        let pw = passphraseInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pw.isEmpty, !isUnlocking else { return }
        isUnlocking = true
        errorMessage = nil
        let target = url
        Task {
            do {
                let files = try await Task.detached(priority: .userInitiated) {
                    try StudioNebulaAppleEngines.unlockVaultInPlace(vaultURL: target, passphrase: pw)
                }.value
                withAnimation(.spring(response: 0.38, dampingFraction: 0.76)) {
                    unlockedFiles = files
                    passphraseInput = ""
                }
                successTick += 1
                onAccentChanged(Color(red: 0.10, green: 0.74, blue: 0.48), .teal)
            } catch {
                withAnimation { errorMessage = error.localizedDescription }
            }
            isUnlocking = false
        }
    }
}

// MARK: - 3. X.509 SSL/TLS Certificate Trust Shield Stage (.pem / .cer / .crt / .der)

struct StudioInteractiveCertificateStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color, Color) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var cert: StudioParsedX509Certificate?
    @State private var showAllSANs = false
    @State private var copiedFP = false
    @State private var animatedArc: CGFloat = 0

    var body: some View {
        if let cert {
            let statusColor = colorFor(cert.status)
            let progress = validityProgress(for: cert)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    // Animated circular TLS validity arc ring
                    ZStack {
                        Circle()
                            .stroke(statusColor.opacity(0.16), lineWidth: 5)
                            .frame(width: 58, height: 58)
                        Circle()
                            .trim(from: 0, to: animatedArc)
                            .stroke(
                                AngularGradient(colors: [statusColor.opacity(0.6), statusColor], center: .center),
                                style: StrokeStyle(lineWidth: 5, lineCap: .round)
                            )
                            .frame(width: 58, height: 58)
                            .rotationEffect(.degrees(-90))

                        VStack(spacing: 0) {
                            if let d = cert.daysRemaining {
                                Text(d < 0 ? "EXP" : "\(min(d, 9999))")
                                    .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(statusColor)
                                if d >= 0 {
                                    Text(String(localized: "days"))
                                        .font(.system(size: 8.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                Image(systemName: "checkmark.shield.fill")
                                    .foregroundStyle(statusColor)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(cert.commonName)
                                .font(.system(size: 14, weight: .bold))
                                .lineLimit(1)
                            Text(labelFor(cert.status))
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(statusColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(statusColor.opacity(0.14), in: Capsule())
                        }
                        Text(cert.issuerDN)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            specBadge("\(cert.keyAlgorithm) \(cert.keyBitSize > 0 ? "\(cert.keyBitSize)b" : "")")
                            specBadge(cert.signatureAlgorithm)
                            specBadge(cert.isPEM ? "PEM" : "DER")
                            if cert.isSelfSigned {
                                specBadge(String(localized: "Self-Signed"))
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }

                // SAN hostnames strip
                if !cert.sanEntries.isEmpty {
                    let displaySANs = showAllSANs ? cert.sanEntries : Array(cert.sanEntries.prefix(5))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(displaySANs, id: \.self) { host in
                                Text(host)
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.primary.opacity(0.85))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), in: Capsule())
                            }
                            if cert.sanEntries.count > 5 && !showAllSANs {
                                Button {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                        showAllSANs = true
                                    }
                                } label: {
                                    Text("+\(cert.sanEntries.count - 5)")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(statusColor)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3.5)
                                        .background(statusColor.opacity(0.14), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                // One-tap copyable SHA-256 fingerprint footer
                Button {
                    onCopyText(cert.sha256Fingerprint)
                    withAnimation { copiedFP = true }
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        withAnimation { copiedFP = false }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text("SHA-256")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(statusColor)
                        Text(cert.sha256Fingerprint)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Image(systemName: copiedFP ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(copiedFP ? statusColor : .secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.primary.opacity(colorScheme == .dark ? 0.06 : 0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(statusColor.opacity(colorScheme == .dark ? 0.07 : 0.035))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(statusColor.opacity(0.24), lineWidth: 0.85)
            )
            .onAppear {
                withAnimation(.spring(response: 0.65, dampingFraction: 0.78)) {
                    animatedArc = progress
                }
            }
        } else {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, minHeight: 96)
                .task(id: url) {
                    let target = url
                    let parsed = await Task.detached(priority: .userInitiated) {
                        StudioParsedX509Certificate.inspect(url: target)
                    }.value
                    cert = parsed
                    if let p = parsed {
                        let c = colorFor(p.status)
                        onAccentChanged(c, p.status == .valid ? .teal : .orange)
                        withAnimation(.spring(response: 0.65, dampingFraction: 0.78)) {
                            animatedArc = validityProgress(for: p)
                        }
                    }
                }
        }
    }

    private func specBadge(_ text: String) -> some View {
        Text(text.trimmingCharacters(in: .whitespaces))
            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2)
            .background(.primary.opacity(colorScheme == .dark ? 0.09 : 0.05), in: Capsule())
    }

    private func colorFor(_ status: StudioParsedX509Certificate.TrustStatus) -> Color {
        switch status {
        case .valid: return Color(red: 0.10, green: 0.74, blue: 0.48)
        case .expiringSoon: return Color(red: 0.96, green: 0.62, blue: 0.12)
        case .expired, .notYetValid: return Color(red: 0.92, green: 0.28, blue: 0.36)
        }
    }

    private func labelFor(_ status: StudioParsedX509Certificate.TrustStatus) -> String {
        switch status {
        case .valid: return String(localized: "Valid")
        case .expiringSoon: return String(localized: "Expiring Soon")
        case .expired: return String(localized: "Expired")
        case .notYetValid: return String(localized: "Not Yet Valid")
        }
    }

    private func validityProgress(for cert: StudioParsedX509Certificate) -> CGFloat {
        guard cert.status != .expired else { return 0.06 }
        guard let nb = cert.notBefore, let na = cert.notAfter else { return 1.0 }
        let total = max(1, na.timeIntervalSince(nb))
        let rem = max(0, na.timeIntervalSinceNow)
        return CGFloat(max(0.08, min(1.0, rem / total)))
    }
}

// MARK: - 4. Jupyter Notebook Adaptive Cell Stream Stage (.ipynb)

struct StudioInteractiveNotebookStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color, Color) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var notebook: StudioParsedNotebook?
    @State private var filterMode: Int = 0 // 0=All, 1=Code, 2=Plots
    @State private var hapticTick = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let nb = notebook {
                HStack(spacing: 8) {
                    Text(nb.kernelName)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 2.5)
                        .background(accentColor.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())

                    Text(String(localized: "\(nb.codeCellCount) code · \(nb.plotCount) plots"))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 4)

                    HStack(spacing: 3) {
                        filterPill(String(localized: "All"), tag: 0)
                        filterPill(String(localized: "Code"), tag: 1)
                        if nb.plotCount > 0 {
                            filterPill(String(localized: "Plots"), tag: 2)
                        }
                    }
                }

                let shown = nb.cells.filter { c in
                    if filterMode == 1 { return c.cellType == "code" }
                    if filterMode == 2 { return !c.imagePNGDatas.isEmpty }
                    return true
                }

                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(shown.prefix(40)) { cell in
                            if cell.cellType == "markdown" {
                                Text(cell.source)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.primary.opacity(0.9))
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 2)
                            } else {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text("In [\(cell.executionCount.map(String.init) ?? " ")]")
                                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                            .foregroundStyle(accentColor)
                                        Spacer()
                                        Button {
                                            onCopyText(cell.source)
                                            hapticTick += 1
                                        } label: {
                                            Image(systemName: "doc.on.doc")
                                                .font(.system(size: 10))
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    if !cell.source.isEmpty {
                                        Text(cell.source)
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(.primary)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    if !cell.textOutputs.isEmpty {
                                        Text(cell.textOutputs.joined(separator: "\n"))
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .padding(7)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    }
                                    if let err = cell.errorSummary {
                                        Text(err)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(.red)
                                    }
                                    ForEach(Array(cell.imagePNGDatas.enumerated()), id: \.offset) { _, data in
                                        if let cg = StudioNebulaVisualHelper.decodeCGImage(from: data) {
                                            Image(decorative: cg, scale: 1.0)
                                                .resizable()
                                                .scaledToFit()
                                                .frame(maxHeight: 160)
                                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        }
                                    }
                                }
                                .padding(10)
                                .background(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(colorScheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.032))
                                )
                            }
                        }
                    }
                    .padding(2)
                }
                .frame(maxHeight: isCompact ? 210 : 260)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: 96)
            }
        }
        .sensoryFeedback(.selection, trigger: hapticTick)
        .task(id: url) {
            let target = url
            notebook = await Task.detached(priority: .userInitiated) {
                StudioParsedNotebook.inspect(url: target, includeImages: true)
            }.value
            onAccentChanged(Color(red: 0.94, green: 0.46, blue: 0.14), .purple)
        }
    }

    private func filterPill(_ title: String, tag: Int) -> some View {
        let active = filterMode == tag
        return Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                filterMode = tag
            }
            hapticTick += 1
        } label: {
            Text(title)
                .font(.system(size: 10, weight: active ? .bold : .medium))
                .foregroundStyle(active ? .white : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(active ? accentColor : Color.primary.opacity(0.06), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 5. RFC 5322 Email Liquid Glass Envelope Stage (.eml)

struct StudioInteractiveEmailStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color, Color) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var email: StudioParsedEmail?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let mail = email {
                HStack(alignment: .top, spacing: 11) {
                    let initial = String(mail.fromName.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased()
                    Text(initial.isEmpty ? "M" : initial)
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(
                            LinearGradient(colors: [accentColor, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: Circle()
                        )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(mail.subject)
                            .font(.system(size: 13.5, weight: .bold))
                            .lineLimit(2)
                        Text(mail.fromName == mail.fromAddress ? mail.fromAddress : "\(mail.fromName) <\(mail.fromAddress)>")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if !mail.dateText.isEmpty {
                            Text(mail.dateText)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)

                    // Subtle SPF / DKIM / DMARC auth badges
                    HStack(spacing: 4) {
                        if let spf = mail.spfStatus { authBadge("SPF", value: spf) }
                        if let dkim = mail.dkimStatus { authBadge("DKIM", value: dkim) }
                        if let dmarc = mail.dmarcStatus { authBadge("DMARC", value: dmarc) }
                    }
                }

                ScrollView(.vertical, showsIndicators: true) {
                    Text(mail.plainBody.prefix(4000))
                        .font(.system(size: 11.5))
                        .lineSpacing(2.5)
                        .foregroundStyle(.primary.opacity(0.88))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(maxHeight: isCompact ? 160 : 200)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(colorScheme == .dark ? Color.white.opacity(0.045) : Color.white.opacity(0.75))
                )

                if !mail.attachments.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(mail.attachments) { att in
                                HStack(spacing: 5) {
                                    Image(systemName: "paperclip")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(accentColor)
                                    Text(att.filename)
                                        .font(.caption2.weight(.medium))
                                        .lineLimit(1)
                                    Text(ByteCountFormatter.string(fromByteCount: Int64(att.byteCount), countStyle: .file))
                                        .font(.system(size: 9.5).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .glassEffect(.regular.interactive(), in: Capsule())
                            }
                        }
                    }
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: 96)
            }
        }
        .task(id: url) {
            let target = url
            email = await Task.detached(priority: .userInitiated) {
                StudioParsedEmail.inspect(url: target, includeAttachmentData: false)
            }.value
            onAccentChanged(Color(red: 0.14, green: 0.56, blue: 0.96), .indigo)
        }
    }

    private func authBadge(_ label: String, value: String) -> some View {
        let pass = value == "PASS"
        let col: Color = pass ? Color(red: 0.10, green: 0.72, blue: 0.46) : .orange
        return Text(label)
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(col)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 2)
            .background(col.opacity(0.14), in: Capsule())
    }
}

// MARK: - 6. Comic / RTL Manga Interactive Page Stage (.cbz)

struct StudioInteractiveComicBookStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onAccentChanged: (Color, Color) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var comic: StudioParsedComicBook?
    @State private var pageIndex = 0
    @State private var isMangaRTL = false
    @State private var isSpreadMode = false
    @State private var primaryCG: CGImage?
    @State private var secondaryCG: CGImage?
    @State private var dragOffset: CGFloat = 0
    @State private var hapticTick = 0

    var body: some View {
        VStack(spacing: 10) {
            if let comic {
                // Minimal top pill bar
                HStack(spacing: 6) {
                    Text(isMangaRTL ? "MANGA RTL" : "CBZ")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 2.5)
                        .background(accentColor.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())

                    Text("\(pageIndex + 1) / \(comic.pageCount)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())

                    Spacer()

                    GlassEffectContainer(spacing: 5) {
                        HStack(spacing: 5) {
                            Button {
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.8)) {
                                    isMangaRTL.toggle()
                                }
                                hapticTick += 1
                            } label: {
                                Text(isMangaRTL ? "RTL" : "LTR")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .padding(.horizontal, 8)
                                    .frame(height: 24)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help(String(localized: "Toggle reading direction (LTR / RTL Manga)"))

                            if !isCompact && comic.pageCount >= 2 {
                                Button {
                                    withAnimation(.spring(response: 0.30, dampingFraction: 0.8)) {
                                        isSpreadMode.toggle()
                                    }
                                    hapticTick += 1
                                } label: {
                                    Image(systemName: isSpreadMode ? "book.fill" : "doc.fill")
                                        .font(.system(size: 10, weight: .semibold))
                                        .frame(width: 26, height: 24)
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                                .help(String(localized: "Toggle single page / 2-page spread"))
                            }
                        }
                    }
                }

                // Swipeable page canvas
                ZStack {
                    if let cg = primaryCG {
                        HStack(spacing: 4) {
                            if isSpreadMode, let sec = secondaryCG {
                                if isMangaRTL {
                                    pageImage(sec)
                                    pageImage(cg)
                                } else {
                                    pageImage(cg)
                                    pageImage(sec)
                                }
                            } else {
                                pageImage(cg)
                            }
                        }
                        .offset(x: dragOffset * 0.35)
                        .animation(.interactiveSpring(response: 0.32, dampingFraction: 0.82), value: dragOffset)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: isCompact ? 230 : 280)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 16)
                        .onChanged { val in dragOffset = val.translation.width }
                        .onEnded { val in
                            let dx = val.translation.width
                            dragOffset = 0
                            if abs(dx) > 42 {
                                let stepForward = isMangaRTL ? (dx > 0) : (dx < 0)
                                stepPage(forward: stepForward, total: comic.pageCount)
                            }
                        }
                )
                .overlay {
                    HStack {
                        navChevron(systemImage: "chevron.left") {
                            stepPage(forward: isMangaRTL, total: comic.pageCount)
                        }
                        Spacer()
                        navChevron(systemImage: "chevron.right") {
                            stepPage(forward: !isMangaRTL, total: comic.pageCount)
                        }
                    }
                    .padding(.horizontal, 8)
                }

                if comic.pageCount > 1 {
                    Slider(
                        value: Binding(
                            get: { Double(pageIndex) },
                            set: { pageIndex = max(0, min(comic.pageCount - 1, Int($0.rounded()))) }
                        ),
                        in: 0...Double(comic.pageCount - 1),
                        step: 1
                    )
                    .tint(accentColor)
                    .environment(\.layoutDirection, isMangaRTL ? .rightToLeft : .leftToRight)
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .sensoryFeedback(.selection, trigger: hapticTick)
        .task(id: url) {
            let target = url
            let loaded = await Task.detached(priority: .userInitiated) {
                StudioParsedComicBook.inspect(url: target)
            }.value
            comic = loaded
            pageIndex = 0
            isMangaRTL = loaded?.isMangaRTL ?? false
            await loadVisiblePages()
        }
        .task(id: "\(pageIndex)-\(isSpreadMode)") {
            await loadVisiblePages()
        }
    }

    private func pageImage(_ cg: CGImage) -> some View {
        Image(decorative: cg, scale: 1.0)
            .resizable()
            .scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.14), radius: 10, y: 4)
    }

    private func navChevron(systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 28, height: 28)
                .glassEffect(.regular.interactive(), in: Circle())
        }
        .buttonStyle(TactileGlassButtonStyle())
    }

    private func stepPage(forward: Bool, total: Int) {
        let delta = isSpreadMode ? 2 : 1
        let next = forward ? min(total - 1, pageIndex + delta) : max(0, pageIndex - delta)
        if next != pageIndex {
            pageIndex = next
            hapticTick += 1
        }
    }

    private func loadVisiblePages() async {
        guard let comic, pageIndex < comic.pageEntries.count else { return }
        let targetURL = url
        let e1 = comic.pageEntries[pageIndex]
        let e2: StudioZIPCentralDirectoryParser.Entry? = (isSpreadMode && pageIndex + 1 < comic.pageEntries.count)
            ? comic.pageEntries[pageIndex + 1]
            : nil
        let res = await Task.detached(priority: .userInitiated) {
            let img1 = StudioParsedComicBook.loadPageCGImage(url: targetURL, entry: e1, maxSide: 1200)
            let img2 = e2.flatMap { StudioParsedComicBook.loadPageCGImage(url: targetURL, entry: $0, maxSide: 1200) }
            let aura = img1.map { StudioNebulaVisualHelper.sampleDominantAura(from: $0) }
            return (img1, img2, aura)
        }.value
        withAnimation(.easeInOut(duration: 0.22)) {
            primaryCG = res.0
            secondaryCG = res.1
        }
        if let aura = res.2 {
            onAccentChanged(
                Color(red: aura.primary.0, green: aura.primary.1, blue: aura.primary.2),
                Color(red: aura.secondary.0, green: aura.secondary.1, blue: aura.secondary.2)
            )
        }
    }
}

// MARK: - 7. Offline Native Interactive Mermaid Vector Diagram Stage (.mmd)

struct StudioInteractiveMermaidStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color, Color) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var diagram: StudioParsedMermaidDiagram?
    @State private var showSourceCode = false
    @State private var selectedNodeID: String?
    @State private var zoom: CGFloat = 1.0
    @State private var hapticTick = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let diagram {
                HStack(spacing: 8) {
                    Text(diagram.kind.rawValue.uppercased())
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 2.5)
                        .background(accentColor.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())

                    Text(String(localized: "\(diagram.nodes.count) nodes · \(diagram.edges.count) links"))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Spacer()

                    GlassEffectContainer(spacing: 4) {
                        HStack(spacing: 4) {
                            if !showSourceCode {
                                Button {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                        zoom = zoom > 1.35 ? 0.85 : (zoom + 0.25)
                                    }
                                    hapticTick += 1
                                } label: {
                                    Text("\(Int((zoom * 100).rounded()))%")
                                        .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                        .padding(.horizontal, 7)
                                        .frame(height: 24)
                                        .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                            Button {
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.8)) {
                                    showSourceCode.toggle()
                                }
                                hapticTick += 1
                            } label: {
                                Image(systemName: showSourceCode ? "point.3.connected.trianglepath.dotted" : "chevron.left.forwardslash.chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .frame(width: 26, height: 24)
                                    .glassEffect(.regular.interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help(showSourceCode ? String(localized: "Show diagram") : String(localized: "Show Mermaid source"))
                        }
                    }
                }

                if showSourceCode {
                    ScrollView(.vertical, showsIndicators: true) {
                        Text(diagram.rawSource)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                    .frame(height: isCompact ? 200 : 240)
                    .background(.primary.opacity(colorScheme == .dark ? 0.06 : 0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    if diagram.kind == .sequence && !diagram.participants.isEmpty {
                        sequenceCanvas(diagram)
                    } else {
                        flowchartCanvas(diagram)
                    }
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .sensoryFeedback(.selection, trigger: hapticTick)
        .task(id: url) {
            let target = url
            diagram = await Task.detached(priority: .userInitiated) {
                StudioParsedMermaidDiagram.parse(url: target)
            }.value
            selectedNodeID = nil
            onAccentChanged(Color(red: 0.14, green: 0.64, blue: 0.96), .indigo)
        }
    }

    private func flowchartCanvas(_ d: StudioParsedMermaidDiagram) -> some View {
        let isHorizontal = d.direction == "LR" || d.direction == "RL"
        let maxLayer = max(0, d.nodes.map(\.layer).max() ?? 0)
        let grouped = Dictionary(grouping: d.nodes, by: \.layer)
        let maxInLayer = max(1, grouped.values.map(\.count).max() ?? 1)

        let nodeW: CGFloat = 128
        let nodeH: CGFloat = 42
        let gapX: CGFloat = isHorizontal ? 58 : 26
        let gapY: CGFloat = isHorizontal ? 24 : 46
        let pad: CGFloat = 24

        let cols = isHorizontal ? (maxLayer + 1) : maxInLayer
        let rows = isHorizontal ? maxInLayer : (maxLayer + 1)
        let canvasW = max(320, CGFloat(cols) * nodeW + CGFloat(max(0, cols - 1)) * gapX + pad * 2)
        let canvasH = max(180, CGFloat(rows) * nodeH + CGFloat(max(0, rows - 1)) * gapY + pad * 2)

        var centers: [String: CGPoint] = [:]
        for layer in 0...maxLayer {
            let items = (grouped[layer] ?? []).sorted { $0.order < $1.order }
            let count = items.count
            for (idx, n) in items.enumerated() {
                if isHorizontal {
                    let effLayer = d.direction == "RL" ? (maxLayer - layer) : layer
                    let x = pad + nodeW * 0.5 + CGFloat(effLayer) * (nodeW + gapX)
                    let span = CGFloat(count) * nodeH + CGFloat(max(0, count - 1)) * gapY
                    let startY = (canvasH - span) * 0.5 + nodeH * 0.5
                    centers[n.id] = CGPoint(x: x, y: startY + CGFloat(idx) * (nodeH + gapY))
                } else {
                    let effLayer = d.direction == "BT" ? (maxLayer - layer) : layer
                    let y = pad + nodeH * 0.5 + CGFloat(effLayer) * (nodeH + gapY)
                    let span = CGFloat(count) * nodeW + CGFloat(max(0, count - 1)) * gapX
                    let startX = (canvasW - span) * 0.5 + nodeW * 0.5
                    centers[n.id] = CGPoint(x: startX + CGFloat(idx) * (nodeW + gapX), y: y)
                }
            }
        }

        let connectedIDs: Set<String> = {
            guard let sel = selectedNodeID else { return [] }
            var set: Set<String> = [sel]
            for e in d.edges {
                if e.from == sel { set.insert(e.to) }
                if e.to == sel { set.insert(e.from) }
            }
            return set
        }()

        return ScrollView([.horizontal, .vertical], showsIndicators: true) {
            ZStack {
                // Smooth Bézier vector edges + arrowheads
                Canvas { ctx, _ in
                    for edge in d.edges {
                        guard let a = centers[edge.from], let b = centers[edge.to] else { continue }
                        let highlighted = selectedNodeID == nil || edge.from == selectedNodeID || edge.to == selectedNodeID
                        let strokeColor = highlighted
                            ? accentColor.opacity(colorScheme == .dark ? 0.85 : 0.75)
                            : Color.secondary.opacity(0.22)

                        var path = Path()
                        path.move(to: a)
                        let midX = (a.x + b.x) * 0.5
                        let midY = (a.y + b.y) * 0.5
                        if isHorizontal {
                            path.addCurve(to: b, control1: CGPoint(x: midX, y: a.y), control2: CGPoint(x: midX, y: b.y))
                        } else {
                            path.addCurve(to: b, control1: CGPoint(x: a.x, y: midY), control2: CGPoint(x: b.x, y: midY))
                        }
                        let style = StrokeStyle(
                            lineWidth: highlighted && selectedNodeID != nil ? 2.2 : 1.5,
                            lineCap: .round,
                            dash: edge.isDashed ? [5, 4] : []
                        )
                        ctx.stroke(path, with: .color(strokeColor), style: style)

                        // Arrowhead dot near midpoint-to-target
                        let angle = atan2(b.y - a.y, b.x - a.x)
                        let pull: CGFloat = isHorizontal ? (nodeW * 0.5 + 3) : (nodeH * 0.5 + 3)
                        let tip = CGPoint(x: b.x - cos(angle) * pull, y: b.y - sin(angle) * pull)
                        var arrow = Path()
                        arrow.move(to: tip)
                        arrow.addLine(to: CGPoint(x: tip.x - cos(angle - 0.5) * 7, y: tip.y - sin(angle - 0.5) * 7))
                        arrow.addLine(to: CGPoint(x: tip.x - cos(angle + 0.5) * 7, y: tip.y - sin(angle + 0.5) * 7))
                        arrow.closeSubpath()
                        ctx.fill(arrow, with: .color(strokeColor))
                    }
                }

                // Edge labels
                ForEach(d.edges) { edge in
                    if let lbl = edge.label, !lbl.isEmpty, let a = centers[edge.from], let b = centers[edge.to] {
                        Text(lbl)
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background((colorScheme == .dark ? Color(white: 0.14) : Color.white).opacity(0.9), in: Capsule())
                            .position(x: (a.x + b.x) * 0.5, y: (a.y + b.y) * 0.5)
                    }
                }

                // Interactive Liquid Glass node pills
                ForEach(d.nodes) { node in
                    if let pt = centers[node.id] {
                        let isSel = selectedNodeID == node.id
                        let dimmed = selectedNodeID != nil && !connectedIDs.contains(node.id)
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                                selectedNodeID = isSel ? nil : node.id
                            }
                            hapticTick += 1
                        } label: {
                            Text(node.label)
                                .font(.system(size: 10.5, weight: isSel ? .bold : .semibold))
                                .foregroundStyle(isSel ? .white : .primary)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .padding(.horizontal, 10)
                                .frame(width: nodeW, height: nodeH)
                                .background(
                                    nodeBackground(shape: node.shape, isSelected: isSel)
                                )
                        }
                        .buttonStyle(.plain)
                        .scaleEffect(isSel ? 1.06 : 1.0)
                        .opacity(dimmed ? 0.34 : 1.0)
                        .position(pt)
                    }
                }
            }
            .frame(width: canvasW, height: canvasH)
            .scaleEffect(zoom, anchor: .topLeading)
            .frame(width: canvasW * zoom, height: canvasH * zoom, alignment: .topLeading)
        }
        .frame(height: isCompact ? 200 : 250)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(colorScheme == .dark ? Color.white.opacity(0.035) : Color.black.opacity(0.022))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(.primary.opacity(colorScheme == .dark ? 0.10 : 0.07), lineWidth: 0.75)
        )
    }

    @ViewBuilder
    private func nodeBackground(shape: StudioParsedMermaidNode.Shape, isSelected: Bool) -> some View {
        let fill: Color = isSelected
            ? accentColor
            : (colorScheme == .dark ? Color(white: 0.16).opacity(0.92) : Color.white.opacity(0.92))
        let stroke: Color = isSelected ? .white.opacity(0.6) : accentColor.opacity(shape == .diamond ? 0.65 : 0.35)
        let corner: CGFloat = switch shape {
        case .stadium, .circle: 22
        case .rounded: 12
        case .diamond: 6
        case .rect, .database: 8
        }
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(fill)
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(stroke, style: StrokeStyle(lineWidth: isSelected ? 1.5 : 1.0, dash: shape == .diamond ? [4, 2] : []))
            )
            .shadow(color: (isSelected ? accentColor : .black).opacity(isSelected ? 0.34 : 0.08), radius: isSelected ? 8 : 4, y: 2)
    }

    private func sequenceCanvas(_ d: StudioParsedMermaidDiagram) -> some View {
        let colW: CGFloat = 112
        let rowH: CGFloat = 34
        let pad: CGFloat = 20
        let w = max(300, CGFloat(d.participants.count) * colW + pad * 2)
        let h = max(160, CGFloat(d.edges.count + 2) * rowH + pad * 2)

        return ScrollView([.horizontal, .vertical], showsIndicators: true) {
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    for i in d.participants.indices {
                        let x = pad + colW * (CGFloat(i) + 0.5)
                        var p = Path()
                        p.move(to: CGPoint(x: x, y: pad + 30))
                        p.addLine(to: CGPoint(x: x, y: h - pad))
                        ctx.stroke(p, with: .color(.secondary.opacity(0.28)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                    for (idx, e) in d.edges.enumerated() {
                        guard let fi = d.participants.firstIndex(of: e.from),
                              let ti = d.participants.firstIndex(of: e.to) else { continue }
                        let x1 = pad + colW * (CGFloat(fi) + 0.5)
                        let x2 = pad + colW * (CGFloat(ti) + 0.5)
                        let y = pad + 48 + CGFloat(idx) * rowH
                        var p = Path()
                        p.move(to: CGPoint(x: x1, y: y))
                        p.addLine(to: CGPoint(x: x2, y: y))
                        ctx.stroke(p, with: .color(accentColor.opacity(0.8)), style: StrokeStyle(lineWidth: 1.5, dash: e.isDashed ? [5, 3] : []))
                        let dir: CGFloat = x2 >= x1 ? 1 : -1
                        var arr = Path()
                        arr.move(to: CGPoint(x: x2, y: y))
                        arr.addLine(to: CGPoint(x: x2 - dir * 7, y: y - 4))
                        arr.addLine(to: CGPoint(x: x2 - dir * 7, y: y + 4))
                        arr.closeSubpath()
                        ctx.fill(arr, with: .color(accentColor.opacity(0.85)))
                    }
                }
                ForEach(Array(d.participants.enumerated()), id: \.offset) { idx, name in
                    Text(name)
                        .font(.system(size: 10.5, weight: .bold))
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(width: colW - 14, height: 28)
                        .glassEffect(.regular, in: Capsule())
                        .position(x: pad + colW * (CGFloat(idx) + 0.5), y: pad + 14)
                }
                ForEach(Array(d.edges.enumerated()), id: \.offset) { idx, e in
                    if let lbl = e.label,
                       let fi = d.participants.firstIndex(of: e.from),
                       let ti = d.participants.firstIndex(of: e.to) {
                        let mx = pad + colW * (CGFloat(fi + ti) * 0.5 + 0.5)
                        let y = pad + 38 + CGFloat(idx) * rowH
                        Text(lbl)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .position(x: mx, y: y)
                    }
                }
            }
            .frame(width: w, height: h)
        }
        .frame(height: isCompact ? 190 : 240)
        .background(.primary.opacity(colorScheme == .dark ? 0.035 : 0.022), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}

// MARK: - 8. Compact Toggleable Audio FFT Spectrogram Ribbon (Everyday Audio Stage)

struct StudioAudioSpectrogramStrip: View {
    let url: URL
    let progress: Double
    let accentColor: Color
    let onSeek: (Double) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var report: StudioAcousticForensicReport?
    @State private var specCG: CGImage?
    @State private var paletteIndex = 0
    @State private var hapticTick = 0

    private let palettes = ["magma", "aurora", "ice", "viridis"]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                if let cg = specCG {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Image(decorative: cg, scale: 1.0)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: geo.size.width, height: geo.size.height)

                            // Live playhead hairline
                            let clamped = max(0, min(1, progress))
                            Rectangle()
                                .fill(Color.white.opacity(0.92))
                                .frame(width: 1.5, height: geo.size.height)
                                .shadow(color: accentColor.opacity(0.9), radius: 4)
                                .offset(x: clamped * max(0, geo.size.width - 1.5))
                        }
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { val in
                                    let frac = max(0, min(1, val.location.x / max(1, geo.size.width)))
                                    onSeek(frac)
                                }
                        )
                    }
                } else {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text(String(localized: "Computing FFT spectrogram…"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.primary.opacity(0.05))
                }
            }
            .frame(height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.white.opacity(colorScheme == .dark ? 0.16 : 0.40), lineWidth: 0.75)
            )

            if let report {
                HStack(spacing: 6) {
                    let cutoffStr = String(format: "%.1f kHz", report.estimatedCutoffHz / 1000.0)
                    let verdictInfo = verdictBadge(report.verdict)
                    Circle().fill(verdictInfo.color).frame(width: 6, height: 6)
                    Text("\(cutoffStr) · \(verdictInfo.label)")
                        .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(verdictInfo.color)
                    Text(String(format: "· Crest %.1f dB", report.crestFactorDB))
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        paletteIndex = (paletteIndex + 1) % palettes.count
                        hapticTick += 1
                        rerenderPalette()
                    } label: {
                        Text(palettes[paletteIndex].capitalized)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2)
                            .background(.primary.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .sensoryFeedback(.selection, trigger: hapticTick)
        .task(id: url) {
            let target = url
            if let rep = await StudioNebulaAppleEngines.computeCompactSpectrogramGrid(url: target, columns: 140, rows: 42, logScale: true) {
                report = rep
                rerenderPalette()
            }
        }
    }

    private func rerenderPalette() {
        guard let report else { return }
        let pal = palettes[paletteIndex]
        specCG = StudioNebulaVisualHelper.renderSpectrogramCGImage(grid: report.grid, palette: pal)
    }

    private func verdictBadge(_ v: StudioAcousticForensicReport.AuthenticityVerdict) -> (label: String, color: Color) {
        switch v {
        case .trueLossless: return (String(localized: "True Lossless Band"), Color(red: 0.10, green: 0.76, blue: 0.50))
        case .highBitrate: return (String(localized: "High Bitrate"), .cyan)
        case .likelyLossyTranscode: return (String(localized: "Lossy Cutoff"), .orange)
        case .voiceBand: return (String(localized: "Voice Band"), .secondary)
        }
    }
}
