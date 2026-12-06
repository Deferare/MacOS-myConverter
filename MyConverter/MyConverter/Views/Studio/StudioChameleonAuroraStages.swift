import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Observation
import os
import SwiftUI

// MARK: - Aurora Chameleon Liquid Glass Adaptive Result Stages
// 1. StudioInteractiveWalletPassStage (.pkpass — 3D holographic tilt, front/back flip, live CoreImage barcode, pass-style silhouette)
// 2. StudioInteractiveSheetMusicStage (.musicxml / .mxl — Vector 5-line engraved staff + polyphonic AVAudioSourceNode synth + transpose)
// 3. StudioInteractiveFlashcardDeckStage (.apkg — Stacked tactile 3D-flip & swipeable spaced-repetition Liquid Glass cards)
// 4. StudioInteractiveDiffStage (.diff / .patch — Unified & Split diff lens with intra-line character highlights & hunk navigation)
// 5. StudioInteractivePlistCatalogStage (.plist / .xcstrings — Collapsible typed tree & multi-language localization coverage ring/bars)
// 6. StudioImageRGBHistogramStrip (Everyday Image Stage — whisper-translucent Accelerate vImage RGB + Luminance curve overlay)

// MARK: - Shared Pure CoreGraphics Image & Barcode Helpers

private nonisolated enum StudioAuroraVisualHelper {
    private static let barcodeCIContext = CIContext(options: [.useSoftwareRenderer: false])

    static func decodeCGImage(from data: Data?) -> CGImage? {
        guard let data, !data.isEmpty,
              let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static func renderBarcodeCGImage(message: String, pkFormat: String) -> CGImage? {
        guard let payload = message.data(using: .isoLatin1) ?? message.data(using: .utf8),
              !payload.isEmpty else { return nil }

        let filterName: String = switch pkFormat {
        case "PKBarcodeFormatPDF417": "CIPDF417BarcodeGenerator"
        case "PKBarcodeFormatAztec": "CIAztecCodeGenerator"
        case "PKBarcodeFormatCode128": "CICode128BarcodeGenerator"
        default: "CIQRCodeGenerator"
        }
        guard let filter = CIFilter(name: filterName) else { return nil }
        filter.setValue(payload, forKey: "inputMessage")
        if filterName == "CIQRCodeGenerator" {
            filter.setValue("M", forKey: "inputCorrectionLevel")
        }
        guard let raw = filter.outputImage else { return nil }
        let scaleX: CGFloat = filterName == "CIQRCodeGenerator" || filterName == "CIAztecCodeGenerator" ? 8.0 : 4.0
        let scaleY: CGFloat = filterName == "CICode128BarcodeGenerator" ? 4.0 : scaleX
        let scaled = raw.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
        return barcodeCIContext.createCGImage(scaled, from: scaled.extent.integral)
    }
}

// MARK: - 1. Apple Wallet Pass Holographic 3D Stage (.pkpass)

private nonisolated struct WalletTicketSilhouetteShape: InsettableShape {
    let style: StudioWalletPassStyle
    let cornerRadius: CGFloat
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> WalletTicketSilhouetteShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in originalRect: CGRect) -> Path {
        let rect = originalRect.insetBy(dx: insetAmount, dy: insetAmount)
        var p = Path()
        let r = min(max(2, cornerRadius - insetAmount), min(rect.width, rect.height) * 0.25)

        switch style {
        case .eventTicket:
            // Classic Apple Wallet concave top ticket notch
            let notchW: CGFloat = min(56, rect.width * 0.18)
            let notchD: CGFloat = 11
            let midX = rect.midX
            p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
            p.addLine(to: CGPoint(x: midX - notchW / 2, y: rect.minY))
            p.addQuadCurve(
                to: CGPoint(x: midX + notchW / 2, y: rect.minY),
                control: CGPoint(x: midX, y: rect.minY + notchD * 2)
            )
            p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
            p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
            p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
            p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
            p.addArc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
            p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
            p.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
            p.closeSubpath()

        case .boardingPass:
            // Side stub notches resembling an airline boarding pass
            let ny = rect.height * 0.56
            let nr: CGFloat = 9
            p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
            p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
            p.addLine(to: CGPoint(x: rect.maxX, y: ny - nr))
            p.addArc(center: CGPoint(x: rect.maxX, y: ny), radius: nr, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: true)
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
            p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
            p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
            p.addArc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
            p.addLine(to: CGPoint(x: rect.minX, y: ny + nr))
            p.addArc(center: CGPoint(x: rect.minX, y: ny), radius: nr, startAngle: .degrees(90), endAngle: .degrees(-90), clockwise: true)
            p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
            p.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
            p.closeSubpath()

        default:
            p.addRoundedRect(in: rect, cornerSize: CGSize(width: r, height: r), style: .continuous)
        }
        return p
    }
}

struct StudioInteractiveWalletPassStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color, Color?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pass: StudioParsedWalletPass?
    @State private var iconImage: CGImage?
    @State private var stripImage: CGImage?
    @State private var barcodeImage: CGImage?
    @State private var isFlipped = false
    @State private var isBarcodeExpanded = false
    @State private var tiltPoint = UnitPoint.center
    @State private var isHoveringCard = false
    @State private var copiedFieldID: String?
    @State private var flipHapticTick = 0

    var body: some View {
        Group {
            if let pass {
                let bgCol = Color(red: pass.backgroundRGB.r, green: pass.backgroundRGB.g, blue: pass.backgroundRGB.b)
                let fgCol = Color(red: pass.foregroundRGB.r, green: pass.foregroundRGB.g, blue: pass.foregroundRGB.b)
                let lblCol = Color(red: pass.labelRGB.r, green: pass.labelRGB.g, blue: pass.labelRGB.b)
                let silhouette = WalletTicketSilhouetteShape(style: pass.style, cornerRadius: 18)
                let rotX: Double = (isHoveringCard && !reduceMotion && !isBarcodeExpanded) ? (0.5 - tiltPoint.y) * 7.0 : 0
                let rotY: Double = (isHoveringCard && !reduceMotion && !isBarcodeExpanded) ? (tiltPoint.x - 0.5) * 9.0 : 0

                VStack(spacing: 10) {
                    ZStack {
                        // Front Face
                        walletFrontFace(pass: pass, bgCol: bgCol, fgCol: fgCol, lblCol: lblCol, silhouette: silhouette)
                            .opacity(isFlipped ? 0 : 1)
                            .allowsHitTesting(!isFlipped)

                        // Back Face
                        walletBackFace(pass: pass, bgCol: bgCol, fgCol: fgCol, lblCol: lblCol, silhouette: silhouette)
                            .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
                            .opacity(isFlipped ? 1 : 0)
                            .allowsHitTesting(isFlipped)
                    }
                    .rotation3DEffect(
                        .degrees(isFlipped ? 180 : 0),
                        axis: (x: 0, y: 1, z: 0),
                        perspective: 0.55
                    )
                    .rotation3DEffect(.degrees(rotX), axis: (x: 1, y: 0, z: 0), perspective: 0.7)
                    .rotation3DEffect(.degrees(rotY), axis: (x: 0, y: 1, z: 0), perspective: 0.7)
                    .shadow(color: bgCol.opacity(colorScheme == .dark ? 0.50 : 0.28), radius: 16, y: 8)
                    .animation(reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.78), value: isFlipped)
                    .animation(reduceMotion ? nil : .interactiveSpring(response: 0.28, dampingFraction: 0.80), value: tiltPoint)
                    .background {
                        GeometryReader { geo in
                            Color.clear
                                #if os(macOS)
                                .onContinuousHover(coordinateSpace: .local) { phase in
                                    switch phase {
                                    case .active(let pt):
                                        isHoveringCard = true
                                        tiltPoint = UnitPoint(
                                            x: min(max(pt.x / max(1, geo.size.width), 0), 1),
                                            y: min(max(pt.y / max(1, geo.size.height), 0), 1)
                                        )
                                    case .ended:
                                        isHoveringCard = false
                                        tiltPoint = .center
                                    }
                                }
                                #endif
                        }
                    }
                    .overlay {
                        if isBarcodeExpanded, let bc = pass.barcode, let bcImg = barcodeImage {
                            expandedBarcodePad(barcode: bc, image: bcImg)
                                .transition(.opacity.combined(with: .scale(scale: 0.92)))
                        }
                    }

                    // Minimal tactile bottom bar
                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            Image(systemName: pass.isSigned ? "checkmark.seal.fill" : "doc.badge.gearshape")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(pass.isSigned ? .green : .secondary)
                            Text(pass.isSigned ? String(localized: "Signed Pass") : String(localized: "Studio Draft"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .glassEffect(.regular, in: Capsule())

                        Spacer(minLength: 4)

                        GlassEffectContainer(spacing: 6) {
                            HStack(spacing: 6) {
                                Button {
                                    flipHapticTick += 1
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.78)) {
                                        isBarcodeExpanded = false
                                        isFlipped.toggle()
                                    }
                                } label: {
                                    Label(
                                        isFlipped ? String(localized: "Front") : String(localized: "Details"),
                                        systemImage: "arrow.triangle.2.circlepath"
                                    )
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())

                                Button {
                                    onCopyText(pass.rawJSONText)
                                    triggerCopied("json")
                                } label: {
                                    Label(
                                        copiedFieldID == "json" ? String(localized: "Copied") : String(localized: "JSON"),
                                        systemImage: copiedFieldID == "json" ? "checkmark" : "curlybraces"
                                    )
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(copiedFieldID == "json" ? .green : .primary)
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                        }
                    }
                }
                #if os(iOS)
                .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: flipHapticTick)
                #endif
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .frame(height: 160)
            }
        }
        .task(id: url) {
            let loaded = await Task.detached(priority: .userInitiated) { () -> (StudioParsedWalletPass?, CGImage?, CGImage?, CGImage?) in
                guard let parsed = StudioParsedWalletPass.parse(url: url) else {
                    return (nil, nil, nil, nil)
                }
                let icon = StudioAuroraVisualHelper.decodeCGImage(from: parsed.logoPNGData ?? parsed.iconPNGData)
                let strip = StudioAuroraVisualHelper.decodeCGImage(from: parsed.stripPNGData)
                let bc = parsed.barcode.flatMap {
                    StudioAuroraVisualHelper.renderBarcodeCGImage(message: $0.message, pkFormat: $0.format)
                }
                return (parsed, icon, strip, bc)
            }.value
            pass = loaded.0
            iconImage = loaded.1
            stripImage = loaded.2
            barcodeImage = loaded.3
            if let p = loaded.0 {
                let primary = Color(red: max(0.18, p.backgroundRGB.r * 1.25), green: max(0.24, p.backgroundRGB.g * 1.25), blue: max(0.32, p.backgroundRGB.b * 1.25))
                let secondary = Color(red: p.labelRGB.r, green: p.labelRGB.g, blue: p.labelRGB.b)
                onAccentChanged(primary, secondary)
            }
        }
    }

    @ViewBuilder
    private func walletFrontFace(
        pass: StudioParsedWalletPass,
        bgCol: Color,
        fgCol: Color,
        lblCol: Color,
        silhouette: WalletTicketSilhouetteShape
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header row: Logo + Organization + Header Field
            HStack(spacing: 10) {
                if let iconImage {
                    Image(decorative: iconImage, scale: 2)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 30, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(0.18))
                            .frame(width: 30, height: 30)
                        Image(systemName: pass.style.symbolName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(fgCol)
                    }
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(pass.logoText ?? pass.organizationName)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(fgCol)
                        .lineLimit(1)
                    Text(pass.style.displayLabel)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(lblCol.opacity(0.9))
                }

                Spacer(minLength: 6)

                ForEach(pass.headerFields.prefix(2)) { field in
                    VStack(alignment: .trailing, spacing: 1) {
                        if !field.label.isEmpty {
                            Text(field.label)
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(lblCol)
                                .tracking(0.5)
                        }
                        Text(field.value)
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(fgCol)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.top, pass.style == .eventTicket ? 6 : 0)

            // Primary Hero Row (or Strip banner for event/coupon)
            ZStack(alignment: .bottomLeading) {
                if let stripImage, pass.style != .boardingPass {
                    Image(decorative: stripImage, scale: 2)
                        .resizable()
                        .scaledToFill()
                        .frame(height: 68)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay {
                            LinearGradient(
                                colors: [.clear, Color.black.opacity(0.58)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                }

                if pass.style == .boardingPass && pass.primaryFields.count >= 2 {
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pass.primaryFields[0].label)
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(lblCol)
                                .lineLimit(1)
                            Text(pass.primaryFields[0].value)
                                .font(.system(size: isCompact ? 26 : 32, weight: .heavy, design: .rounded))
                                .foregroundStyle(fgCol)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "airplane")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(lblCol)
                        Spacer(minLength: 4)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(pass.primaryFields[1].label)
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(lblCol)
                                .lineLimit(1)
                            Text(pass.primaryFields[1].value)
                                .font(.system(size: isCompact ? 26 : 32, weight: .heavy, design: .rounded))
                                .foregroundStyle(fgCol)
                        }
                    }
                } else if let primary = pass.primaryFields.first {
                    VStack(alignment: .leading, spacing: 2) {
                        if !primary.label.isEmpty {
                            Text(primary.label)
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(stripImage != nil ? Color.white.opacity(0.84) : lblCol)
                                .tracking(0.5)
                        }
                        Text(primary.value)
                            .font(.system(size: isCompact ? 20 : 23, weight: .bold, design: .rounded))
                            .foregroundStyle(stripImage != nil ? Color.white : fgCol)
                            .lineLimit(2)
                    }
                    .padding(stripImage != nil ? 10 : 0)
                }
            }

            // Secondary / Auxiliary Fields Row
            let subFields = Array((pass.secondaryFields + pass.auxiliaryFields).prefix(4))
            if !subFields.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(subFields) { field in
                        VStack(alignment: .leading, spacing: 1.5) {
                            if !field.label.isEmpty {
                                Text(field.label)
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(lblCol)
                                    .lineLimit(1)
                            }
                            Text(field.value)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(fgCol)
                                .lineLimit(1)
                        }
                        if field.id != subFields.last?.id {
                            Spacer(minLength: 2)
                        }
                    }
                }
            }

            // Subtle dashed perforation on boarding pass / coupon
            if pass.style == .boardingPass || pass.style == .coupon {
                Rectangle()
                    .fill(.clear)
                    .frame(height: 1)
                    .overlay {
                        GeometryReader { g in
                            Path { path in
                                path.move(to: .zero)
                                path.addLine(to: CGPoint(x: g.size.width, y: 0))
                            }
                            .stroke(Color.white.opacity(0.24), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        }
                    }
            }

            // Crisp Scannable Barcode Pad (Tap to expand)
            if let barcode = pass.barcode, let barcodeImage {
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82)) {
                        isBarcodeExpanded = true
                    }
                } label: {
                    HStack(spacing: 12) {
                        let isSquare = barcode.format == "PKBarcodeFormatQR" || barcode.format == "PKBarcodeFormatAztec"
                        Image(decorative: barcodeImage, scale: 1)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: isSquare ? 52 : 126, height: isSquare ? 52 : 40)
                            .padding(6)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(barcode.shortFormatName)
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(lblCol)
                                .tracking(0.5)
                            Text(barcode.altText ?? barcode.message)
                                .font(.caption2.weight(.semibold).monospaced())
                                .foregroundStyle(fgCol)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(String(localized: "Tap barcode to scan"))
                                .font(.system(size: 9.5))
                                .foregroundStyle(fgCol.opacity(0.66))
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(fgCol.opacity(0.55))
                    }
                    .padding(8)
                    .background(Color.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background {
            ZStack {
                LinearGradient(
                    colors: [
                        bgCol.opacity(0.98),
                        bgCol.opacity(0.84)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Holographic liquid glass foil catchlight tracking pointer
                RadialGradient(
                    colors: [
                        Color.white.opacity(isHoveringCard ? 0.24 : 0.13),
                        lblCol.opacity(isHoveringCard ? 0.16 : 0.06),
                        .clear
                    ],
                    center: isHoveringCard ? tiltPoint : UnitPoint(x: 0.18, y: 0.12),
                    startRadius: 6,
                    endRadius: 210
                )
                .blendMode(.plusLighter)
            }
            .clipShape(silhouette)
        }
        .overlay {
            silhouette
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.45), lblCol.opacity(0.22), Color.white.opacity(0.14)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
    }

    @ViewBuilder
    private func walletBackFace(
        pass: StudioParsedWalletPass,
        bgCol: Color,
        fgCol: Color,
        lblCol: Color,
        silhouette: WalletTicketSilhouetteShape
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(pass.organizationName, systemImage: "info.circle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(fgCol)
                Spacer()
                if let serial = pass.serialNumber {
                    Text("#\(serial)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(lblCol)
                }
            }

            Divider().overlay(Color.white.opacity(0.18))

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) {
                    if pass.backFields.isEmpty {
                        Text(String(localized: "No additional back fields in this pass."))
                            .font(.caption)
                            .foregroundStyle(fgCol.opacity(0.75))
                    } else {
                        ForEach(pass.backFields) { field in
                            Button {
                                onCopyText(field.value)
                                triggerCopied(field.id)
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        if !field.label.isEmpty {
                                            Text(field.label)
                                                .font(.system(size: 8.5, weight: .bold))
                                                .foregroundStyle(lblCol)
                                        }
                                        Text(field.value)
                                            .font(.caption2)
                                            .foregroundStyle(fgCol.opacity(0.92))
                                            .multilineTextAlignment(.leading)
                                    }
                                    Spacer(minLength: 4)
                                    Image(systemName: copiedFieldID == field.id ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(copiedFieldID == field.id ? .green : fgCol.opacity(0.45))
                                }
                                .padding(8)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(maxHeight: 168)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 210, alignment: .topLeading)
        .background {
            bgCol.opacity(0.96).clipShape(silhouette)
        }
        .overlay {
            silhouette.strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
        }
    }

    private func expandedBarcodePad(barcode: StudioWalletPassBarcode, image: CGImage) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                isBarcodeExpanded = false
            }
        } label: {
            VStack(spacing: 10) {
                Image(decorative: image, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 220, maxHeight: 150)
                Text(barcode.altText ?? barcode.message)
                    .font(.caption.weight(.semibold).monospaced())
                    .foregroundStyle(Color.black.opacity(0.84))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(String(localized: "Tap to close"))
                    .font(.caption2)
                    .foregroundStyle(Color.black.opacity(0.45))
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 18, y: 6)
        }
        .buttonStyle(.plain)
    }

    private func triggerCopied(_ id: String) {
        copiedFieldID = id
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            if copiedFieldID == id { copiedFieldID = nil }
        }
    }
}

