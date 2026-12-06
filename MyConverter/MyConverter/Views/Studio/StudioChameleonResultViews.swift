import CoreLocation
import Foundation
import MapKit
import ModelIO
import SceneKit
import SceneKit.ModelIO
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - 1. Chameleon Optical Ambient Aura Layer

/// Subtle, GPU-friendly refractive caustic wash that lets the Result Glass Card inherit the live
/// chromatic personality of every output file while preserving crisp legibility in Light & Dark Mode.
struct StudioChameleonAuraOverlay: View {
    let primaryTint: Color
    let secondaryTint: Color
    let cornerRadius: CGFloat
    var shimmerTrigger: UUID? = nil
    var pointerLocation: UnitPoint? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shimmerPhase: CGFloat = -0.35
    @State private var shimmerOpacity: Double = 0

    var body: some View {
        if !reduceTransparency {
            let isDark = colorScheme == .dark
            ZStack {
                RadialGradient(
                    colors: [
                        primaryTint.opacity(isDark ? 0.16 : 0.085),
                        primaryTint.opacity(isDark ? 0.05 : 0.025),
                        .clear
                    ],
                    center: UnitPoint(x: 0.08, y: 0.06),
                    startRadius: 12,
                    endRadius: 310
                )

                RadialGradient(
                    colors: [
                        secondaryTint.opacity(isDark ? 0.13 : 0.065),
                        secondaryTint.opacity(isDark ? 0.04 : 0.018),
                        .clear
                    ],
                    center: UnitPoint(x: 0.94, y: 0.92),
                    startRadius: 10,
                    endRadius: 280
                )

                // Whisper-subtle optical caustic glint following the pointer on Liquid Glass
                if !reduceMotion, let loc = pointerLocation {
                    RadialGradient(
                        colors: [
                            Color.white.opacity(isDark ? 0.11 : 0.24),
                            primaryTint.opacity(isDark ? 0.10 : 0.06),
                            .clear
                        ],
                        center: loc,
                        startRadius: 4,
                        endRadius: 190
                    )
                    .blendMode(.plusLighter)
                    .transition(.opacity)
                }

                // One-shot prismatic Liquid Glass reveal sheen when a new result materializes
                if !reduceMotion && shimmerOpacity > 0.005 {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: max(0, shimmerPhase - 0.18)),
                            .init(color: primaryTint.opacity(isDark ? 0.16 : 0.10), location: max(0, min(1, shimmerPhase - 0.06))),
                            .init(color: Color.white.opacity(isDark ? 0.20 : 0.42), location: max(0, min(1, shimmerPhase))),
                            .init(color: secondaryTint.opacity(isDark ? 0.14 : 0.08), location: max(0, min(1, shimmerPhase + 0.06))),
                            .init(color: .clear, location: min(1, shimmerPhase + 0.18))
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .opacity(shimmerOpacity)
                    .blendMode(.plusLighter)
                }

                // Crisp chromatic top specular rim catching light like real optical glass
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                primaryTint.opacity(isDark ? 0.44 : 0.32),
                                Color.white.opacity(isDark ? 0.16 : 0.68),
                                secondaryTint.opacity(isDark ? 0.36 : 0.24)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.0
                    )

                // Pointer-responsive prismatic optical edge refraction along the glass rim
                if !reduceMotion, let loc = pointerLocation {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            AngularGradient(
                                stops: [
                                    .init(color: .clear, location: 0.0),
                                    .init(color: primaryTint.opacity(isDark ? 0.55 : 0.42), location: 0.18),
                                    .init(color: Color.white.opacity(isDark ? 0.48 : 0.85), location: 0.28),
                                    .init(color: secondaryTint.opacity(isDark ? 0.52 : 0.38), location: 0.38),
                                    .init(color: .clear, location: 0.58),
                                    .init(color: .clear, location: 1.0)
                                ],
                                center: loc
                            ),
                            lineWidth: 1.25
                        )
                        .blendMode(.plusLighter)
                        .transition(.opacity)
                }

                // Whisper-thin recessed top optical bevel sheen (gives tactile crystal thickness on macOS & iOS/iPadOS)
                RoundedRectangle(cornerRadius: max(4, cornerRadius - 1), style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isDark ? 0.20 : 0.56),
                                .clear,
                                secondaryTint.opacity(isDark ? 0.10 : 0.06)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
                    .padding(1)
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .allowsHitTesting(false)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.48), value: primaryTint)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.48), value: secondaryTint)
            .task(id: shimmerTrigger) {
                guard !reduceMotion, shimmerTrigger != nil else { return }
                shimmerPhase = -0.25
                shimmerOpacity = 1.0
                withAnimation(.easeOut(duration: 0.85)) {
                    shimmerPhase = 1.25
                }
                try? await Task.sleep(for: .milliseconds(550))
                withAnimation(.easeOut(duration: 0.35)) {
                    shimmerOpacity = 0
                }
            }
        }
    }
}

// MARK: - 2. Interactive 3D Liquid Glass Turntable Stage (.usdz / .obj / .scn / .dae)

enum Studio3DLightingMood: Int, CaseIterable {
    case studioDaylight = 0
    case obsidianPrism = 1
    case warmGallery = 2

    var symbolName: String {
        switch self {
        case .studioDaylight: return "sun.max.fill"
        case .obsidianPrism: return "sparkles"
        case .warmGallery: return "lamp.desk.fill"
        }
    }

    var accentColors: (primary: Color, secondary: Color) {
        switch self {
        case .studioDaylight:
            return (Color(red: 0.36, green: 0.44, blue: 0.96), Color(red: 0.08, green: 0.72, blue: 0.92))
        case .obsidianPrism:
            return (Color(red: 0.58, green: 0.32, blue: 0.98), Color(red: 0.12, green: 0.84, blue: 0.82))
        case .warmGallery:
            return (Color(red: 0.94, green: 0.52, blue: 0.22), Color(red: 0.88, green: 0.34, blue: 0.48))
        }
    }

