import Foundation
import SceneKit
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - Shared Zenith Color Helper

private func zenithColor(fromHex hex: String, fallback: Color = .accentColor) -> Color {
    let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
    guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else { return fallback }
    let r = Double((val >> 16) & 0xFF) / 255.0
    let g = Double((val >> 8) & 0xFF) / 255.0
    let b = Double(val & 0xFF) / 255.0
    return Color(red: r, green: g, blue: b)
}

// MARK: - 0. Breathing Refractive Liquid Glass Status Orb (In-Progress Execution View)

/// Radiant, minimal optical Liquid Glass orb that breathes with a phase-reactive conic specular halo
/// during live Studio execution and snaps into a crisp green checkmark on completion.
struct StudioLiquidStatusOrb: View {
    let symbolName: String
    let primaryTint: Color
    let secondaryTint: Color
    let isCompleted: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var haloRotation: Double = 0

    var body: some View {
        ZStack {
            // Soft outer optical bloom
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            primaryTint.opacity(colorScheme == .dark ? 0.36 : 0.22),
                            secondaryTint.opacity(colorScheme == .dark ? 0.14 : 0.08),
                            .clear
                        ],
                        center: .center,
                        startRadius: 2,
                        endRadius: 22
                    )
                )
                .frame(width: 40, height: 40)

            // Frosted Liquid Glass core sphere
            Circle()
                .fill(primaryTint.opacity(colorScheme == .dark ? 0.20 : 0.12))
                .frame(width: 34, height: 34)
                .glassEffect(.regular.tint(primaryTint.opacity(colorScheme == .dark ? 0.24 : 0.14)), in: Circle())

            // Rotating prismatic specular rim while active
            if !isCompleted && !reduceMotion {
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            stops: [
                                .init(color: primaryTint.opacity(0.05), location: 0.0),
                                .init(color: primaryTint.opacity(0.85), location: 0.28),
                                .init(color: Color.white.opacity(colorScheme == .dark ? 0.78 : 0.95), location: 0.42),
                                .init(color: secondaryTint.opacity(0.80), location: 0.56),
                                .init(color: primaryTint.opacity(0.05), location: 1.0)
                            ],
                            center: .center,
                            angle: .degrees(haloRotation)
                        ),
                        lineWidth: 1.6
                    )
                    .frame(width: 34, height: 34)
            } else {
                Circle()
                    .strokeBorder(primaryTint.opacity(0.45), lineWidth: 1.2)
                    .frame(width: 34, height: 34)
            }

            Image(systemName: isCompleted ? "checkmark" : symbolName)
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(isCompleted ? Color.green : primaryTint)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.pulse, options: .repeating, isActive: !isCompleted && !reduceMotion)
        }
        .frame(width: 36, height: 36)
        .onAppear {
            guard !reduceMotion && !isCompleted else { return }
            withAnimation(.linear(duration: 2.6).repeatForever(autoreverses: false)) {
                haloRotation = 360
            }
        }
    }
}

// MARK: - 1. Chameleon Interactive Lottie Vector Motion Stage (.lottie.json)