// MARK: - 2. MusicXML Engraved Sheet Music Stage (.musicxml / .mxl)

private nonisolated final class SheetSynthRenderState: @unchecked Sendable {
    struct Voice {
        var freq: Double
        var phase: Double
        var amp: Double
        var remainingSamples: Int
        var totalSamples: Int
    }

    private var lock = os_unfair_lock_s()
    private var voices: [Voice] = []
    private let sampleRate: Double = 44_100.0

    func trigger(midiNote: Int, durationSeconds: Double, velocity: Double = 0.28) {
        let freq = 440.0 * pow(2.0, Double(midiNote - 69) / 12.0)
        let samples = max(2200, Int(min(durationSeconds, 2.5) * sampleRate))
        os_unfair_lock_lock(&lock)
        if voices.count >= 12 { voices.removeFirst() }
        voices.append(Voice(freq: freq, phase: 0, amp: velocity, remainingSamples: samples, totalSamples: samples))
        os_unfair_lock_unlock(&lock)
    }

    func clearAll() {
        os_unfair_lock_lock(&lock)
        voices.removeAll()
        os_unfair_lock_unlock(&lock)
    }

    func render(frameCount: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>?) {
        guard os_unfair_lock_trylock(&lock) else {
            for i in 0..<frameCount {
                left[i] = 0
                right?[i] = 0
            }
            return
        }
        defer { os_unfair_lock_unlock(&lock) }

        let twoPi = Double.pi * 2.0
        let invSR = 1.0 / sampleRate
        let attackSamples = 260.0

        for i in 0..<frameCount {
            var mix = 0.0
            var vIdx = voices.count - 1
            while vIdx >= 0 {
                var v = voices[vIdx]
                let elapsed = Double(v.totalSamples - v.remainingSamples)
                let attack = min(1.0, elapsed / attackSamples)
                let progress = elapsed / Double(max(1, v.totalSamples))
                let decay = exp(-progress * 3.4)
                let sample = (sin(v.phase) + 0.28 * sin(v.phase * 2.0) + 0.10 * sin(v.phase * 3.0)) * 0.72
                mix += sample * v.amp * attack * decay
                v.phase += twoPi * v.freq * invSR
                if v.phase >= twoPi { v.phase -= twoPi }
                v.remainingSamples -= 1
                if v.remainingSamples <= 0 {
                    voices.remove(at: vIdx)
                } else {
                    voices[vIdx] = v
                }
                vIdx -= 1
            }
            let clamped = Float(tanh(mix * 0.9))
            left[i] = clamped
            right?[i] = clamped
        }
    }
}

@Observable
private final class StudioSheetMusicPlayer {
    var isPlaying = false
    var currentBeat: Double = 0
    var activeNoteIDs = Set<Int>()
    var transposeSemitones: Int = 0
    var tempoMultiplier: Double = 1.0

    private var engine: AVAudioEngine?
    private let renderState = SheetSynthRenderState()
    private var playTask: Task<Void, Never>?

    func togglePlay(score: StudioParsedMusicXMLScore) {
        if isPlaying {
            stop()
        } else {
            start(score: score)
        }
    }

    func stop() {
        isPlaying = false
        playTask?.cancel()
        playTask = nil
        renderState.clearAll()
        activeNoteIDs.removeAll()
        engine?.stop()
        engine = nil
    }

    func seek(beat: Double, totalBeats: Double) {
        currentBeat = min(max(0, beat), max(1, totalBeats))
    }

    func previewSingleNote(_ midiNote: Int) {
        ensureEngineRunning()
        renderState.trigger(midiNote: max(24, min(108, midiNote + transposeSemitones)), durationSeconds: 0.48, velocity: 0.30)
    }

    private func ensureEngineRunning() {
        if let engine, engine.isRunning { return }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        let eng = AVAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        let state = renderState
        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard let left = abl.first?.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let right = abl.count > 1 ? abl[1].mData?.assumingMemoryBound(to: Float.self) : nil
            state.render(frameCount: Int(frameCount), left: left, right: right)
            return noErr
        }
        eng.attach(node)
        eng.connect(node, to: eng.mainMixerNode, format: format)
        try? eng.start()
        self.engine = eng
    }

    private func start(score: StudioParsedMusicXMLScore) {
        ensureEngineRunning()
        if currentBeat >= score.totalBeats - 0.1 { currentBeat = 0 }
        isPlaying = true
        var lastTriggeredBeat = currentBeat - 0.001
        let sortedNotes = score.notes.filter { !$0.isRest && $0.midiNote >= 0 }

        playTask = Task { @MainActor [weak self] in
            var prevTick = ContinuousClock.now
            while let self, self.isPlaying, !Task.isCancelled {
                let now = ContinuousClock.now
                let dt = now - prevTick
                prevTick = now
                let dtSec = Double(dt.components.seconds) + Double(dt.components.attoseconds) / 1e18
                let beatsPerSec = (Double(max(40, score.tempoBPM)) * self.tempoMultiplier) / 60.0
                let nextBeat = self.currentBeat + dtSec * beatsPerSec

                for note in sortedNotes where note.startBeat > lastTriggeredBeat && note.startBeat <= nextBeat {
                    let durSec = max(0.12, note.durationBeats / max(0.5, beatsPerSec))
                    let pitched = max(24, min(108, note.midiNote + self.transposeSemitones))
                    self.renderState.trigger(midiNote: pitched, durationSeconds: durSec, velocity: 0.24)
                }
                lastTriggeredBeat = nextBeat
                self.currentBeat = nextBeat
                self.activeNoteIDs = Set(sortedNotes.filter { nextBeat >= $0.startBeat && nextBeat <= $0.startBeat + $0.durationBeats }.map(\.id))

                if nextBeat >= score.totalBeats {
                    self.currentBeat = 0
                    self.stop()
                    break
                }
                try? await Task.sleep(for: .milliseconds(24))
            }
        }
    }
}

struct StudioInteractiveSheetMusicStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color, Color?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var score: StudioParsedMusicXMLScore?
    @State private var player = StudioSheetMusicPlayer()
    @State private var copiedNotation = false

    private let measureWidth: CGFloat = 148
    private let leadingHeaderWidth: CGFloat = 68

    var body: some View {
        Group {
            if let score {
                VStack(alignment: .leading, spacing: 10) {
                    // Score Header Row
                    HStack(spacing: 8) {
                        Text(score.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        Text("\(score.keyName) · \(score.beatsPerMeasure)/\(score.beatType) · \(Int((Double(score.tempoBPM) * player.tempoMultiplier).rounded())) BPM")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                    }

                    // Engraved 5-Line Vector Staff Canvas
                    ScrollView(.horizontal, showsIndicators: false) {
                        let canvasWidth = leadingHeaderWidth + CGFloat(max(1, score.measureCount)) * measureWidth + 24
                        let canvasHeight: CGFloat = isCompact ? 116 : 132

                        Canvas { ctx, size in
                            drawEngravedStaff(ctx: ctx, size: size, score: score)
                        }
                        .frame(width: canvasWidth, height: canvasHeight)
                        .contentShape(Rectangle())
                        .onTapGesture { loc in
                            let relX = max(0, loc.x - leadingHeaderWidth)
                            let targetBeat = Double(relX / measureWidth) * Double(max(1, score.beatsPerMeasure))
                            player.seek(beat: targetBeat, totalBeats: score.totalBeats)
                            if let nearest = score.notes.filter({ !$0.isRest && $0.midiNote >= 0 }).min(by: { abs($0.startBeat - targetBeat) < abs($1.startBeat - targetBeat) }) {
                                player.previewSingleNote(nearest.midiNote)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(colorScheme == .dark ? Color.white.opacity(0.05) : Color.white.opacity(0.72))
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(accentColor.opacity(colorScheme == .dark ? 0.25 : 0.16), lineWidth: 0.75)
                    }

                    // Minimal Tactile Controls
                    HStack(spacing: 8) {
                        Button {
                            player.togglePlay(score: score)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .contentTransition(.symbolEffect(.replace))
                                Text(player.isPlaying ? String(localized: "Pause") : String(localized: "Play"))
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 13)
                            .frame(height: 29)
                            .background(accentColor, in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        GlassEffectContainer(spacing: 4) {
                            HStack(spacing: 4) {
                                Button {
                                    player.transposeSemitones = max(-12, player.transposeSemitones - 1)
                                } label: {
                                    Image(systemName: "minus")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .frame(width: 24, height: 26)
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())

                                Text(player.transposeSemitones == 0 ? "0 st" : "\(player.transposeSemitones > 0 ? "+" : "")\(player.transposeSemitones) st")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(player.transposeSemitones == 0 ? .secondary : accentColor)
                                    .frame(minWidth: 34)
                                    .contentTransition(.numericText())

                                Button {
                                    player.transposeSemitones = min(12, player.transposeSemitones + 1)
                                } label: {
                                    Image(systemName: "plus")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .frame(width: 24, height: 26)
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                        }

                        Button {
                            if player.tempoMultiplier < 0.9 { player.tempoMultiplier = 1.0 }
                            else if player.tempoMultiplier < 1.15 { player.tempoMultiplier = 1.25 }
                            else { player.tempoMultiplier = 0.75 }
                        } label: {
                            Text(String(format: "%.2g×", player.tempoMultiplier))
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 9)
                                .frame(height: 27)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        Spacer(minLength: 4)

                        Button {
                            onCopyText(score.toCompactNotationText())
                            copiedNotation = true
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(1.4))
                                copiedNotation = false
                            }
                        } label: {
                            Image(systemName: copiedNotation ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(copiedNotation ? .green : .secondary)
                                .frame(width: 28, height: 28)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help(String(localized: "Copy note sequence"))
                    }
                }
                .padding(14)
                .background {
                    LiquidGlassControlSurface(cornerRadius: 16, isHighlighted: player.isPlaying, accentTint: accentColor)
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .frame(height: 140)
            }
        }
        .task(id: url) {
            let loaded = await Task.detached(priority: .userInitiated) {
                StudioParsedMusicXMLScore.parse(url: url)
            }.value
            score = loaded
            onAccentChanged(Color(red: 0.42, green: 0.36, blue: 0.96), Color(red: 0.16, green: 0.72, blue: 0.92))
        }
        .onDisappear {
            player.stop()
        }
    }

    private func drawEngravedStaff(ctx: GraphicsContext, size: CGSize, score: StudioParsedMusicXMLScore) {
        let isDark = colorScheme == .dark
        let lineSpacing: CGFloat = 11.0
        let staffTop: CGFloat = (size.height - lineSpacing * 4) * 0.48
        let staffBottom: CGFloat = staffTop + lineSpacing * 4
        let lineColor = isDark ? Color.white.opacity(0.24) : Color.black.opacity(0.22)
        let inkColor = isDark ? Color.white.opacity(0.92) : Color.black.opacity(0.86)

        // 5 horizontal staff lines
        for i in 0..<5 {
            let y = staffTop + CGFloat(i) * lineSpacing
            var path = Path()
            path.move(to: CGPoint(x: 12, y: y))
            path.addLine(to: CGPoint(x: size.width - 12, y: y))
            ctx.stroke(path, with: .color(lineColor), lineWidth: 0.85)
        }

        // Clef glyph
        let clefSymbol = score.clefSign == "F" ? "𝄢" : "𝄞"
        let clefText = Text(clefSymbol)
            .font(.system(size: score.clefSign == "F" ? 32 : 42))
            .foregroundColor(inkColor)
        ctx.draw(clefText, at: CGPoint(x: 28, y: staffTop + lineSpacing * (score.clefSign == "F" ? 1.7 : 2.1)))

        // Time signature
        let topTime = Text("\(score.beatsPerMeasure)").font(.system(size: 14, weight: .heavy, design: .serif)).foregroundColor(inkColor)
        let botTime = Text("\(score.beatType)").font(.system(size: 14, weight: .heavy, design: .serif)).foregroundColor(inkColor)
        ctx.draw(topTime, at: CGPoint(x: 52, y: staffTop + lineSpacing * 1.0))
        ctx.draw(botTime, at: CGPoint(x: 52, y: staffTop + lineSpacing * 3.0))

        // Measure barlines & numbers
        let beatsPM = Double(max(1, score.beatsPerMeasure))
        for m in 0...score.measureCount {
            let x = leadingHeaderWidth + CGFloat(m) * measureWidth
            var bar = Path()
            bar.move(to: CGPoint(x: x, y: staffTop))
            bar.addLine(to: CGPoint(x: x, y: staffBottom))
            let isFinal = (m == score.measureCount)
            ctx.stroke(bar, with: .color(isFinal ? inkColor : lineColor.opacity(1.3)), lineWidth: isFinal ? 2.2 : 0.9)
            if isFinal {
                var inner = Path()
                inner.move(to: CGPoint(x: x - 4, y: staffTop))
                inner.addLine(to: CGPoint(x: x - 4, y: staffBottom))
                ctx.stroke(inner, with: .color(inkColor.opacity(0.8)), lineWidth: 0.9)
            } else {
                let num = Text("\(m + 1)").font(.system(size: 8.5, weight: .medium, design: .rounded)).foregroundColor(.secondary)
                ctx.draw(num, at: CGPoint(x: x + 9, y: staffTop - 12))
            }
        }

        // Reference bottom staff line diatonic step from C4: Treble E4 = 2, Bass G2 = -10
        let bottomLineStep = score.clefSign == "F" ? -10 : 2
        let halfStepY = lineSpacing / 2.0

        // Notes & rests
        for note in score.notes {
            let x = leadingHeaderWidth + CGFloat(note.startBeat / beatsPM) * measureWidth + 14
            if note.isRest {
                let restRect = CGRect(x: x - 4, y: staffTop + lineSpacing * 1.65, width: 8, height: 3.5)
                ctx.fill(Path(roundedRect: restRect, cornerRadius: 1.5), with: .color(inkColor.opacity(0.45)))
                continue
            }

            let stepShift = Int((Double(player.transposeSemitones) * 7.0 / 12.0).rounded())
            let diatonic = note.diatonicStepFromC4 + stepShift
            let stepsAboveBottom = diatonic - bottomLineStep
            let clampedSteps = max(-4, min(12, stepsAboveBottom))
            let y = staffBottom - CGFloat(clampedSteps) * halfStepY
            let isActive = player.activeNoteIDs.contains(note.id)
            let noteColor = isActive ? accentColor : inkColor

            // Ledger lines above or below staff
            if clampedSteps <= -2 {
                for lStep in stride(from: -2, through: clampedSteps, by: -2) {
                    let ly = staffBottom - CGFloat(lStep) * halfStepY
                    var lPath = Path()
                    lPath.move(to: CGPoint(x: x - 9, y: ly))
                    lPath.addLine(to: CGPoint(x: x + 9, y: ly))
                    ctx.stroke(lPath, with: .color(lineColor.opacity(1.5)), lineWidth: 0.9)
                }
            } else if clampedSteps >= 10 {
                for lStep in stride(from: 10, through: clampedSteps, by: 2) {
                    let ly = staffBottom - CGFloat(lStep) * halfStepY
                    var lPath = Path()
                    lPath.move(to: CGPoint(x: x - 9, y: ly))
                    lPath.addLine(to: CGPoint(x: x + 9, y: ly))
                    ctx.stroke(lPath, with: .color(lineColor.opacity(1.5)), lineWidth: 0.9)
                }
            }

            if isActive {
                let glowRect = CGRect(x: x - 11, y: y - 9, width: 22, height: 18)
                ctx.fill(Path(ellipseIn: glowRect), with: .color(accentColor.opacity(0.28)))
            }

            // Notehead (hollow for whole/half, filled for quarter/eighth/16th)
            let headRect = CGRect(x: x - 5.6, y: y - 4.0, width: 11.2, height: 8.0)
            let isHollow = note.noteType == "whole" || note.noteType == "half"
            if isHollow {
                ctx.stroke(Path(ellipseIn: headRect), with: .color(noteColor), lineWidth: 1.7)
            } else {
                ctx.fill(Path(ellipseIn: headRect), with: .color(noteColor))
            }

            // Accidental symbol
            if note.alter != 0 {
                let acc = Text(note.alter > 0 ? "♯" : "♭").font(.system(size: 10, weight: .bold)).foregroundColor(noteColor)
                ctx.draw(acc, at: CGPoint(x: x - 10, y: y))
            }

            // Stem (omit on whole notes)
            if note.noteType != "whole" {
                let stemUp = clampedSteps < 4
                let sx = stemUp ? (x + 5.0) : (x - 5.0)
                let syEnd = stemUp ? (y - 26) : (y + 26)
                var stem = Path()
                stem.move(to: CGPoint(x: sx, y: y))
                stem.addLine(to: CGPoint(x: sx, y: syEnd))
                ctx.stroke(stem, with: .color(noteColor), lineWidth: 1.25)

                if note.noteType == "eighth" || note.noteType == "16th" {
                    var flag = Path()
                    flag.move(to: CGPoint(x: sx, y: syEnd))
                    flag.addQuadCurve(
                        to: CGPoint(x: sx + (stemUp ? 7 : 6), y: syEnd + (stemUp ? 11 : -11)),
                        control: CGPoint(x: sx + 8, y: syEnd + (stemUp ? 3 : -3))
                    )
                    ctx.stroke(flag, with: .color(noteColor), lineWidth: 1.4)
                }
            }

            // Subtle pitch caption under bottom staff for first note of non-chord beats
            if !note.isChord && note.durationBeats >= 0.5 {
                let lbl = Text(note.pitchLabel)
                    .font(.system(size: 7.5, weight: isActive ? .bold : .medium, design: .rounded))
                    .foregroundColor(isActive ? accentColor : .secondary.opacity(0.75))
                ctx.draw(lbl, at: CGPoint(x: x, y: staffBottom + 20))
            }
        }

        // Luminous Playhead Line
        let playX = leadingHeaderWidth + CGFloat(player.currentBeat / beatsPM) * measureWidth + 14
        var cursor = Path()
        cursor.move(to: CGPoint(x: playX, y: staffTop - 10))
        cursor.addLine(to: CGPoint(x: playX, y: staffBottom + 10))
        ctx.stroke(cursor, with: .color(accentColor.opacity(player.isPlaying ? 0.95 : 0.45)), lineWidth: player.isPlaying ? 2.2 : 1.2)
    }
}

// MARK: - 3. Anki Interactive 3D-Flip & Swipeable Flashcard Deck Stage (.apkg)

struct StudioInteractiveFlashcardDeckStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color, Color?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var deck: StudioParsedAnkiDeck?
    @State private var orderedCards: [StudioParsedAnkiCard] = []
    @State private var currentIndex = 0
    @State private var isFlipped = false
    @State private var showHint = false
    @State private var dragOffset: CGSize = .zero
    @State private var knownIDs = Set<Int>()
    @State private var reviewIDs = Set<Int>()
    @State private var copiedCSV = false
    @State private var hapticTick = 0

    var body: some View {
        Group {
            if let deck, !orderedCards.isEmpty {
                let safeIdx = min(max(0, currentIndex), orderedCards.count - 1)
                let card = orderedCards[safeIdx]
                let swipeFraction = min(max(dragOffset.width / 110.0, -1.0), 1.0)
                let swipeTint: Color = swipeFraction > 0.12 ? .green : (swipeFraction < -0.12 ? .orange : accentColor)

                VStack(spacing: 12) {
                    // Header status row
                    HStack(spacing: 8) {
                        Text(deck.deckName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if !knownIDs.isEmpty {
                            HStack(spacing: 3) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 9.5))
                                Text("\(knownIDs.count)")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                            }
                            .foregroundStyle(.green)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Color.green.opacity(colorScheme == .dark ? 0.20 : 0.12), in: Capsule())
                        }

                        Text("\(safeIdx + 1) / \(orderedCards.count)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                    }

                    // Physical 3-Layer Stacked Liquid Glass Cards
                    ZStack {
                        if orderedCards.count >= 3 {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(accentColor.opacity(colorScheme == .dark ? 0.08 : 0.05))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                                }
                                .scaleEffect(0.92)
                                .offset(y: 12)
                        }
                        if orderedCards.count >= 2 {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(accentColor.opacity(colorScheme == .dark ? 0.12 : 0.07))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                                }
                                .scaleEffect(0.96)
                                .offset(y: 6)
                        }

                        // Active front/back flippable card
                        ZStack {
                            cardFace(
                                badge: String(localized: "QUESTION"),
                                text: card.front,
                                hint: showHint ? card.hint : nil,
                                hasHiddenHint: !showHint && card.hint != nil,
                                tags: card.tags,
                                isAnswer: false,
                                rimTint: swipeTint
                            )
                            .opacity(isFlipped ? 0 : 1)

                            cardFace(
                                badge: String(localized: "ANSWER"),
                                text: card.back,
                                hint: nil,
                                hasHiddenHint: false,
                                tags: card.tags,
                                isAnswer: true,
                                rimTint: swipeTint
                            )
                            .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
                            .opacity(isFlipped ? 1 : 0)
                        }
                        .rotation3DEffect(.degrees(isFlipped ? 180 : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.58)
                        .offset(x: dragOffset.width, y: dragOffset.height * 0.22)
                        .rotationEffect(.degrees(Double(dragOffset.width) * 0.045))
                        .onTapGesture {
                            hapticTick += 1
                            withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.78)) {
                                isFlipped.toggle()
                            }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 12)
                                .onChanged { value in
                                    dragOffset = value.translation
                                }
                                .onEnded { value in
                                    if value.translation.width > 78 {
                                        markAndAdvance(card: card, known: true)
                                    } else if value.translation.width < -78 {
                                        markAndAdvance(card: card, known: false)
                                    } else {
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.72)) {
                                            dragOffset = .zero
                                        }
                                    }
                                }
                        )
                        .overlay(alignment: .topLeading) {
                            if swipeFraction > 0.22 {
                                Text(String(localized: "KNOW"))
                                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                                    .foregroundStyle(.green)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .glassEffect(.regular.tint(.green.opacity(0.22)), in: Capsule())
                                    .padding(12)
                            }
                        }
                        .overlay(alignment: .topTrailing) {
                            if swipeFraction < -0.22 {
                                Text(String(localized: "REVIEW"))
                                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .glassEffect(.regular.tint(.orange.opacity(0.22)), in: Capsule())
                                    .padding(12)
                            }
                        }
                    }
                    .frame(height: isCompact ? 168 : 186)
                    .padding(.bottom, 6)

                    // Thin progress mastery strip
                    GeometryReader { geo in
                        let ratio = Double(knownIDs.count) / Double(max(1, orderedCards.count))
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.08))
                            Capsule()
                                .fill(LinearGradient(colors: [accentColor, .green], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(ratio > 0 ? 8 : 0, geo.size.width * ratio))
                                .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.84), value: ratio)
                        }
                    }
                    .frame(height: 3.5)

                    // Compact single-row Liquid Glass deck bar
                    HStack(spacing: 8) {
                        GlassEffectContainer(spacing: 5) {
                            HStack(spacing: 5) {
                                Button {
                                    stepCard(delta: -1)
                                } label: {
                                    Image(systemName: "chevron.left")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .frame(width: 28, height: 28)
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())

                                Button {
                                    markAndAdvance(card: card, known: false)
                                } label: {
                                    Image(systemName: "arrow.counterclockwise")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.orange)
                                        .frame(width: 28, height: 28)
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                                .help(String(localized: "Mark for review"))

                                Button {
                                    markAndAdvance(card: card, known: true)
                                } label: {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(.green)
                                        .frame(width: 28, height: 28)
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                                .help(String(localized: "Mark as known"))

                                Button {
                                    stepCard(delta: 1)
                                } label: {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .frame(width: 28, height: 28)
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                        }

                        Spacer(minLength: 4)

                        GlassEffectContainer(spacing: 5) {
                            HStack(spacing: 5) {
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.80)) {
                                        orderedCards.shuffle()
                                        currentIndex = 0
                                        isFlipped = false
                                        showHint = false
                                    }
                                } label: {
                                    Image(systemName: "shuffle")
                                        .font(.system(size: 10, weight: .semibold))
                                        .frame(width: 28, height: 28)
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                                .help(String(localized: "Shuffle deck"))

                                Button {
                                    onCopyText(deck.toCSVText())
                                    copiedCSV = true
                                    Task { @MainActor in
                                        try? await Task.sleep(for: .seconds(1.4))
                                        copiedCSV = false
                                    }
                                } label: {
                                    Label(
                                        copiedCSV ? String(localized: "Copied") : String(localized: "CSV"),
                                        systemImage: copiedCSV ? "checkmark" : "tablecells"
                                    )
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(copiedCSV ? .green : .primary)
                                    .padding(.horizontal, 9)
                                    .frame(height: 28)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                        }
                    }
                }
                .padding(14)
                .background {
                    LiquidGlassControlSurface(cornerRadius: 16, isHighlighted: false, accentTint: accentColor)
                }
                #if os(iOS)
                .sensoryFeedback(.impact(weight: .light, intensity: 0.65), trigger: hapticTick)
                #endif
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .frame(height: 160)
            }
        }
        .task(id: url) {
            let loaded = await Task.detached(priority: .userInitiated) {
                StudioParsedAnkiDeck.parse(url: url, maxCards: 200)
            }.value
            deck = loaded
            orderedCards = loaded?.cards ?? []
            currentIndex = 0
            isFlipped = false
            showHint = false
            knownIDs.removeAll()
            reviewIDs.removeAll()
            onAccentChanged(Color(red: 0.10, green: 0.66, blue: 0.88), Color(red: 0.24, green: 0.80, blue: 0.62))
        }
    }

    @ViewBuilder
    private func cardFace(
        badge: String,
        text: String,
        hint: String?,
        hasHiddenHint: Bool,
        tags: [String],
        isAnswer: Bool,
        rimTint: Color
    ) -> some View {
        VStack(spacing: 10) {
            HStack {
                Text(badge)
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(0.6)
                    .foregroundStyle(isAnswer ? .green : accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background((isAnswer ? Color.green : accentColor).opacity(colorScheme == .dark ? 0.20 : 0.12), in: Capsule())

                Spacer()

                if let firstTag = tags.first {
                    Text("#\(firstTag)")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer(minLength: 2)

            ScrollView(.vertical, showsIndicators: false) {
                Text(text)
                    .font(isAnswer ? .subheadline.weight(.medium) : .headline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            .frame(maxHeight: 92)

            if let hint {
                Text(hint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .transition(.opacity)
            } else if hasHiddenHint {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { showHint = true }
                } label: {
                    Label(String(localized: "Show hint"), systemImage: "lightbulb")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 0)

            Text(isAnswer ? String(localized: "Swipe right if known · left to review") : String(localized: "Tap card to flip"))
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    colorScheme == .dark
                        ? Color(red: 0.10, green: 0.13, blue: 0.18).opacity(0.95)
                        : Color.white.opacity(0.94)
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [rimTint.opacity(0.55), Color.white.opacity(colorScheme == .dark ? 0.14 : 0.70), rimTint.opacity(0.28)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.1
                )
        }
        .shadow(color: rimTint.opacity(colorScheme == .dark ? 0.24 : 0.12), radius: 12, y: 5)
    }

    private func stepCard(delta: Int) {
        guard !orderedCards.isEmpty else { return }
        hapticTick += 1
        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82)) {
            currentIndex = (currentIndex + delta + orderedCards.count) % orderedCards.count
            isFlipped = false
            showHint = false
            dragOffset = .zero
        }
    }

    private func markAndAdvance(card: StudioParsedAnkiCard, known: Bool) {
        hapticTick += 1
        if known {
            knownIDs.insert(card.id)
            reviewIDs.remove(card.id)
        } else {
            reviewIDs.insert(card.id)
            knownIDs.remove(card.id)
        }
        let flyX: CGFloat = known ? 260 : -260
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            dragOffset = CGSize(width: flyX, height: 12)
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(140))
            dragOffset = .zero
            isFlipped = false
            showHint = false
            if !orderedCards.isEmpty {
                currentIndex = (currentIndex + 1) % orderedCards.count
            }
        }
    }
}

// MARK: - 4. Unified & Split Diff Patch Stage (.diff / .patch)

struct StudioInteractiveDiffStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color, Color?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var parsed: StudioParsedUnifiedDiff?
    @State private var selectedFileIndex = 0
    @State private var selectedHunkIndex = 0
    @State private var isSplitMode = false
    @State private var copiedPatch = false

    var body: some View {
        Group {
            if let parsed, !parsed.files.isEmpty {
                let fileIdx = min(max(0, selectedFileIndex), parsed.files.count - 1)
                let activeFile = parsed.files[fileIdx]
                let hunkIdx = min(max(0, selectedHunkIndex), max(0, activeFile.hunks.count - 1))

                VStack(alignment: .leading, spacing: 10) {
                    // Header with +N / -M badges & Unified/Split switch
                    HStack(spacing: 8) {
                        Text(activeFile.displayName)
                            .font(.caption.weight(.semibold).monospaced())
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        HStack(spacing: 4) {
                            Text("+\(parsed.totalAdditions)")
                                .foregroundStyle(.green)
                            Text("-\(parsed.totalDeletions)")
                                .foregroundStyle(.pink)
                        }
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .glassEffect(.regular, in: Capsule())

                        Spacer(minLength: 4)

                        if !isCompact {
                            GlassEffectContainer(spacing: 2) {
                                HStack(spacing: 2) {
                                    modePill(title: String(localized: "Unified"), active: !isSplitMode) {
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                                            isSplitMode = false
                                        }
                                    }
                                    modePill(title: String(localized: "Split"), active: isSplitMode) {
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                                            isSplitMode = true
                                        }
                                    }
                                }
                            }
                        }

                        Button {
                            onCopyText(parsed.rawText)
                            copiedPatch = true
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(1.4))
                                copiedPatch = false
                            }
                        } label: {
                            Image(systemName: copiedPatch ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(copiedPatch ? .green : .secondary)
                                .frame(width: 26, height: 26)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help(String(localized: "Copy unified patch"))
                    }

                    // Optional multi-file tabs
                    if parsed.files.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(Array(parsed.files.enumerated()), id: \.offset) { idx, df in
                                    Button {
                                        selectedFileIndex = idx
                                        selectedHunkIndex = 0
                                    } label: {
                                        Text(df.displayName)
                                            .font(.caption2.weight(idx == fileIdx ? .bold : .medium).monospaced())
                                            .foregroundStyle(idx == fileIdx ? accentColor : .secondary)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 4)
                                            .glassEffect(
                                                idx == fileIdx ? .regular.tint(accentColor.opacity(0.20)) : .regular,
                                                in: Capsule()
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    // Diff Hunk Body
                    if !activeFile.hunks.isEmpty {
                        let hunk = activeFile.hunks[hunkIdx]
                        VStack(alignment: .leading, spacing: 0) {
                            HStack {
                                Text(hunk.header)
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer()
                                if activeFile.hunks.count > 1 {
                                    HStack(spacing: 4) {
                                        Button {
                                            selectedHunkIndex = (hunkIdx - 1 + activeFile.hunks.count) % activeFile.hunks.count
                                        } label: {
                                            Image(systemName: "chevron.up").font(.system(size: 9, weight: .bold))
                                        }
                                        .buttonStyle(.plain)
                                        Text("\(hunkIdx + 1)/\(activeFile.hunks.count)")
                                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                        Button {
                                            selectedHunkIndex = (hunkIdx + 1) % activeFile.hunks.count
                                        } label: {
                                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045))

                            ScrollView([.vertical, .horizontal], showsIndicators: true) {
                                LazyVStack(alignment: .leading, spacing: 0) {
                                    if isSplitMode && !isCompact {
                                        ForEach(Array(buildSplitRows(from: hunk.lines).enumerated()), id: \.offset) { _, pair in
                                            HStack(spacing: 0) {
                                                splitCell(pair.left, isLeft: true)
                                                Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1)
                                                splitCell(pair.right, isLeft: false)
                                            }
                                        }
                                    } else {
                                        ForEach(hunk.lines.prefix(200)) { line in
                                            unifiedRow(line)
                                        }
                                    }
                                }
                            }
                            .frame(maxHeight: isCompact ? 176 : 210)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                        }
                    }
                }
                .padding(14)
                .background {
                    LiquidGlassControlSurface(cornerRadius: 16, isHighlighted: false, accentTint: accentColor)
                }
            } else {
                Text(String(localized: "Files are identical — no diff hunks to display."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(18)
                    .background {
                        LiquidGlassControlSurface(cornerRadius: 16, isHighlighted: false, accentTint: accentColor)
                    }
            }
        }
        .task(id: url) {
            let loaded = await Task.detached(priority: .userInitiated) {
                StudioParsedUnifiedDiff.parse(url: url)
            }.value
            parsed = loaded
            selectedFileIndex = 0
            selectedHunkIndex = 0
            onAccentChanged(Color(red: 0.14, green: 0.72, blue: 0.50), Color(red: 0.90, green: 0.28, blue: 0.48))
        }
    }

    private func modePill(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(active ? .primary : .secondary)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .glassEffect(active ? .regular.tint(accentColor.opacity(0.22)) : .regular.interactive(), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func unifiedRow(_ line: StudioParsedDiffLine) -> some View {
        let isDark = colorScheme == .dark
        let rowBg: Color = switch line.kind {
        case .addition: Color.green.opacity(isDark ? 0.16 : 0.11)
        case .deletion: Color.pink.opacity(isDark ? 0.16 : 0.10)
        case .meta: Color.primary.opacity(0.04)
        case .context: .clear
        }
        let marker: String = switch line.kind {
        case .addition: "+"
        case .deletion: "-"
        default: " "
        }
        let markerColor: Color = switch line.kind {
        case .addition: .green
        case .deletion: .pink
        default: .secondary
        }
        return HStack(spacing: 0) {
            Text(line.oldLineNumber.map(String.init) ?? "")
                .frame(width: 28, alignment: .trailing)
                .foregroundStyle(.tertiary)
            Text(line.newLineNumber.map(String.init) ?? "")
                .frame(width: 28, alignment: .trailing)
                .foregroundStyle(.tertiary)
                .padding(.trailing, 6)
            Text(marker)
                .fontWeight(.bold)
                .foregroundStyle(markerColor)
                .frame(width: 12)
            Text(highlightedAttributedText(line))
                .foregroundStyle(.primary)
            Spacer(minLength: 12)
        }
        .font(.system(size: 10.5, design: .monospaced))
        .padding(.vertical, 1.5)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(rowBg)
    }

    private func splitCell(_ line: StudioParsedDiffLine?, isLeft: Bool) -> some View {
        let isDark = colorScheme == .dark
        let bg: Color = {
            guard let line else { return Color.primary.opacity(isDark ? 0.03 : 0.02) }
            if line.kind == .deletion { return Color.pink.opacity(isDark ? 0.16 : 0.10) }
            if line.kind == .addition { return Color.green.opacity(isDark ? 0.16 : 0.11) }
            return .clear
        }()
        return HStack(spacing: 4) {
            let num = isLeft ? line?.oldLineNumber : line?.newLineNumber
            Text(num.map(String.init) ?? "")
                .frame(width: 24, alignment: .trailing)
                .foregroundStyle(.tertiary)
            if let line {
                Text(highlightedAttributedText(line))
                    .foregroundStyle(.primary)
            }
            Spacer(minLength: 4)
        }
        .font(.system(size: 10, design: .monospaced))
        .padding(.vertical, 1.5)
        .padding(.horizontal, 5)
        .frame(minWidth: 230, maxWidth: .infinity, alignment: .leading)
        .background(bg)
    }

    private func highlightedAttributedText(_ line: StudioParsedDiffLine) -> AttributedString {
        var attr = AttributedString(line.text)
        guard let start = line.highlightStart, let len = line.highlightLength, len > 0 else {
            return attr
        }
        let chars = line.text
        if start < chars.count,
           let lo = chars.index(chars.startIndex, offsetBy: start, limitedBy: chars.endIndex),
           let hi = chars.index(lo, offsetBy: len, limitedBy: chars.endIndex),
           let aLo = AttributedString.Index(lo, within: attr),
           let aHi = AttributedString.Index(hi, within: attr) {
            let isDark = colorScheme == .dark
            attr[aLo..<aHi].backgroundColor = line.kind == .addition
                ? Color.green.opacity(isDark ? 0.36 : 0.28)
                : Color.pink.opacity(isDark ? 0.36 : 0.26)
        }
        return attr
    }

    private func buildSplitRows(from lines: [StudioParsedDiffLine]) -> [(left: StudioParsedDiffLine?, right: StudioParsedDiffLine?)] {
        var rows: [(StudioParsedDiffLine?, StudioParsedDiffLine?)] = []
        var i = 0
        while i < lines.count && rows.count < 160 {
            if lines[i].kind == .deletion {
                var dels: [StudioParsedDiffLine] = []
                while i < lines.count && lines[i].kind == .deletion { dels.append(lines[i]); i += 1 }
                var adds: [StudioParsedDiffLine] = []
                while i < lines.count && lines[i].kind == .addition { adds.append(lines[i]); i += 1 }
                let count = max(dels.count, adds.count)
                for k in 0..<count {
                    rows.append((k < dels.count ? dels[k] : nil, k < adds.count ? adds[k] : nil))
                }
            } else if lines[i].kind == .addition {
                rows.append((nil, lines[i])); i += 1
            } else {
                rows.append((lines[i], lines[i])); i += 1
            }
        }
        return rows
    }
}

// MARK: - 5. Apple Property List (.plist) & Xcode String Catalog (.xcstrings) Stage

struct StudioInteractivePlistCatalogStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color, Color?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var parsed: StudioParsedPlistOrCatalog?
    @State private var searchQuery = ""
    @State private var showMissingOnly = false
    @State private var copiedToken: String?

    var body: some View {
        Group {
            if let parsed {
                switch parsed.kind {
                case let .stringCatalog(sourceLang, totalKeys, missingTotal, mismatchCount, stats, entries):
                    stringCatalogView(
                        sourceLang: sourceLang,
                        totalKeys: totalKeys,
                        missingTotal: missingTotal,
                        mismatchCount: mismatchCount,
                        stats: stats,
                        entries: entries
                    )
                case let .plist(isBinary, nodes, prettyJSON, totalKeys):
                    plistTreeView(isBinary: isBinary, nodes: nodes, prettyJSON: prettyJSON, totalKeys: totalKeys)
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .frame(height: 140)
            }
        }
        .task(id: url) {
            let loaded = await Task.detached(priority: .userInitiated) {
                StudioParsedPlistOrCatalog.parse(url: url)
            }.value
            parsed = loaded
            if case .stringCatalog(_, _, let missing, _, _, _) = loaded?.kind {
                onAccentChanged(
                    missing == 0 ? Color(red: 0.10, green: 0.72, blue: 0.56) : Color(red: 0.24, green: 0.56, blue: 0.96),
                    Color(red: 0.44, green: 0.40, blue: 0.94)
                )
            } else {
                onAccentChanged(Color(red: 0.30, green: 0.52, blue: 0.96), .cyan)
            }
        }
    }

    private func stringCatalogView(
        sourceLang: String,
        totalKeys: Int,
        missingTotal: Int,
        mismatchCount: Int,
        stats: [StudioParsedCatalogLocaleStat],
        entries: [StudioParsedCatalogEntry]
    ) -> some View {
        let totalSlots = max(1, totalKeys * max(1, stats.count))
        let overallRatio = max(0, min(1, Double(totalSlots - missingTotal) / Double(totalSlots)))
        let overallPct = Int((overallRatio * 100.0).rounded())
        let filteredEntries: [StudioParsedCatalogEntry] = entries.filter { entry in
            if showMissingOnly && entry.missingLocales.isEmpty && !entry.hasSpecifierMismatch { return false }
            let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if q.isEmpty { return true }
            return entry.key.localizedCaseInsensitiveContains(q)
                || entry.sampleTranslations.contains { $0.value.localizedCaseInsensitiveContains(q) }
        }

        return VStack(alignment: .leading, spacing: 12) {
            // Top coverage ring + per-language bars
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .stroke(Color.primary.opacity(0.09), lineWidth: 5.5)
                    Circle()
                        .trim(from: 0, to: overallRatio)
                        .stroke(
                            AngularGradient(
                                colors: [accentColor, overallPct == 100 ? .green : .cyan, accentColor],
                                center: .center
                            ),
                            style: StrokeStyle(lineWidth: 5.5, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                    Text("\(overallPct)%")
                        .font(.system(size: 13, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(.primary)
                }
                .frame(width: 56, height: 56)

                VStack(alignment: .leading, spacing: 4) {
                    Text(String(localized: "\(totalKeys) keys · \(stats.count) languages (source: \(sourceLang))"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    HStack(spacing: 6) {
                        Text(missingTotal == 0 ? String(localized: "All translated") : String(localized: "\(missingTotal) missing"))
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(missingTotal == 0 ? .green : .orange)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background((missingTotal == 0 ? Color.green : Color.orange).opacity(colorScheme == .dark ? 0.20 : 0.12), in: Capsule())

                        if mismatchCount > 0 {
                            Text(String(localized: "\(mismatchCount) format alerts"))
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.pink)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.pink.opacity(colorScheme == .dark ? 0.20 : 0.12), in: Capsule())
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            // Locale bars strip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(stats) { stat in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 4) {
                                Text(stat.id)
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.primary)
                                Text("\(stat.coveragePercent)%")
                                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(stat.coveragePercent == 100 ? .green : .secondary)
                            }
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.08))
                                    Capsule()
                                        .fill(stat.coveragePercent == 100 ? Color.green : accentColor)
                                        .frame(width: max(3, g.size.width * stat.coverage))
                                }
                            }
                            .frame(width: 58, height: 3.5)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }

            // Filter & Search bar
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    TextField(String(localized: "Filter keys…"), text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.caption2)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .glassEffect(.regular, in: Capsule())

                Button {
                    showMissingOnly.toggle()
                } label: {
                    Text(showMissingOnly ? String(localized: "Missing") : String(localized: "All"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(showMissingOnly ? .orange : .primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .glassEffect(showMissingOnly ? .regular.tint(.orange.opacity(0.18)) : .regular.interactive(), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            // Sample keys preview
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(filteredEntries.prefix(30)) { entry in
                        Button {
                            onCopyText(entry.key)
                            copiedToken = entry.id
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(1.2))
                                if copiedToken == entry.id { copiedToken = nil }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Text(entry.key)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if !entry.missingLocales.isEmpty {
                                    Text(entry.missingLocales.prefix(3).joined(separator: ","))
                                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(.orange)
                                } else {
                                    Image(systemName: copiedToken == entry.id ? "checkmark" : "checkmark.circle.fill")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.green)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: isCompact ? 112 : 134)
        }
        .padding(14)
        .background {
            LiquidGlassControlSurface(cornerRadius: 16, isHighlighted: false, accentTint: accentColor)
        }
    }

    private func plistTreeView(
        isBinary: Bool,
        nodes: [StudioParsedPlistNode],
        prettyJSON: String,
        totalKeys: Int
    ) -> some View {
        let filtered: [StudioParsedPlistNode] = {
            let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty else { return nodes }
            return nodes.filter { $0.key.localizedCaseInsensitiveContains(q) || $0.valueSummary.localizedCaseInsensitiveContains(q) }
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(isBinary ? String(localized: "Binary Plist") : String(localized: "XML Plist"))
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(accentColor.opacity(colorScheme == .dark ? 0.20 : 0.12), in: Capsule())

                Text(String(localized: "\(totalKeys) entries"))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    onCopyText(prettyJSON)
                    copiedToken = "plist-json"
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.3))
                        if copiedToken == "plist-json" { copiedToken = nil }
                    }
                } label: {
                    Label(
                        copiedToken == "plist-json" ? String(localized: "Copied") : String(localized: "Copy JSON"),
                        systemImage: copiedToken == "plist-json" ? "checkmark" : "curlybraces"
                    )
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(copiedToken == "plist-json" ? .green : .primary)
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .glassEffect(.regular.interactive(), in: Capsule())
                }
                .buttonStyle(TactileGlassButtonStyle())
            }

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                TextField(String(localized: "Filter plist keys…"), text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.caption2)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .glassEffect(.regular, in: Capsule())

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(filtered.prefix(60)) { node in
                        Button {
                            onCopyText("\(node.key): \(node.valueSummary)")
                            copiedToken = node.id
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(1.2))
                                if copiedToken == node.id { copiedToken = nil }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(node.typeBadge)
                                    .font(.system(size: 8, weight: .heavy, design: .monospaced))
                                    .foregroundStyle(badgeColor(for: node.typeBadge))
                                    .padding(.horizontal, 4.5)
                                    .padding(.vertical, 1.5)
                                    .background(badgeColor(for: node.typeBadge).opacity(colorScheme == .dark ? 0.22 : 0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))

                                Text(node.key)
                                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)

                                Spacer(minLength: 6)

                                Text(copiedToken == node.id ? String(localized: "Copied") : node.valueSummary)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(copiedToken == node.id ? .green : .secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            .padding(.leading, CGFloat(min(node.depth, 5)) * 12 + 6)
                            .padding(.trailing, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(colorScheme == .dark ? 0.045 : 0.028), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: isCompact ? 140 : 172)
        }
        .padding(14)
        .background {
            LiquidGlassControlSurface(cornerRadius: 16, isHighlighted: false, accentTint: accentColor)
        }
    }

    private func badgeColor(for badge: String) -> Color {
        switch badge {
        case "STR": return .blue
        case "INT", "FLT": return .purple
        case "BOOL": return .green
        case "DATE": return .orange
        case "DATA": return .pink
        case "ARR": return .teal
        default: return accentColor
        }
    }
}

// MARK: - 6. Everyday Image Stage Floating Liquid Glass RGB Histogram Strip

struct StudioImageRGBHistogramStrip: View {
    let info: StudioImageOpticalInfo

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("RGB")
                    .font(.system(size: 8.5, weight: .heavy, design: .rounded))
                    .foregroundStyle(.secondary)
                if let cam = info.cameraModel, !cam.isEmpty {
                    Text(cam)
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let iso = info.isoValue {
                    Text("ISO \(iso)")
                        .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                if info.bitDepth > 8 {
                    Text("\(info.bitDepth)-bit")
                        .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(.cyan)
                }
            }

            Canvas { ctx, size in
                drawCurve(ctx: ctx, size: size, bins: info.redBins, color: Color(red: 1.0, green: 0.28, blue: 0.34))
                drawCurve(ctx: ctx, size: size, bins: info.greenBins, color: Color(red: 0.20, green: 0.88, blue: 0.46))
                drawCurve(ctx: ctx, size: size, bins: info.blueBins, color: Color(red: 0.24, green: 0.60, blue: 1.0))
                drawStroke(ctx: ctx, size: size, bins: info.lumaBins, color: Color.white.opacity(colorScheme == .dark ? 0.55 : 0.72))
            }
            .frame(width: 152, height: 42)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func curvePath(size: CGSize, bins: [Double], closed: Bool) -> Path {
        var p = Path()
        guard bins.count >= 2 else { return p }
        let stepX = size.width / CGFloat(bins.count - 1)
        if closed { p.move(to: CGPoint(x: 0, y: size.height)) }
        for (i, v) in bins.enumerated() {
            let x = CGFloat(i) * stepX
            let y = size.height - CGFloat(min(max(v, 0), 1)) * (size.height - 2)
            if i == 0 && !closed { p.move(to: CGPoint(x: x, y: y)) }
            else { p.addLine(to: CGPoint(x: x, y: y)) }
        }
        if closed {
            p.addLine(to: CGPoint(x: size.width, y: size.height))
            p.closeSubpath()
        }
        return p
    }

    private func drawCurve(ctx: GraphicsContext, size: CGSize, bins: [Double], color: Color) {
        let filled = curvePath(size: size, bins: bins, closed: true)
        ctx.fill(filled, with: .color(color.opacity(0.28)))
        let stroked = curvePath(size: size, bins: bins, closed: false)
        ctx.stroke(stroked, with: .color(color.opacity(0.82)), lineWidth: 1.0)
    }

    private func drawStroke(ctx: GraphicsContext, size: CGSize, bins: [Double], color: Color) {
        let stroked = curvePath(size: size, bins: bins, closed: false)
        ctx.stroke(stroked, with: .color(color), lineWidth: 0.9)
    }
}