    var next: Studio3DLightingMood {
        Studio3DLightingMood(rawValue: (rawValue + 1) % Self.allCases.count) ?? .studioDaylight
    }
}

struct StudioInteractive3DModelStage: View {
    let url: URL
    let fileExtension: String
    let isCompact: Bool
    let onPreviewAR: () -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isAutoSpinning = true
    @State private var isWireframe = false
    @State private var lightingMood: Studio3DLightingMood = .studioDaylight
    @State private var cameraResetToken = 0
    @State private var meshNodeCount: Int = 0
    @State private var triangleCount: Int = 0
    @State private var hasInteracted = false

    private var stageGradient: [Color] {
        switch lightingMood {
        case .studioDaylight:
            return colorScheme == .dark
                ? [Color(red: 0.09, green: 0.12, blue: 0.20), Color(red: 0.04, green: 0.06, blue: 0.11)]
                : [Color(red: 0.90, green: 0.94, blue: 1.00), Color(red: 0.82, green: 0.88, blue: 0.97)]
        case .obsidianPrism:
            return [Color(red: 0.07, green: 0.05, blue: 0.16), Color(red: 0.02, green: 0.04, blue: 0.09)]
        case .warmGallery:
            return colorScheme == .dark
                ? [Color(red: 0.16, green: 0.10, blue: 0.08), Color(red: 0.07, green: 0.05, blue: 0.06)]
                : [Color(red: 0.98, green: 0.93, blue: 0.88), Color(red: 0.92, green: 0.86, blue: 0.82)]
        }
    }