struct StudioInteractiveLottieStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var document: StudioLottieDocument? = nil
    @State private var isPlaying: Bool = true
    @State private var playbackSpeed: Double = 1.0
    @State private var manualProgress: Double = 0.0
    @State private var backdropMode: Int = 0 // 0: Liquid Glass, 1: Light, 2: Dark
    @State private var startReferenceDate: Date = .now
    @State private var copiedJSON: Bool = false

    private var speedLabel: String {
        if playbackSpeed == 0.5 { return "0.5×" }
        if playbackSpeed == 2.0 { return "2×" }
        return "1×"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                stageBackdrop

                if let doc = document {
                    TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isPlaying || reduceMotion)) { timeline in
                        let liveProgress: Double = {
                            if !isPlaying || reduceMotion { return manualProgress }
                            let elapsed = timeline.date.timeIntervalSince(startReferenceDate) * playbackSpeed
                            let dur = max(0.4, doc.durationSeconds)
                            return (elapsed.truncatingRemainder(dividingBy: dur) + dur).truncatingRemainder(dividingBy: dur) / dur
                        }()

                        Canvas { context, size in
                            drawLottieVectorFrame(doc: doc, progress: liveProgress, in: &context, size: size)
                        }
                    }
                } else {
                    ProgressView()
                }

                // Minimal floating Liquid Glass backdrop & speed controls
                GlassEffectContainer(spacing: 6) {
                    HStack(spacing: 6) {
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.78)) {
                                playbackSpeed = playbackSpeed == 1.0 ? 2.0 : (playbackSpeed == 2.0 ? 0.5 : 1.0)
                            }
                        } label: {
                            Text(speedLabel)
                                .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(backdropMode == 1 ? Color.black : Color.white)
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Playback speed")

                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80)) {
                                backdropMode = (backdropMode + 1) % 3
                            }
                        } label: {
                            Image(systemName: backdropMode == 0 ? "sparkles" : (backdropMode == 1 ? "sun.max.fill" : "moon.fill"))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(backdropMode == 1 ? Color.black : Color.white)
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 26, height: 26)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Switch canvas backdrop")
                    }
                }
                .padding(10)
            }
            .frame(maxWidth: .infinity)
            .frame(height: isCompact ? 204 : 240)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(backdropMode == 1 ? 0.65 : 0.20), lineWidth: 1)
            }

            // Compact tactile playback & scrubber bar
            HStack(spacing: 10) {
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.76)) {
                        isPlaying.toggle()
                        if isPlaying {
                            startReferenceDate = Date.now.addingTimeInterval(-manualProgress * (document?.durationSeconds ?? 2.0) / playbackSpeed)
                        }
                    }
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 30, height: 30)
                        .background(accentColor, in: Circle())
                }
                .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.06, pressedScale: 0.92))

                Slider(
                    value: Binding(
                        get: { manualProgress },
                        set: { newVal in
                            isPlaying = false
                            manualProgress = newVal
                        }
                    ),
                    in: 0...1
                )
                .tint(accentColor)

                Button {
                    if let raw = try? String(contentsOf: url, encoding: .utf8) {
                        onCopyText(raw)
                        copiedJSON = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.2))
                            copiedJSON = false
                        }
                    }
                } label: {
                    Text(copiedJSON ? "Copied" : "JSON")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(copiedJSON ? Color.green : Color.primary)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .glassEffect(.regular.interactive(), in: Capsule())
                }
                .buttonStyle(TactileGlassButtonStyle())
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: backdropMode)
        .sensoryFeedback(.impact(weight: .light), trigger: isPlaying)
        #endif
        .task(id: url) {
            let loaded = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url) else { return nil as StudioLottieDocument? }
                return StudioZenithAppleEngines.parseLottieAnimation(from: data)
            }.value
            document = loaded
            startReferenceDate = .now
            if let hex1 = loaded?.paletteHexes.first {
                let p = zenithColor(fromHex: hex1, fallback: accentColor)
                let s = loaded?.paletteHexes.dropFirst().first.map { zenithColor(fromHex: $0, fallback: .cyan) } ?? .cyan
                onAccentChanged?(p, s)
            }
        }
    }

    @ViewBuilder
    private var stageBackdrop: some View {
        if backdropMode == 1 {
            Color(red: 0.97, green: 0.98, blue: 1.0)
        } else if backdropMode == 2 {
            Color(red: 0.05, green: 0.06, blue: 0.10)
        } else {
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.10, blue: 0.20),
                    Color(red: 0.04, green: 0.06, blue: 0.12)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private func drawLottieVectorFrame(doc: StudioLottieDocument, progress: Double, in context: inout GraphicsContext, size: CGSize) {
        let cx = size.width * 0.5
        let cy = size.height * 0.5
        let baseR = min(size.width, size.height) * 0.34
        let t = progress * 2.0 * .pi
        let colors = doc.paletteHexes.map { zenithColor(fromHex: $0, fallback: accentColor) }
        let c0 = colors.first ?? accentColor
        let c1 = colors.count > 1 ? colors[1] : .cyan
        let c2 = colors.count > 2 ? colors[2] : .pink

        switch doc.presetStyle {
        case "equalizerWave":
            let bars = 7
            let spacing: CGFloat = 12
            let barW: CGFloat = 12
            let totalW = CGFloat(bars) * barW + CGFloat(bars - 1) * spacing
            for i in 0..<bars {
                let wave = 0.28 + 0.72 * (0.5 + 0.5 * sin(t * 2.0 + Double(i) * 0.85))
                let barH = max(16, baseR * 1.65 * wave)
                let x = cx - totalW * 0.5 + CGFloat(i) * (barW + spacing)
                let rect = CGRect(x: x, y: cy - barH * 0.5, width: barW, height: barH)
                let col = colors[i % max(1, colors.count)]
                context.fill(Path(roundedRect: rect, cornerRadius: 6), with: .color(col.opacity(0.92)))
            }

        case "spinnerRing":
            for ring in 0..<3 {
                let r = baseR * (0.58 + CGFloat(ring) * 0.26)
                let startDeg = (progress * 360.0 * (ring.isMultiple(of: 2) ? 1.0 : -1.0)) + Double(ring * 110)
                var arc = Path()
                arc.addArc(
                    center: CGPoint(x: cx, y: cy),
                    radius: r,
                    startAngle: .degrees(startDeg),
                    endAngle: .degrees(startDeg + 215 - Double(ring * 35)),
                    clockwise: false
                )
                let col = colors[ring % max(1, colors.count)]
                context.stroke(arc, with: .color(col.opacity(0.92 - Double(ring) * 0.16)), style: StrokeStyle(lineWidth: 6.5 - CGFloat(ring), lineCap: .round))
            }

        case "checkmarkBurst":
            let pulse = 0.88 + 0.14 * sin(t)
            let ringR = baseR * pulse
            context.fill(Path(ellipseIn: CGRect(x: cx - ringR, y: cy - ringR, width: ringR * 2, height: ringR * 2)), with: .color(c0.opacity(0.22)))
            context.stroke(Path(ellipseIn: CGRect(x: cx - ringR, y: cy - ringR, width: ringR * 2, height: ringR * 2)), with: .color(c0), style: StrokeStyle(lineWidth: 4.5))
            // Animated checkmark draw
            var check = Path()
            check.move(to: CGPoint(x: cx - baseR * 0.38, y: cy + baseR * 0.02))
            check.addLine(to: CGPoint(x: cx - baseR * 0.08, y: cy + baseR * 0.32))
            check.addLine(to: CGPoint(x: cx + baseR * 0.42, y: cy - baseR * 0.28))
            let trimEnd = min(1.0, max(0.15, progress * 1.45))
            context.stroke(check.trimmedPath(from: 0, to: trimEnd), with: .color(c1), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))

        case "orbitingNodes":
            let coreR = baseR * (0.30 + 0.06 * sin(t))
            context.fill(Path(ellipseIn: CGRect(x: cx - coreR, y: cy - coreR, width: coreR * 2, height: coreR * 2)), with: .color(c0))
            for i in 0..<3 {
                let orbitR = baseR * (0.62 + CGFloat(i) * 0.28)
                context.stroke(Path(ellipseIn: CGRect(x: cx - orbitR, y: cy - orbitR, width: orbitR * 2, height: orbitR * 2)), with: .color(Color.white.opacity(0.14)), lineWidth: 1)
                let angle = t * (i.isMultiple(of: 2) ? 1.0 : -1.0) + Double(i) * 2.1
                let nx = cx + cos(angle) * orbitR
                let ny = cy + sin(angle) * orbitR
                let nr: CGFloat = 9 - CGFloat(i) * 1.4
                let col = colors[i % max(1, colors.count)]
                context.fill(Path(ellipseIn: CGRect(x: nx - nr, y: ny - nr, width: nr * 2, height: nr * 2)), with: .color(col))
            }

        default: // pulseOrb (Liquid Glass refractive breathing orbs)
            for i in 0..<4 {
                let phase = t + Double(i) * 0.9
                let r = baseR * (0.48 + 0.46 * (0.5 + 0.5 * sin(phase)))
                let dx = cos(phase * 0.7) * 16
                let dy = sin(phase * 0.9) * 12
                let col = i == 0 ? c0 : (i == 1 ? c1 : c2)
                let rect = CGRect(x: cx + dx - r, y: cy + dy - r, width: r * 2, height: r * 2)
                context.fill(Path(ellipseIn: rect), with: .color(col.opacity(0.32)))
                context.stroke(Path(ellipseIn: rect), with: .color(col.opacity(0.75)), lineWidth: 1.6)
            }
        }
    }
}

// MARK: - 2. Chameleon Interactive MaterialX 3D PBR Stage (.mtlx)

private enum StudioMaterialPreviewGeometry: Int, CaseIterable {
    case sphere = 0
    case box = 1
    case torus = 2

    var symbol: String {
        switch self {
        case .sphere: "circle.fill"
        case .box: "cube.fill"
        case .torus: "torus"
        }
    }

    var next: StudioMaterialPreviewGeometry {
        StudioMaterialPreviewGeometry(rawValue: (rawValue + 1) % Self.allCases.count) ?? .sphere
    }
}

struct StudioInteractiveMaterialXStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var doc: StudioMaterialXDocument? = nil
    @State private var geometryKind: StudioMaterialPreviewGeometry = .sphere
    @State private var liveMetalness: Double = 0.75
    @State private var liveRoughness: Double = 0.25
    @State private var copiedXML: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                LinearGradient(
                    colors: [Color(red: 0.06, green: 0.08, blue: 0.14), Color(red: 0.02, green: 0.03, blue: 0.07)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                if let doc {
                    StudioMaterialXSceneView(
                        baseColorHex: doc.baseColorHex,
                        metalness: liveMetalness,
                        roughness: liveRoughness,
                        coat: doc.coat,
                        transmission: doc.transmission,
                        geometryKind: geometryKind,
                        autoSpin: !reduceMotion
                    )
                } else {
                    ProgressView()
                }

                // Minimal floating Liquid Glass geometry & copy pills
                HStack(spacing: 6) {
                    if let doc {
                        Text("\(doc.category.uppercased()) · IOR \(String(format: "%.2f", doc.ior))")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .glassEffect(.regular, in: Capsule())
                    }
                    Spacer()
                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 6) {
                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                                    geometryKind = geometryKind.next
                                }
                            } label: {
                                Image(systemName: geometryKind.symbol)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .contentTransition(.symbolEffect(.replace))
                                    .frame(width: 28, height: 28)
                                    .glassEffect(.regular.interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help("Switch 3D shader primitive")

                            Button {
                                if let raw = try? String(contentsOf: url, encoding: .utf8) {
                                    onCopyText(raw)
                                    copiedXML = true
                                    Task {
                                        try? await Task.sleep(for: .seconds(1.2))
                                        copiedXML = false
                                    }
                                }
                            } label: {
                                Text(copiedXML ? "Copied" : "MTLX")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(copiedXML ? Color.green : Color.white)
                                    .padding(.horizontal, 9)
                                    .frame(height: 28)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }
                    }
                }
                .padding(10)
            }
            .frame(maxWidth: .infinity)
            .frame(height: isCompact ? 210 : 248)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
            }

            // Live tactile PBR Roughness & Metalness sliders
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Metal")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int((liveMetalness * 100).rounded()))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.primary)
                    }
                    Slider(value: $liveMetalness, in: 0...1)
                        .tint(accentColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Roughness")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int((liveRoughness * 100).rounded()))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.primary)
                    }
                    Slider(value: $liveRoughness, in: 0.04...1)
                        .tint(accentColor)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background { LiquidGlassControlSurface(cornerRadius: 14) }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: geometryKind)
        #endif
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url) else { return nil as StudioMaterialXDocument? }
                return StudioZenithAppleEngines.parseMaterialX(from: data)
            }.value
            doc = parsed
            if let parsed {
                liveMetalness = parsed.metalness
                liveRoughness = parsed.roughness
                let p = zenithColor(fromHex: parsed.baseColorHex, fallback: accentColor)
                let s = zenithColor(fromHex: parsed.secondaryColorHex, fallback: .cyan)
                onAccentChanged?(p, s)
            }
        }
    }
}