    var body: some View {
        let accents = lightingMood.accentColors

        ZStack {
            LinearGradient(
                colors: stageGradient,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Soft optical spotlight behind the 3D object
            RadialGradient(
                colors: [
                    accents.primary.opacity(lightingMood == .obsidianPrism || colorScheme == .dark ? 0.26 : 0.18),
                    accents.secondary.opacity(0.08),
                    .clear
                ],
                center: .center,
                startRadius: 12,
                endRadius: 190
            )
            .allowsHitTesting(false)

            StudioSceneKitTurntableRepresentable(
                url: url,
                isAutoSpinning: isAutoSpinning && !reduceMotion,
                isWireframe: isWireframe,
                lightingMood: lightingMood,
                cameraResetToken: cameraResetToken,
                onLoadedStats: { count, tris in
                    meshNodeCount = count
                    triangleCount = tris
                }
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 4).onChanged { _ in
                    if !hasInteracted {
                        withAnimation(.easeOut(duration: 0.22)) {
                            hasInteracted = true
                        }
                    }
                }
            )
        }
        .frame(maxWidth: .infinity)
        .frame(height: isCompact ? 228 : 272)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .topLeading) {
            HStack(spacing: 5) {
                Image(systemName: "arkit")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(accents.primary)
                Text(
                    triangleCount >= 1000
                        ? "\(fileExtension.uppercased()) · 3D · \(String(format: "%.1fK", Double(triangleCount) / 1000.0))▲"
                        : (meshNodeCount > 0 ? "\(fileExtension.uppercased()) · 3D · \(meshNodeCount)" : "\(fileExtension.uppercased()) · 3D AR")
                )
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .glassEffect(.regular, in: Capsule())
            .padding(10)
            .allowsHitTesting(false)
        }
        .overlay(alignment: .topTrailing) {
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.78)) {
                            isAutoSpinning.toggle()
                        }
                    } label: {
                        Image(systemName: "rotate.3d")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(isAutoSpinning ? Color.white : Color.primary)
                            .frame(width: 28, height: 28)
                            .background {
                                if isAutoSpinning {
                                    Circle().fill(accents.primary)
                                }
                            }
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help(isAutoSpinning ? String(localized: "Pause 3D orbit") : String(localized: "Auto-orbit 3D model"))

                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.78)) {
                            isWireframe.toggle()
                        }
                    } label: {
                        Image(systemName: "grid")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(isWireframe ? Color.white : Color.primary)
                            .frame(width: 28, height: 28)
                            .background {
                                if isWireframe {
                                    Circle().fill(accents.primary)
                                }
                            }
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help(String(localized: "Toggle wireframe X-Ray"))

                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.80)) {
                            lightingMood = lightingMood.next
                        }
                        let nextAccents = lightingMood.accentColors
                        onAccentChanged?(nextAccents.primary, nextAccents.secondary)
                    } label: {
                        Image(systemName: lightingMood.symbolName)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.primary)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 28, height: 28)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help(String(localized: "Switch studio lighting"))

                    Button {
                        cameraResetToken &+= 1
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 28, height: 28)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help(String(localized: "Reset 3D camera"))

                    Button(action: onPreviewAR) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 28, height: 28)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help(String(localized: "Quick Look 3D / AR"))
                }
            }
            .padding(10)
        }
        .overlay(alignment: .bottom) {
            if !hasInteracted {
                HStack(spacing: 5) {
                    Image(systemName: "hand.draw.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("Drag to orbit 360°")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .glassEffect(.regular, in: Capsule())
                .padding(.bottom, 10)
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [accents.primary.opacity(0.45), accents.secondary.opacity(0.25), Color.white.opacity(0.14)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: lightingMood)
        .sensoryFeedback(.impact(weight: .light), trigger: cameraResetToken)
        #endif
        .onAppear {
            onAccentChanged?(accents.primary, accents.secondary)
        }
    }
}

private func studioLoad3DScene(from url: URL) -> (scene: SCNScene?, meshCount: Int, triangleCount: Int) {
    let ext = url.pathExtension.lowercased()
    var loaded: SCNScene?
    if ext == "stl" || ext == "ply" || ext == "obj" {
        let asset = MDLAsset(url: url)
        if asset.count > 0 {
            loaded = SCNScene(mdlAsset: asset)
        }
    }
    if loaded == nil {
        loaded = try? SCNScene(url: url, options: [.checkConsistency: true])
    }
    if loaded == nil {
        let asset = MDLAsset(url: url)
        if asset.count > 0 {
            loaded = SCNScene(mdlAsset: asset)
        }
    }
    guard let loaded else { return (nil, 0, 0) }
    var meshes = 0
    var tris = 0
    let isUntexturedRelief = (ext == "stl")
    loaded.rootNode.enumerateChildNodes { node, _ in
        guard let geom = node.geometry else { return }
        meshes += 1
        for el in geom.elements where el.primitiveType == .triangles {
            tris += el.primitiveCount
        }
        if isUntexturedRelief {
            let mat = SCNMaterial()
            mat.lightingModel = .physicallyBased
            #if os(macOS)
            mat.diffuse.contents = NSColor(srgbRed: 0.90, green: 0.92, blue: 0.96, alpha: 1.0)
            #else
            mat.diffuse.contents = UIColor(red: 0.90, green: 0.92, blue: 0.96, alpha: 1.0)
            #endif
            mat.roughness.contents = NSNumber(value: 0.34)
            mat.metalness.contents = NSNumber(value: 0.14)
            mat.isDoubleSided = true
            geom.materials = [mat]
        }
    }
    return (loaded, meshes, tris)
}

#if os(macOS)
private struct StudioSceneKitTurntableRepresentable: NSViewRepresentable {
    let url: URL
    let isAutoSpinning: Bool
    let isWireframe: Bool
    let lightingMood: Studio3DLightingMood
    let cameraResetToken: Int
    let onLoadedStats: (Int, Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = .multisampling4X
        context.coordinator.configure(view: view, url: url, mood: lightingMood, spinning: isAutoSpinning, wireframe: isWireframe, onStats: onLoadedStats)
        return view
    }

    func updateNSView(_ nsView: SCNView, context: Context) {
        context.coordinator.update(view: nsView, url: url, mood: lightingMood, spinning: isAutoSpinning, wireframe: isWireframe, resetToken: cameraResetToken, onStats: onLoadedStats)
    }

    final class Coordinator {
        private var loadedURL: URL?
        private var lastResetToken: Int = 0
        private var modelContainer: SCNNode?
        private var keyLightNode: SCNNode?
        private var rimLightNode: SCNNode?
        private var ambientNode: SCNNode?
        private var cameraNode: SCNNode?

        func configure(view: SCNView, url: URL, mood: Studio3DLightingMood, spinning: Bool, wireframe: Bool, onStats: (Int, Int) -> Void) {
            loadedURL = url
            let scene = SCNScene()
            let container = SCNNode()
            container.name = "StudioTurntableRoot"

            let result = studioLoad3DScene(from: url)
            if let loaded = result.scene {
                for child in loaded.rootNode.childNodes {
                    container.addChildNode(child)
                }
                // Center model around origin for smooth 360° turntable orbiting
                let (minB, maxB) = container.boundingBox
                let cx = (minB.x + maxB.x) * 0.5
                let cy = (minB.y + maxB.y) * 0.5
                let cz = (minB.z + maxB.z) * 0.5
                for child in container.childNodes {
                    child.position = SCNVector3(child.position.x - cx, child.position.y - cy, child.position.z - cz)
                }
            }
            scene.rootNode.addChildNode(container)
            modelContainer = container

            let (minB, maxB) = container.boundingBox
            let extent = max(maxB.x - minB.x, max(maxB.y - minB.y, max(maxB.z - minB.z, 0.25)))
            let camNode = SCNNode()
            let cam = SCNCamera()
            cam.fieldOfView = 38
            cam.automaticallyAdjustsZRange = true
            camNode.camera = cam
            camNode.position = SCNVector3(0, Float(extent) * 0.14, Float(extent) * 2.15)
            camNode.look(at: SCNVector3Zero)
            scene.rootNode.addChildNode(camNode)
            cameraNode = camNode

            let key = SCNNode()
            key.light = SCNLight()
            key.light?.type = .omni
            key.position = SCNVector3(Float(extent) * 1.8, Float(extent) * 2.1, Float(extent) * 2.4)
            scene.rootNode.addChildNode(key)
            keyLightNode = key

            let rim = SCNNode()
            rim.light = SCNLight()
            rim.light?.type = .omni
            rim.position = SCNVector3(-Float(extent) * 2.0, Float(extent) * 1.1, -Float(extent) * 1.4)
            scene.rootNode.addChildNode(rim)
            rimLightNode = rim

            let amb = SCNNode()
            amb.light = SCNLight()
            amb.light?.type = .ambient
            scene.rootNode.addChildNode(amb)
            ambientNode = amb

            view.scene = scene
            view.pointOfView = camNode
            view.debugOptions = wireframe ? [.renderAsWireframe] : []
            applyMood(mood)
            applySpin(spinning)
            onStats(result.meshCount, result.triangleCount)
        }

        func update(view: SCNView, url: URL, mood: Studio3DLightingMood, spinning: Bool, wireframe: Bool, resetToken: Int, onStats: (Int, Int) -> Void) {
            if loadedURL != url {
                configure(view: view, url: url, mood: mood, spinning: spinning, wireframe: wireframe, onStats: onStats)
                lastResetToken = resetToken
                return
            }
            view.debugOptions = wireframe ? [.renderAsWireframe] : []
            applyMood(mood)
            applySpin(spinning)
            if resetToken != lastResetToken, let cam = cameraNode {
                lastResetToken = resetToken
                SCNTransaction.begin()
                SCNTransaction.animationDuration = 0.42
                view.pointOfView = cam
                modelContainer?.eulerAngles = SCNVector3Zero
                SCNTransaction.commit()
            }
        }

        private func applyMood(_ mood: Studio3DLightingMood) {
            switch mood {
            case .studioDaylight:
                keyLightNode?.light?.color = NSColor(srgbRed: 1.0, green: 0.99, blue: 0.98, alpha: 1)
                keyLightNode?.light?.intensity = 1200
                rimLightNode?.light?.color = NSColor(srgbRed: 0.52, green: 0.78, blue: 1.0, alpha: 1)
                rimLightNode?.light?.intensity = 650
                ambientNode?.light?.color = NSColor(srgbRed: 0.75, green: 0.80, blue: 0.90, alpha: 1)
                ambientNode?.light?.intensity = 520
            case .obsidianPrism:
                keyLightNode?.light?.color = NSColor(srgbRed: 0.65, green: 0.48, blue: 1.0, alpha: 1)
                keyLightNode?.light?.intensity = 1350
                rimLightNode?.light?.color = NSColor(srgbRed: 0.14, green: 0.95, blue: 0.88, alpha: 1)
                rimLightNode?.light?.intensity = 1050
                ambientNode?.light?.color = NSColor(srgbRed: 0.30, green: 0.36, blue: 0.56, alpha: 1)
                ambientNode?.light?.intensity = 340
            case .warmGallery:
                keyLightNode?.light?.color = NSColor(srgbRed: 1.0, green: 0.84, blue: 0.64, alpha: 1)
                keyLightNode?.light?.intensity = 1300
                rimLightNode?.light?.color = NSColor(srgbRed: 1.0, green: 0.56, blue: 0.42, alpha: 1)
                rimLightNode?.light?.intensity = 720
                ambientNode?.light?.color = NSColor(srgbRed: 0.86, green: 0.74, blue: 0.64, alpha: 1)
                ambientNode?.light?.intensity = 460
            }
        }

        private func applySpin(_ spinning: Bool) {
            guard let node = modelContainer else { return }
            if spinning {
                if node.action(forKey: "studioSpin") == nil {
                    let spin = SCNAction.repeatForever(SCNAction.rotateBy(x: 0, y: CGFloat.pi * 2, z: 0, duration: 18.0))
                    node.runAction(spin, forKey: "studioSpin")
                }
            } else {
                node.removeAction(forKey: "studioSpin")
            }
        }
    }
}
#else
private struct StudioSceneKitTurntableRepresentable: UIViewRepresentable {
    let url: URL
    let isAutoSpinning: Bool
    let isWireframe: Bool
    let lightingMood: Studio3DLightingMood
    let cameraResetToken: Int
    let onLoadedStats: (Int, Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = .multisampling4X
        context.coordinator.configure(view: view, url: url, mood: lightingMood, spinning: isAutoSpinning, wireframe: isWireframe, onStats: onLoadedStats)
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        context.coordinator.update(view: uiView, url: url, mood: lightingMood, spinning: isAutoSpinning, wireframe: isWireframe, resetToken: cameraResetToken, onStats: onLoadedStats)
    }

    final class Coordinator {
        private var loadedURL: URL?
        private var lastResetToken: Int = 0
        private var modelContainer: SCNNode?
        private var keyLightNode: SCNNode?
        private var rimLightNode: SCNNode?
        private var ambientNode: SCNNode?
        private var cameraNode: SCNNode?

        func configure(view: SCNView, url: URL, mood: Studio3DLightingMood, spinning: Bool, wireframe: Bool, onStats: (Int, Int) -> Void) {
            loadedURL = url
            let scene = SCNScene()
            let container = SCNNode()
            container.name = "StudioTurntableRoot"

            let result = studioLoad3DScene(from: url)
            if let loaded = result.scene {
                for child in loaded.rootNode.childNodes {
                    container.addChildNode(child)
                }
                let (minB, maxB) = container.boundingBox
                let cx = (minB.x + maxB.x) * 0.5
                let cy = (minB.y + maxB.y) * 0.5
                let cz = (minB.z + maxB.z) * 0.5
                for child in container.childNodes {
                    child.position = SCNVector3(child.position.x - cx, child.position.y - cy, child.position.z - cz)
                }
            }
            scene.rootNode.addChildNode(container)
            modelContainer = container

            let (minB, maxB) = container.boundingBox
            let extent = max(maxB.x - minB.x, max(maxB.y - minB.y, max(maxB.z - minB.z, 0.25)))
            let camNode = SCNNode()
            let cam = SCNCamera()
            cam.fieldOfView = 38
            cam.automaticallyAdjustsZRange = true
            camNode.camera = cam
            camNode.position = SCNVector3(0, extent * 0.14, extent * 2.15)
            camNode.look(at: SCNVector3Zero)
            scene.rootNode.addChildNode(camNode)
            cameraNode = camNode

            let key = SCNNode()
            key.light = SCNLight()
            key.light?.type = .omni
            key.position = SCNVector3(extent * 1.8, extent * 2.1, extent * 2.4)
            scene.rootNode.addChildNode(key)
            keyLightNode = key

            let rim = SCNNode()
            rim.light = SCNLight()
            rim.light?.type = .omni
            rim.position = SCNVector3(-extent * 2.0, extent * 1.1, -extent * 1.4)
            scene.rootNode.addChildNode(rim)
            rimLightNode = rim

            let amb = SCNNode()
            amb.light = SCNLight()
            amb.light?.type = .ambient
            scene.rootNode.addChildNode(amb)
            ambientNode = amb

            view.scene = scene
            view.pointOfView = camNode
            view.debugOptions = wireframe ? [.renderAsWireframe] : []
            applyMood(mood)
            applySpin(spinning)
            onStats(result.meshCount, result.triangleCount)
        }

        func update(view: SCNView, url: URL, mood: Studio3DLightingMood, spinning: Bool, wireframe: Bool, resetToken: Int, onStats: (Int, Int) -> Void) {
            if loadedURL != url {
                configure(view: view, url: url, mood: mood, spinning: spinning, wireframe: wireframe, onStats: onStats)
                lastResetToken = resetToken
                return
            }
            view.debugOptions = wireframe ? [.renderAsWireframe] : []
            applyMood(mood)
            applySpin(spinning)
            if resetToken != lastResetToken, let cam = cameraNode {
                lastResetToken = resetToken
                SCNTransaction.begin()
                SCNTransaction.animationDuration = 0.42
                view.pointOfView = cam
                modelContainer?.eulerAngles = SCNVector3Zero
                SCNTransaction.commit()
            }
        }

        private func applyMood(_ mood: Studio3DLightingMood) {
            switch mood {
            case .studioDaylight:
                keyLightNode?.light?.color = UIColor(red: 1.0, green: 0.99, blue: 0.98, alpha: 1)
                keyLightNode?.light?.intensity = 1200
                rimLightNode?.light?.color = UIColor(red: 0.52, green: 0.78, blue: 1.0, alpha: 1)
                rimLightNode?.light?.intensity = 650
                ambientNode?.light?.color = UIColor(red: 0.75, green: 0.80, blue: 0.90, alpha: 1)
                ambientNode?.light?.intensity = 520
            case .obsidianPrism:
                keyLightNode?.light?.color = UIColor(red: 0.65, green: 0.48, blue: 1.0, alpha: 1)
                keyLightNode?.light?.intensity = 1350
                rimLightNode?.light?.color = UIColor(red: 0.14, green: 0.95, blue: 0.88, alpha: 1)
                rimLightNode?.light?.intensity = 1050
                ambientNode?.light?.color = UIColor(red: 0.30, green: 0.36, blue: 0.56, alpha: 1)
                ambientNode?.light?.intensity = 340
            case .warmGallery:
                keyLightNode?.light?.color = UIColor(red: 1.0, green: 0.84, blue: 0.64, alpha: 1)
                keyLightNode?.light?.intensity = 1300
                rimLightNode?.light?.color = UIColor(red: 1.0, green: 0.56, blue: 0.42, alpha: 1)
                rimLightNode?.light?.intensity = 720
                ambientNode?.light?.color = UIColor(red: 0.86, green: 0.74, blue: 0.64, alpha: 1)
                ambientNode?.light?.intensity = 460
            }
        }

        private func applySpin(_ spinning: Bool) {
            guard let node = modelContainer else { return }
            if spinning {
                if node.action(forKey: "studioSpin") == nil {
                    let spin = SCNAction.repeatForever(SCNAction.rotateBy(x: 0, y: CGFloat.pi * 2, z: 0, duration: 18.0))
                    node.runAction(spin, forKey: "studioSpin")
                }
            } else {
                node.removeAction(forKey: "studioSpin")
            }
        }
    }
}
#endif

// MARK: - 3. Interactive Native Apple Maps Liquid Glass Route Stage (.gpx / .geojson)

struct StudioGeoWaypoint: Identifiable, Sendable, Equatable {
    let id: Int
    let name: String
    let detail: String?
    let latitude: Double
    let longitude: Double
    let elevationMeters: Double?
}

struct StudioGeoRouteModel: Sendable {
    var title: String?
    var waypoints: [StudioGeoWaypoint] = []
    var trackPoints: [(lat: Double, lon: Double)] = []
    var totalDistanceKM: Double = 0
    var elevationGainMeters: Double = 0

    nonisolated static func parse(url: URL) -> StudioGeoRouteModel {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return StudioGeoRouteModel() }
        let ext = url.pathExtension.lowercased()
        if ext == "geojson" {
            return parseGeoJSON(data: data)
        }
        return parseGPX(data: data)
    }

    private nonisolated static func parseGPX(data: Data) -> StudioGeoRouteModel {
        let text = String(data: data, encoding: .utf8) ?? ""
        guard !text.isEmpty else { return StudioGeoRouteModel() }
        var model = StudioGeoRouteModel()

        func firstTag(_ tag: String, in scope: String) -> String? {
            let pat = "<\(tag)[^>]*>([\\s\\S]*?)</\(tag)>"
            guard let rx = try? NSRegularExpression(pattern: pat, options: .caseInsensitive),
                  let m = rx.firstMatch(in: scope, range: NSRange(location: 0, length: (scope as NSString).length)),
                  let r = Range(m.range(at: 1), in: scope) else { return nil }
            return String(scope[r])
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if let metaBlockRx = try? NSRegularExpression(pattern: "<metadata[^>]*>([\\s\\S]*?)</metadata>", options: .caseInsensitive),
           let mm = metaBlockRx.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
           let mr = Range(mm.range(at: 1), in: text) {
            model.title = firstTag("name", in: String(text[mr]))
        }

        // Parse <wpt lat="..." lon="...">...</wpt>
        if let wptRx = try? NSRegularExpression(pattern: #"<wpt[^>]*lat=\"([^\"]+)\"[^>]*lon=\"([^\"]+)\"[^>]*>([\s\S]*?)</wpt>"#, options: .caseInsensitive) {
            let ns = text as NSString
            for m in wptRx.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard let latR = Range(m.range(at: 1), in: text),
                      let lonR = Range(m.range(at: 2), in: text),
                      let bodyR = Range(m.range(at: 3), in: text),
                      let lat = Double(text[latR]),
                      let lon = Double(text[lonR]) else { continue }
                let body = String(text[bodyR])
                let name = firstTag("name", in: body) ?? "Stop \(model.waypoints.count + 1)"
                let desc = firstTag("desc", in: body)
                let ele = firstTag("ele", in: body).flatMap(Double.init)
                model.waypoints.append(StudioGeoWaypoint(
                    id: model.waypoints.count,
                    name: name,
                    detail: desc,
                    latitude: lat,
                    longitude: lon,
                    elevationMeters: ele
                ))
            }
        }

        // Parse <trkpt lat="..." lon="...">
        if let trkRx = try? NSRegularExpression(pattern: #"<trkpt[^>]*lat=\"([^\"]+)\"[^>]*lon=\"([^\"]+)\"[^>]*>([\s\S]*?)</trkpt>"#, options: .caseInsensitive) {
            let ns = text as NSString
            var prevEle: Double?
            for m in trkRx.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard let latR = Range(m.range(at: 1), in: text),
                      let lonR = Range(m.range(at: 2), in: text),
                      let bodyR = Range(m.range(at: 3), in: text),
                      let lat = Double(text[latR]),
                      let lon = Double(text[lonR]) else { continue }
                model.trackPoints.append((lat, lon))
                if let ele = firstTag("ele", in: String(text[bodyR])).flatMap(Double.init) {
                    if let p = prevEle, ele > p {
                        model.elevationGainMeters += (ele - p)
                    }
                    prevEle = ele
                }
            }
        }

        if model.trackPoints.isEmpty {
            model.trackPoints = model.waypoints.map { ($0.latitude, $0.longitude) }
        }
        if model.waypoints.isEmpty && !model.trackPoints.isEmpty {
            if let first = model.trackPoints.first {
                model.waypoints.append(StudioGeoWaypoint(id: 0, name: "Start", detail: nil, latitude: first.lat, longitude: first.lon, elevationMeters: nil))
            }
            if model.trackPoints.count >= 2, let last = model.trackPoints.last {
                model.waypoints.append(StudioGeoWaypoint(id: 1, name: "Finish", detail: nil, latitude: last.lat, longitude: last.lon, elevationMeters: nil))
            }
        }
        model.totalDistanceKM = computeDistanceKM(points: model.trackPoints)
        return model
    }

    private nonisolated static func parseGeoJSON(data: Data) -> StudioGeoRouteModel {
        var model = StudioGeoRouteModel()
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return model }
        let features = (root["features"] as? [[String: Any]]) ?? [root]
        for feat in features {
            let props = feat["properties"] as? [String: Any]
            let geom = (feat["geometry"] as? [String: Any]) ?? feat
            let type = (geom["type"] as? String) ?? ""
            if type == "Point", let coords = geom["coordinates"] as? [Double], coords.count >= 2 {
                let name = (props?["name"] as? String) ?? "Pin \(model.waypoints.count + 1)"
                model.waypoints.append(StudioGeoWaypoint(
                    id: model.waypoints.count,
                    name: name,
                    detail: props?["description"] as? String,
                    latitude: coords[1],
                    longitude: coords[0],
                    elevationMeters: coords.count >= 3 ? coords[2] : nil
                ))
            } else if type == "LineString", let arr = geom["coordinates"] as? [[Double]] {
                for pt in arr where pt.count >= 2 {
                    model.trackPoints.append((pt[1], pt[0]))
                }
            }
        }
        if model.trackPoints.isEmpty {
            model.trackPoints = model.waypoints.map { ($0.latitude, $0.longitude) }
        }
        model.totalDistanceKM = computeDistanceKM(points: model.trackPoints)
        return model
    }

    private nonisolated static func computeDistanceKM(points: [(lat: Double, lon: Double)]) -> Double {
        guard points.count >= 2 else { return 0 }
        var totalMeters = 0.0
        for i in 1..<points.count {
            let r = 6_371_000.0
            let dLat = (points[i].lat - points[i - 1].lat) * .pi / 180.0
            let dLon = (points[i].lon - points[i - 1].lon) * .pi / 180.0
            let a = sin(dLat / 2) * sin(dLat / 2)
                + cos(points[i - 1].lat * .pi / 180.0) * cos(points[i].lat * .pi / 180.0)
                * sin(dLon / 2) * sin(dLon / 2)
            totalMeters += r * 2.0 * atan2(sqrt(a), sqrt(max(0, 1.0 - a)))
        }
        return totalMeters / 1000.0
    }
}

struct StudioInteractiveMapRouteStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onOpenExternal: () -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var route = StudioGeoRouteModel()
    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var mapStyleIndex: Int = 0 // 0: Standard, 1: Hybrid, 2: Imagery
    @State private var selectedStop: StudioGeoWaypoint? = nil

    private var activeMapStyle: MapStyle {
        switch mapStyleIndex {
        case 1: return .hybrid(elevation: .realistic)
        case 2: return .imagery(elevation: .realistic)
        default: return .standard(elevation: .realistic)
        }
    }

    private var routeCoordinates: [CLLocationCoordinate2D] {
        route.trackPoints.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
    }

    private func computeInitialCamera(for model: StudioGeoRouteModel) -> MapCameraPosition {
        let coords = model.trackPoints.isEmpty
            ? model.waypoints.map { ($0.latitude, $0.longitude) }
            : model.trackPoints
        guard !coords.isEmpty else { return .automatic }
        if coords.count == 1 {
            return .region(MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: coords[0].lat, longitude: coords[0].lon),
                span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
            ))
        }
        let minLat = coords.map(\.lat).min() ?? 0
        let maxLat = coords.map(\.lat).max() ?? 0
        let minLon = coords.map(\.lon).min() ?? 0
        let maxLon = coords.map(\.lon).max() ?? 0
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) * 0.5, longitude: (minLon + maxLon) * 0.5)
        let span = MKCoordinateSpan(
            latitudeDelta: max(0.012, (maxLat - minLat) * 1.45),
            longitudeDelta: max(0.012, (maxLon - minLon) * 1.45)
        )
        return .region(MKCoordinateRegion(center: center, span: span))
    }

    var body: some View {
        ZStack {
            Map(position: $cameraPosition) {
                if routeCoordinates.count >= 2 {
                    MapPolyline(coordinates: routeCoordinates)
                        .stroke(
                            LinearGradient(
                                colors: [accentColor, Color.cyan],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round)
                        )
                }

                ForEach(route.waypoints) { stop in
                    let isSelected = selectedStop?.id == stop.id
                    Annotation(stop.name, coordinate: CLLocationCoordinate2D(latitude: stop.latitude, longitude: stop.longitude)) {
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.74)) {
                                selectedStop = isSelected ? nil : stop
                            }
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(isSelected ? Color.white : accentColor)
                                    .frame(width: isSelected ? 28 : 22, height: isSelected ? 28 : 22)
                                    .shadow(color: accentColor.opacity(0.45), radius: isSelected ? 8 : 4, y: 2)
                                Text("\(stop.id + 1)")
                                    .font(.system(size: isSelected ? 11 : 9.5, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(isSelected ? accentColor : .white)
                            }
                            .overlay {
                                Circle()
                                    .strokeBorder(Color.white.opacity(0.85), lineWidth: 1.5)
                            }
                            .scaleEffect(isSelected ? 1.12 : 1.0)
                        }
                        .buttonStyle(.plain)
                    }
                    .annotationTitles(.hidden)
                }
            }
            .mapStyle(activeMapStyle)
            .mapControls { }
        }
        .frame(maxWidth: .infinity)
        .frame(height: isCompact ? 228 : 268)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .topLeading) {
            HStack(spacing: 6) {
                Image(systemName: "point.topleft.down.curvedto.point.bottomright.up.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text(hudSummaryLine)
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .glassEffect(.regular, in: Capsule())
            .padding(10)
            .allowsHitTesting(false)
        }
        .overlay(alignment: .topTrailing) {
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80)) {
                            mapStyleIndex = (mapStyleIndex + 1) % 3
                        }
                        if mapStyleIndex == 0 {
                            onAccentChanged?(Color(red: 0.12, green: 0.72, blue: 0.56), .teal)
                        } else {
                            onAccentChanged?(Color(red: 0.14, green: 0.62, blue: 0.96), .mint)
                        }
                    } label: {
                        Image(systemName: mapStyleIndex == 0 ? "map.fill" : (mapStyleIndex == 1 ? "globe.americas.fill" : "camera.viewfinder"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.primary)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 28, height: 28)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help(String(localized: "Switch map style"))

                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84)) {
                            cameraPosition = computeInitialCamera(for: route)
                            selectedStop = nil
                        }
                    } label: {
                        Image(systemName: "location.viewfinder")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 28, height: 28)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help(String(localized: "Recenter route"))

                    Button(action: onOpenExternal) {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 28, height: 28)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help(String(localized: "Open in Maps"))
                }
            }
            .padding(10)
        }
        .overlay(alignment: .bottom) {
            if let stop = selectedStop {
                HStack(spacing: 10) {
                    Text("#\(stop.id + 1)")
                        .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(accentColor, in: Capsule())

                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(stop.name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        let metaLine: String = {
                            var bits: [String] = []
                            if let d = stop.detail, !d.isEmpty { bits.append(d) }
                            if let ele = stop.elevationMeters { bits.append(String(format: "%.0fm", ele)) }
                            bits.append(String(format: "%.4f, %.4f", stop.latitude, stop.longitude))
                            return bits.joined(separator: " · ")
                        }()
                        Text(metaLine)
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.80)) {
                            selectedStop = nil
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(10)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.08),
                    lineWidth: 1
                )
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: selectedStop?.id)
        .sensoryFeedback(.selection, trigger: mapStyleIndex)
        #endif
        .task(id: url) {
            let parsed = await Task.detached(priority: .utility) {
                StudioGeoRouteModel.parse(url: url)
            }.value
            route = parsed
            cameraPosition = computeInitialCamera(for: parsed)
            onAccentChanged?(Color(red: 0.12, green: 0.72, blue: 0.56), .teal)
        }
    }

    private var hudSummaryLine: String {
        var parts: [String] = []
        let stopCount = max(route.waypoints.count, route.trackPoints.isEmpty ? 0 : 1)
        if stopCount > 0 {
            parts.append(stopCount == 1 ? String(localized: "1 stop") : String(localized: "\(stopCount) stops"))
        }
        if route.totalDistanceKM >= 0.05 {
            parts.append(String(format: "%.1f km", route.totalDistanceKM))
        }
        if route.elevationGainMeters >= 2 {
            parts.append(String(format: "+%.0fm", route.elevationGainMeters))
        }
        return parts.isEmpty ? "GPX" : parts.joined(separator: " · ")
    }
}