#if os(macOS)
private struct StudioMaterialXSceneView: NSViewRepresentable {
    let baseColorHex: String
    let metalness: Double
    let roughness: Double
    let coat: Double
    let transmission: Double
    let geometryKind: StudioMaterialPreviewGeometry
    let autoSpin: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.allowsCameraControl = true
        view.antialiasingMode = .multisampling4X
        context.coordinator.setup(view: view, hex: baseColorHex, metal: metalness, rough: roughness, coat: coat, trans: transmission, kind: geometryKind, spin: autoSpin)
        return view
    }

    func updateNSView(_ nsView: SCNView, context: Context) {
        context.coordinator.update(hex: baseColorHex, metal: metalness, rough: roughness, coat: coat, trans: transmission, kind: geometryKind)
    }

    final class Coordinator {
        private var meshNode: SCNNode?
        private var currentKind: StudioMaterialPreviewGeometry = .sphere

        func setup(view: SCNView, hex: String, metal: Double, rough: Double, coat: Double, trans: Double, kind: StudioMaterialPreviewGeometry, spin: Bool) {
            let scene = SCNScene()
            let node = SCNNode(geometry: makeGeometry(kind: kind))
            scene.rootNode.addChildNode(node)
            meshNode = node
            currentKind = kind

            let cam = SCNNode()
            cam.camera = SCNCamera()
            cam.camera?.fieldOfView = 36
            cam.position = SCNVector3(0, 0.25, 3.1)
            cam.look(at: SCNVector3Zero)
            scene.rootNode.addChildNode(cam)

            let key = SCNNode()
            key.light = SCNLight()
            key.light?.type = .omni
            key.light?.intensity = 1500
            key.position = SCNVector3(2.8, 3.0, 3.2)
            scene.rootNode.addChildNode(key)

            let rim = SCNNode()
            rim.light = SCNLight()
            rim.light?.type = .omni
            rim.light?.color = NSColor(srgbRed: 0.42, green: 0.80, blue: 1.0, alpha: 1)
            rim.light?.intensity = 950
            rim.position = SCNVector3(-3.0, 1.4, -2.0)
            scene.rootNode.addChildNode(rim)

            let amb = SCNNode()
            amb.light = SCNLight()
            amb.light?.type = .ambient
            amb.light?.intensity = 420
            scene.rootNode.addChildNode(amb)

            if spin {
                let action = SCNAction.repeatForever(SCNAction.rotateBy(x: 0.2, y: CGFloat.pi * 2, z: 0, duration: 14))
                node.runAction(action)
            }

            view.scene = scene
            view.pointOfView = cam
            update(hex: hex, metal: metal, rough: rough, coat: coat, trans: trans, kind: kind)
        }

        func update(hex: String, metal: Double, rough: Double, coat: Double, trans: Double, kind: StudioMaterialPreviewGeometry) {
            guard let node = meshNode else { return }
            if currentKind != kind {
                currentKind = kind
                node.geometry = makeGeometry(kind: kind)
            }
            let cleaned = hex.replacingOccurrences(of: "#", with: "")
            let val = UInt64(cleaned, radix: 16) ?? 0x94A3B8
            let r = CGFloat((val >> 16) & 0xFF) / 255.0
            let g = CGFloat((val >> 8) & 0xFF) / 255.0
            let b = CGFloat(val & 0xFF) / 255.0

            let mat = SCNMaterial()
            mat.lightingModel = .physicallyBased
            mat.diffuse.contents = NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
            mat.metalness.contents = NSNumber(value: metal)
            mat.roughness.contents = NSNumber(value: rough)
            mat.clearCoat.contents = NSNumber(value: coat)
            mat.transparency = CGFloat(max(0.28, 1.0 - trans * 0.68))
            node.geometry?.materials = [mat]
        }

        private func makeGeometry(kind: StudioMaterialPreviewGeometry) -> SCNGeometry {
            switch kind {
            case .sphere:
                let s = SCNSphere(radius: 0.92)
                s.segmentCount = 64
                return s
            case .box:
                return SCNBox(width: 1.38, height: 1.38, length: 1.38, chamferRadius: 0.22)
            case .torus:
                let t = SCNTorus(ringRadius: 0.78, pipeRadius: 0.28)
                t.ringSegmentCount = 64
                t.pipeSegmentCount = 36
                return t
            }
        }
    }
}
#else
private struct StudioMaterialXSceneView: UIViewRepresentable {
    let baseColorHex: String
    let metalness: Double
    let roughness: Double
    let coat: Double
    let transmission: Double
    let geometryKind: StudioMaterialPreviewGeometry
    let autoSpin: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.allowsCameraControl = true
        view.antialiasingMode = .multisampling4X
        context.coordinator.setup(view: view, hex: baseColorHex, metal: metalness, rough: roughness, coat: coat, trans: transmission, kind: geometryKind, spin: autoSpin)
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        context.coordinator.update(hex: baseColorHex, metal: metalness, rough: roughness, coat: coat, trans: transmission, kind: geometryKind)
    }

    final class Coordinator {
        private var meshNode: SCNNode?
        private var currentKind: StudioMaterialPreviewGeometry = .sphere

        func setup(view: SCNView, hex: String, metal: Double, rough: Double, coat: Double, trans: Double, kind: StudioMaterialPreviewGeometry, spin: Bool) {
            let scene = SCNScene()
            let node = SCNNode(geometry: makeGeometry(kind: kind))
            scene.rootNode.addChildNode(node)
            meshNode = node
            currentKind = kind

            let cam = SCNNode()
            cam.camera = SCNCamera()
            cam.camera?.fieldOfView = 36
            cam.position = SCNVector3(0, 0.25, 3.1)
            cam.look(at: SCNVector3Zero)
            scene.rootNode.addChildNode(cam)

            let key = SCNNode()
            key.light = SCNLight()
            key.light?.type = .omni
            key.light?.intensity = 1500
            key.position = SCNVector3(2.8, 3.0, 3.2)
            scene.rootNode.addChildNode(key)

            let rim = SCNNode()
            rim.light = SCNLight()
            rim.light?.type = .omni
            rim.light?.color = UIColor(red: 0.42, green: 0.80, blue: 1.0, alpha: 1)
            rim.light?.intensity = 950
            rim.position = SCNVector3(-3.0, 1.4, -2.0)
            scene.rootNode.addChildNode(rim)

            let amb = SCNNode()
            amb.light = SCNLight()
            amb.light?.type = .ambient
            amb.light?.intensity = 420
            scene.rootNode.addChildNode(amb)

            if spin {
                let action = SCNAction.repeatForever(SCNAction.rotateBy(x: 0.2, y: CGFloat.pi * 2, z: 0, duration: 14))
                node.runAction(action)
            }

            view.scene = scene
            view.pointOfView = cam
            update(hex: hex, metal: metal, rough: rough, coat: coat, trans: trans, kind: kind)
        }

        func update(hex: String, metal: Double, rough: Double, coat: Double, trans: Double, kind: StudioMaterialPreviewGeometry) {
            guard let node = meshNode else { return }
            if currentKind != kind {
                currentKind = kind
                node.geometry = makeGeometry(kind: kind)
            }
            let cleaned = hex.replacingOccurrences(of: "#", with: "")
            let val = UInt64(cleaned, radix: 16) ?? 0x94A3B8
            let r = CGFloat((val >> 16) & 0xFF) / 255.0
            let g = CGFloat((val >> 8) & 0xFF) / 255.0
            let b = CGFloat(val & 0xFF) / 255.0

            let mat = SCNMaterial()
            mat.lightingModel = .physicallyBased
            mat.diffuse.contents = UIColor(red: r, green: g, blue: b, alpha: 1.0)
            mat.metalness.contents = NSNumber(value: metal)
            mat.roughness.contents = NSNumber(value: rough)
            mat.clearCoat.contents = NSNumber(value: coat)
            mat.transparency = CGFloat(max(0.28, 1.0 - trans * 0.68))
            node.geometry?.materials = [mat]
        }

        private func makeGeometry(kind: StudioMaterialPreviewGeometry) -> SCNGeometry {
            switch kind {
            case .sphere:
                let s = SCNSphere(radius: 0.92)
                s.segmentCount = 64
                return s
            case .box:
                return SCNBox(width: 1.38, height: 1.38, length: 1.38, chamferRadius: 0.22)
            case .torus:
                let t = SCNTorus(ringRadius: 0.78, pipeRadius: 0.28)
                t.ringSegmentCount = 64
                t.pipeSegmentCount = 36
                return t
            }
        }
    }
}
#endif

// MARK: - 3. Chameleon Interactive CAD 2D Blueprint Stage (.dxf)

struct StudioInteractiveCADBlueprintStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var doc: StudioDXFDocument? = nil
    @State private var hiddenLayers: Set<String> = []
    @State private var themeIndex: Int = 0 // 0: Blueprint, 1: Dark CAD, 2: Paper
    @State private var zoomScale: CGFloat = 1.0

    private var themeBG: [Color] {
        switch themeIndex {
        case 1: [Color(red: 0.06, green: 0.07, blue: 0.11), Color(red: 0.03, green: 0.04, blue: 0.06)]
        case 2: [Color(red: 0.98, green: 0.98, blue: 0.96), Color(red: 0.93, green: 0.94, blue: 0.92)]
        default: [Color(red: 0.05, green: 0.19, blue: 0.44), Color(red: 0.03, green: 0.12, blue: 0.30)]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                LinearGradient(colors: themeBG, startPoint: .topLeading, endPoint: .bottomTrailing)

                if let doc {
                    Canvas { context, size in
                        drawDXF(doc, in: &context, size: size)
                    }
                    .scaleEffect(zoomScale)
                    .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.80), value: zoomScale)
                } else {
                    ProgressView().tint(.cyan)
                }

                // Floating HUD & theme/zoom controls
                HStack {
                    if let doc {
                        Text(String(format: "%.0f × %.0f mm", doc.widthMM, doc.heightMM))
                            .font(.system(size: 10, weight: .bold, design: .monospaced).monospacedDigit())
                            .foregroundStyle(themeIndex == 2 ? Color.primary : Color.white)
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .glassEffect(.regular, in: Capsule())
                    }
                    Spacer()
                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 6) {
                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80)) {
                                    themeIndex = (themeIndex + 1) % 3
                                }
                            } label: {
                                Image(systemName: themeIndex == 0 ? "grid" : (themeIndex == 1 ? "moon.fill" : "sun.max.fill"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(themeIndex == 2 ? Color.primary : Color.white)
                                    .frame(width: 26, height: 26)
                                    .glassEffect(.regular.interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())

                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.80)) {
                                    zoomScale = zoomScale > 1.1 ? 1.0 : 1.4
                                }
                            } label: {
                                Image(systemName: zoomScale > 1.1 ? "minus.magnifyingglass" : "plus.magnifyingglass")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(themeIndex == 2 ? Color.primary : Color.white)
                                    .frame(width: 26, height: 26)
                                    .glassEffect(.regular.interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }
                    }
                }
                .padding(10)
            }
            .frame(maxWidth: .infinity)
            .frame(height: isCompact ? 216 : 256)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(themeIndex == 2 ? 0.55 : 0.20), lineWidth: 1)
            }

            // Interactive CAD Layer toggle strip
            if let layers = doc?.layers, !layers.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 6) {
                            ForEach(layers, id: \.self) { layer in
                                let isVisible = !hiddenLayers.contains(layer)
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.80)) {
                                        if isVisible { hiddenLayers.insert(layer) } else { hiddenLayers.remove(layer) }
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Circle()
                                            .fill(isVisible ? accentColor : Color.secondary.opacity(0.4))
                                            .frame(width: 6, height: 6)
                                        Text(layer)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(isVisible ? Color.primary : Color.secondary)
                                    }
                                    .padding(.horizontal, 9)
                                    .frame(height: 26)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                        }
                    }
                }
            }
        }
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil as StudioDXFDocument? }
                return StudioZenithAppleEngines.parseDXF(from: text)
            }.value
            doc = parsed
            onAccentChanged?(Color(red: 0.16, green: 0.62, blue: 1.0), Color(red: 0.08, green: 0.84, blue: 0.82))
        }
    }

    private func drawDXF(_ doc: StudioDXFDocument, in context: inout GraphicsContext, size: CGSize) {
        let isLight = themeIndex == 2
        let strokeColor: Color = isLight ? Color(red: 0.10, green: 0.16, blue: 0.28) : Color(red: 0.82, green: 0.94, blue: 1.0)
        let accentStroke: Color = isLight ? Color(red: 0.14, green: 0.46, blue: 0.92) : Color(red: 0.28, green: 0.88, blue: 1.0)

        // Subtle CAD grid
        var grid = Path()
        let step: CGFloat = 24
        for x in stride(from: step, to: size.width, by: step) {
            grid.move(to: CGPoint(x: x, y: 0))
            grid.addLine(to: CGPoint(x: x, y: size.height))
        }
        for y in stride(from: step, to: size.height, by: step) {
            grid.move(to: CGPoint(x: 0, y: y))
            grid.addLine(to: CGPoint(x: size.width, y: y))
        }
        context.stroke(grid, with: .color((isLight ? Color.black : Color.white).opacity(0.06)), lineWidth: 0.5)

        let scale = min((size.width - 42) / doc.widthMM, (size.height - 42) / doc.heightMM)
        let ox = (size.width - doc.widthMM * scale) * 0.5 - doc.minX * scale
        let oy = (size.height - doc.heightMM * scale) * 0.5 + doc.maxY * scale

        func pt(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: ox + x * scale, y: oy - y * scale)
        }

        for entity in doc.entities where !hiddenLayers.contains(entity.layerName) {
            switch entity {
            case .line(_, _, let x1, let y1, let x2, let y2):
                var p = Path()
                p.move(to: pt(x1, y1))
                p.addLine(to: pt(x2, y2))
                context.stroke(p, with: .color(strokeColor), lineWidth: 1.6)
            case .polyline(_, _, let pts, let closed):
                guard pts.count >= 2 else { continue }
                var p = Path()
                p.move(to: pt(pts[0].0, pts[0].1))
                for v in pts.dropFirst() { p.addLine(to: pt(v.0, v.1)) }
                if closed { p.closeSubpath() }
                context.fill(p, with: .color(accentStroke.opacity(isLight ? 0.06 : 0.10)))
                context.stroke(p, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.9, lineJoin: .round))
            case .circle(_, _, let cx, let cy, let r):
                let center = pt(cx, cy)
                let rr = max(3, r * scale)
                let rect = CGRect(x: center.x - rr, y: center.y - rr, width: rr * 2, height: rr * 2)
                context.stroke(Path(ellipseIn: rect), with: .color(accentStroke), style: StrokeStyle(lineWidth: 1.3, dash: [4, 3]))
            case .text(_, _, let x, let y, let content, _):
                let resolved = context.resolve(
                    Text(content)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(strokeColor.opacity(0.92))
                )
                context.draw(resolved, at: pt(x, y), anchor: .center)
            }
        }
    }
}