// MARK: - 4. Interactive Podcast / Chapter Jump Strip for Audio Result Stage

struct StudioTimedAudioMarker: Identifiable, Equatable {
    let id: Int
    let seconds: TimeInterval
    let timestampLabel: String
    let title: String
}

struct StudioInteractiveAudioChapterStrip: View {
    let companionText: String
    let currentTime: TimeInterval
    let accentColor: Color
    let onJumpToSeconds: (TimeInterval) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var markers: [StudioTimedAudioMarker] {
        Self.parseMarkers(from: companionText)
    }

    private var activeMarkerID: Int? {
        guard !markers.isEmpty else { return nil }
        var current: Int? = markers.first?.id
        for marker in markers where marker.seconds <= currentTime + 0.35 {
            current = marker.id
        }
        return current
    }

    var body: some View {
        let items = markers
        if items.count >= 2 {
            ScrollView(.horizontal, showsIndicators: false) {
                GlassEffectContainer(spacing: 6) {
                    HStack(spacing: 6) {
                        ForEach(items) { item in
                            let isActive = activeMarkerID == item.id
                            Button {
                                onJumpToSeconds(item.seconds)
                            } label: {
                                HStack(spacing: 5) {
                                    Text(item.timestampLabel)
                                        .font(.system(size: 9.5, weight: .bold, design: .monospaced).monospacedDigit())
                                        .foregroundStyle(isActive ? Color.white : accentColor)
                                    Text(item.title)
                                        .font(.system(size: 10.5, weight: isActive ? .semibold : .medium))
                                        .foregroundStyle(isActive ? Color.white : Color.primary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background {
                                    if isActive {
                                        Capsule(style: .continuous).fill(accentColor)
                                    }
                                }
                                .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.03, pressedScale: 0.95))
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80), value: activeMarkerID)
        }
    }

    static func parseMarkers(from text: String) -> [StudioTimedAudioMarker] {
        guard let rx = try? NSRegularExpression(pattern: #"^\[(\d{1,2}):(\d{2})\]\s+(.{2,80})$"#) else { return [] }
        var results: [StudioTimedAudioMarker] = []
        for rawLine in text.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let ns = trimmed as NSString
            if let m = rx.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)),
               let minR = Range(m.range(at: 1), in: trimmed),
               let secR = Range(m.range(at: 2), in: trimmed),
               let bodyR = Range(m.range(at: 3), in: trimmed),
               let mins = Int(trimmed[minR]),
               let secs = Int(trimmed[secR]) {
                let rawBody = String(trimmed[bodyR])
                    .replacingOccurrences(of: "**", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let compact = rawBody.count > 28 ? String(rawBody.prefix(27)) + "…" : rawBody
                let label = String(format: "%02d:%02d", mins, secs)
                results.append(StudioTimedAudioMarker(
                    id: results.count,
                    seconds: TimeInterval(mins * 60 + secs),
                    timestampLabel: label,
                    title: compact
                ))
                if results.count >= 14 { break }
            }
        }
        return results
    }
}

// MARK: - 5. Syntax-Tinted Liquid Glass Source Code Preview

struct StudioLiquidCodePreviewView: View {
    let code: String
    let fileExtension: String
    let accentColor: Color
    let maxHeight: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    private static let keywords: Set<String> = [
        "import", "struct", "class", "enum", "actor", "protocol", "extension", "func", "var", "let",
        "return", "if", "else", "guard", "switch", "case", "default", "for", "while", "in", "async",
        "await", "try", "catch", "throw", "throws", "private", "public", "internal", "static", "final",
        "nonisolated", "def", "from", "function", "const", "export", "interface", "type", "SELECT",
        "FROM", "WHERE", "JOIN", "CREATE", "TABLE", "fn", "pub", "match", "impl", "package"
    ]

    private func highlightedLine(_ line: String) -> AttributedString {
        var attr = AttributedString(line.isEmpty ? " " : line)
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let isDark = colorScheme == .dark

        if trimmed.hasPrefix("//") || trimmed.hasPrefix("#") || trimmed.hasPrefix("--") {
            attr.foregroundColor = Color.secondary.opacity(0.82)
            return attr
        }

        let keywordColor = isDark ? Color(red: 0.98, green: 0.45, blue: 0.68) : Color(red: 0.68, green: 0.14, blue: 0.46)
        let stringColor = isDark ? Color(red: 0.48, green: 0.88, blue: 0.64) : Color(red: 0.10, green: 0.50, blue: 0.28)
        let numberColor = isDark ? Color(red: 0.56, green: 0.78, blue: 1.00) : Color(red: 0.14, green: 0.40, blue: 0.84)

        // Highlight quoted string literals
        if let strRx = try? NSRegularExpression(pattern: #""[^"\\]*(?:\\.[^"\\]*)*""#) {
            let ns = line as NSString
            for m in strRx.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                if let r = Range(m.range, in: line),
                   let ar = Range(r, in: attr) {
                    attr[ar].foregroundColor = stringColor
                }
            }
        }

        // Highlight keywords & numbers outside strings
        if let wordRx = try? NSRegularExpression(pattern: #"\b([A-Za-z_][A-Za-z0-9_]*|\d+(?:\.\d+)?)\b"#) {
            let ns = line as NSString
            for m in wordRx.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                guard let r = Range(m.range, in: line), let ar = Range(r, in: attr) else { continue }
                if attr[ar].foregroundColor != nil { continue }
                let token = String(line[r])
                if Self.keywords.contains(token) {
                    attr[ar].foregroundColor = keywordColor
                    attr[ar].font = .system(.caption, design: .monospaced).weight(.semibold)
                } else if token.first?.isNumber == true {
                    attr[ar].foregroundColor = numberColor
                }
            }
        }
        return attr
    }

    var body: some View {
        let lines = Array(code.components(separatedBy: .newlines).prefix(100))
        ScrollView([.vertical, .horizontal]) {
            VStack(alignment: .leading, spacing: 2.5) {
                ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(idx + 1)")
                            .font(.system(size: 10, design: .monospaced).monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .frame(minWidth: 24, alignment: .trailing)

                        Text(highlightedLine(line))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
        }
        .frame(maxHeight: maxHeight)
    }
}