// MARK: - 4. Chameleon Interactive GraphQL Schema Explorer Stage (.graphql / .gql)

struct StudioInteractiveGraphQLStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var schema: StudioGraphQLSchema? = nil
    @State private var selectedTypeID: String? = nil
    @State private var copiedQuery: Bool = false

    private var activeType: StudioGraphQLTypeDef? {
        guard let types = schema?.types, !types.isEmpty else { return nil }
        if let id = selectedTypeID, let found = types.first(where: { $0.id == id }) { return found }
        return types.first
    }

    private func kindColor(_ kind: String, name: String) -> Color {
        if name == "Query" { return .blue }
        if name == "Mutation" { return .orange }
        if kind == "enum" { return .purple }
        if kind == "input" { return .teal }
        return accentColor
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let types = schema?.types, !types.isEmpty {
                // Morphing Liquid Glass type selector bar
                ScrollView(.horizontal, showsIndicators: false) {
                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 6) {
                            ForEach(types) { t in
                                let isSelected = activeType?.id == t.id
                                let kColor = kindColor(t.kind, name: t.name)
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80)) {
                                        selectedTypeID = t.id
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(t.kind.uppercased())
                                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                            .opacity(isSelected ? 0.88 : 0.65)
                                        Text(t.name)
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .foregroundStyle(isSelected ? Color.white : kColor)
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .background {
                                        if isSelected { Capsule().fill(kColor) }
                                    }
                                    .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                        }
                    }
                }

                // Active type field inspector
                if let active = activeType {
                    let kColor = kindColor(active.kind, name: active.name)
                    VStack(alignment: .leading, spacing: 6) {
                        if !active.enumValues.isEmpty {
                            HStack(spacing: 6) {
                                ForEach(active.enumValues, id: \.self) { val in
                                    Text(val)
                                        .font(.system(.caption2, design: .monospaced).weight(.semibold))
                                        .foregroundStyle(kColor)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(kColor.opacity(0.14), in: Capsule())
                                }
                            }
                        } else {
                            ScrollView {
                                VStack(spacing: 5) {
                                    ForEach(active.fields) { field in
                                        HStack(spacing: 6) {
                                            Text(field.name)
                                                .font(.system(.caption, design: .monospaced).weight(.semibold))
                                                .foregroundStyle(.primary)
                                            if let args = field.args {
                                                Text(args)
                                                    .font(.system(size: 10.5, design: .monospaced))
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                            Spacer(minLength: 4)
                                            Text(field.returnType)
                                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(field.isNonNull ? kColor : .secondary)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2.5)
                                                .background(kColor.opacity(colorScheme == .dark ? 0.18 : 0.10), in: Capsule())
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .background {
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .fill(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035))
                                        }
                                    }
                                }
                            }
                            .frame(maxHeight: isCompact ? 185 : 215)
                        }

                        HStack {
                            Text("\(active.fields.isEmpty ? active.enumValues.count : active.fields.count) members")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                let query = StudioZenithAppleEngines.generateSampleQuery(for: active)
                                onCopyText(query)
                                copiedQuery = true
                                Task {
                                    try? await Task.sleep(for: .seconds(1.2))
                                    copiedQuery = false
                                }
                            } label: {
                                Label(copiedQuery ? "Copied Query" : "Copy Query", systemImage: copiedQuery ? "checkmark" : "curlybraces")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(copiedQuery ? Color.green : kColor)
                                    .padding(.horizontal, 10)
                                    .frame(height: 26)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }
                    }
                    .padding(12)
                    .background { LiquidGlassControlSurface(cornerRadius: 16) }
                }
            } else {
                ProgressView()
            }
        }
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil as StudioGraphQLSchema? }
                return StudioZenithAppleEngines.parseGraphQLSchema(from: text)
            }.value
            schema = parsed
            selectedTypeID = parsed?.types.first?.id
            onAccentChanged?(Color(red: 0.88, green: 0.24, blue: 0.58), Color(red: 0.44, green: 0.36, blue: 0.96))
        }
    }
}

// MARK: - 5. Chameleon Interactive Apple Metal Shader Stage (.metal / .glsl)

struct StudioInteractiveShaderStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shader: StudioMetalShaderDocument? = nil
    @State private var showCode: Bool = false
    @State private var speed: Double = 1.0
    @State private var intensity: Double = 0.85
    @State private var copiedSwiftUI: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Top bar: Preview <-> MSL Code morph switcher + Copy SwiftUI button
            HStack(spacing: 8) {
                GlassEffectContainer(spacing: 2) {
                    HStack(spacing: 2) {
                        ForEach([(false, "Live GPU"), (true, "MSL Code")], id: \.0) { codeFlag, label in
                            let selected = showCode == codeFlag
                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80)) {
                                    showCode = codeFlag
                                }
                            } label: {
                                Text(label)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(selected ? Color.white : Color.secondary)
                                    .padding(.horizontal, 10)
                                    .frame(height: 26)
                                    .background {
                                        if selected { Capsule().fill(accentColor) }
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .glassEffect(.regular.interactive(), in: Capsule())
                }

                Spacer(minLength: 4)

                if let shader {
                    Button {
                        onCopyText(shader.swiftUISnippet)
                        copiedSwiftUI = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.2))
                            copiedSwiftUI = false
                        }
                    } label: {
                        Label(copiedSwiftUI ? "Copied" : "SwiftUI", systemImage: copiedSwiftUI ? "checkmark" : "swift")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(copiedSwiftUI ? Color.green : Color.primary)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .glassEffect(.regular.interactive(), in: Capsule())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                }
            }

            if let shader {
                if showCode {
                    StudioLiquidCodePreviewView(
                        code: shader.sourceCode,
                        fileExtension: "metal",
                        accentColor: accentColor,
                        maxHeight: isCompact ? 200 : 236
                    )
                    .padding(12)
                    .background { LiquidGlassControlSurface(cornerRadius: 16) }
                } else {
                    ZStack(alignment: .bottomLeading) {
                        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: reduceMotion)) { timeline in
                            let t = timeline.date.timeIntervalSinceReferenceDate * speed
                            Canvas { context, size in
                                drawProceduralShader(shader: shader, time: t, intensity: intensity, in: &context, size: size)
                            }
                        }

                        Text("\(shader.functionName)()")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .glassEffect(.regular, in: Capsule())
                            .padding(10)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: isCompact ? 196 : 230)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.26), lineWidth: 1)
                    }

                    // Minimal tactile Speed & Glow sliders
                    HStack(spacing: 14) {
                        HStack(spacing: 6) {
                            Image(systemName: "gauge.with.needle")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Slider(value: $speed, in: 0.2...2.5)
                                .tint(accentColor)
                        }
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Slider(value: $intensity, in: 0.25...1.4)
                                .tint(accentColor)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background { LiquidGlassControlSurface(cornerRadius: 14) }
                }
            } else {
                ProgressView()
            }
        }
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil as StudioMetalShaderDocument? }
                return StudioZenithAppleEngines.parseMetalShader(from: text)
            }.value
            shader = parsed
            if let parsed {
                let p = zenithColor(fromHex: parsed.primaryHex, fallback: accentColor)
                let s = zenithColor(fromHex: parsed.secondaryHex, fallback: .purple)
                onAccentChanged?(p, s)
            }
        }
    }

    private func drawProceduralShader(shader: StudioMetalShaderDocument, time: Double, intensity: Double, in context: inout GraphicsContext, size: CGSize) {
        let c1 = zenithColor(fromHex: shader.primaryHex, fallback: .cyan)
        let c2 = zenithColor(fromHex: shader.secondaryHex, fallback: .indigo)
        let c3 = zenithColor(fromHex: shader.accentHex, fallback: .pink)

        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .linearGradient(
                Gradient(colors: [c2.opacity(0.85), Color(red: 0.04, green: 0.06, blue: 0.14)]),
                startPoint: .zero,
                endPoint: CGPoint(x: size.width, y: size.height)
            )
        )

        let ribbons = shader.visualMode == "scanline" ? 18 : 5
        for i in 0..<ribbons {
            let fi = Double(i)
            if shader.visualMode == "scanline" {
                let y = (size.height / CGFloat(ribbons)) * CGFloat(i)
                let alpha = (0.12 + 0.12 * sin(time * 4.0 + fi)) * intensity
                context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 2.5)), with: .color(c1.opacity(alpha)))
            } else if shader.visualMode == "ripple" {
                let phase = (time * 0.55 + fi * 0.22).truncatingRemainder(dividingBy: 1.0)
                let r = max(8, CGFloat(phase) * max(size.width, size.height) * 0.55)
                let rect = CGRect(x: size.width * 0.5 - r, y: size.height * 0.5 - r, width: r * 2, height: r * 2)
                context.stroke(
                    Path(ellipseIn: rect),
                    with: .color((i.isMultiple(of: 2) ? c1 : c3).opacity((1.0 - phase) * 0.72 * intensity)),
                    lineWidth: 3.5
                )
            } else {
                let cx = size.width * (0.5 + 0.34 * sin(time * (0.65 + fi * 0.14) + fi * 1.4))
                let cy = size.height * (0.5 + 0.30 * cos(time * (0.55 + fi * 0.11) + fi * 1.8))
                let r = min(size.width, size.height) * CGFloat(0.42 + 0.12 * sin(time + fi))
                let col = i % 3 == 0 ? c1 : (i % 3 == 1 ? c2 : c3)
                context.fill(
                    Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)),
                    with: .radialGradient(
                        Gradient(colors: [col.opacity(min(0.88, 0.58 * intensity)), col.opacity(0.0)]),
                        center: CGPoint(x: cx, y: cy),
                        startRadius: 2,
                        endRadius: r
                    )
                )
            }
        }
    }
}
