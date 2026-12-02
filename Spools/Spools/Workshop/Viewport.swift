//
//  Viewport.swift
//  Workshop
//
//  A part, or the parts together, in 3D: SceneKit draws the STLs, and the
//  camera moves the way Blender's does (as the Workbench world editor's
//  viewport, whose camera and keys this follows): drag to orbit, Shift- or
//  middle-drag to pan, scroll or pinch to zoom; the number keys are the
//  numpad's (1 front, 3 right, 7 top, with Option or Control the opposite
//  side; 5 perspective or orthographic; 2 4 6 8 orbit; 9 the other side;
//  0 or I isometric; . or F frame it; + and − zoom).
//

import AppKit
import ModelIO
import Observation
@preconcurrency import SceneKit
import SceneKit.ModelIO
import SwiftUI

// MARK: The camera

nonisolated enum ViewAngle: String, CaseIterable, Sendable {
    case front, back, right, left, top, bottom, isometric
    var title: String { self == .isometric ? "Iso" : rawValue.capitalized }
    var angles: (yaw: Double, pitch: Double) {
        switch self {
        case .front: (0, 0)
        case .back: (180, 0)
        case .right: (90, 0)
        case .left: (-90, 0)
        case .top: (0, 90)
        case .bottom: (0, -90)
        case .isometric: (45, 35.264389682754654)
        }
    }
}

/// Where the camera is: orbiting a target at a distance, Y up (the STLs' Z is turned to Y).
nonisolated struct OrbitCamera: Equatable, Sendable {
    var target = SIMD3<Float>(0, 0, 0)
    var yaw = 35.0
    var pitch = 28.0
    var distance = 300.0
    var orthographic = false

    var right: SIMD3<Float> { let y = Float(yaw * .pi / 180); return .init(cos(y), 0, -sin(y)) }
    var forward: SIMD3<Float> {
        let y = Float(yaw * .pi / 180), p = Float(pitch * .pi / 180)
        return .init(-sin(y) * cos(p), -sin(p), -cos(y) * cos(p))
    }
    var up: SIMD3<Float> { simd_cross(right, forward) }
    var eye: SIMD3<Float> { target - forward * Float(distance) }

    /// Which named view this is, if it's one.
    var label: String {
        let yaw = (self.yaw.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        if abs(pitch - 90) < 0.01 { return "Top" }
        if abs(pitch + 90) < 0.01 { return "Bottom" }
        if abs(pitch) < 0.01 {
            if min(yaw, 360 - yaw) < 0.01 { return "Front" }
            if abs(yaw - 180) < 0.01 { return "Back" }
            if abs(yaw - 90) < 0.01 { return "Right" }
            if abs(yaw - 270) < 0.01 { return "Left" }
        }
        if abs(yaw - 45) < 0.01 && abs(pitch - 35.26438968) < 0.01 { return "Iso" }
        return "User"
    }
}

/// The viewport's camera and what it's showing, shared between the view and the stage's buttons.
@Observable
final class ViewportModel {
    var camera = OrbitCamera()
    /// The bounds of what's shown, Y up: min and max.
    var bounds: (SIMD3<Float>, SIMD3<Float>)?
    var triangles = 0
    var size: SIMD3<Float>?
    /// The view drawing it, for pictures of it.
    @ObservationIgnored weak var view: ViewportView?

    /// What the viewport shows now, as drawn.
    func snapshot() -> NSImage? {
        guard let view, view.window != nil else { return nil }
        view.place(camera)
        return view.snapshot()
    }

    func view(_ angle: ViewAngle) {
        camera.yaw = angle.angles.yaw
        camera.pitch = angle.angles.pitch
        camera.orthographic = angle != .isometric
        frame()
    }

    func orbit(yaw: Double, pitch: Double) {
        camera.yaw = (camera.yaw + yaw).truncatingRemainder(dividingBy: 360)
        camera.pitch = max(-90, min(90, camera.pitch + pitch))
    }

    func pan(right: Double, up: Double) {
        let scale = Float(camera.distance * 0.002)
        camera.target += (camera.right * Float(right) + camera.up * Float(up)) * scale
    }

    func zoom(_ factor: Double) { camera.distance = max(5, min(5000, camera.distance * factor)) }

    func opposite() {
        camera.yaw = (camera.yaw + 180).truncatingRemainder(dividingBy: 360)
        camera.pitch = -camera.pitch
    }

    /// Fits what's shown in view.
    func frame() {
        guard let (low, high) = bounds else { return }
        camera.target = (low + high) / 2
        camera.distance = Double(max(20, simd_length(high - low) * 1.75))
    }

    /// The numpad's keys, or the number row standing in for them.
    func key(_ characters: String, option: Bool) -> Bool {
        switch characters {
        case "1": view(option ? .back : .front)
        case "3": view(option ? .left : .right)
        case "7": view(option ? .bottom : .top)
        case "0", "i": view(.isometric)
        case "5": camera.orthographic.toggle()
        case "9": opposite()
        case "4": option ? pan(right: -40, up: 0) : orbit(yaw: -15, pitch: 0)
        case "6": option ? pan(right: 40, up: 0) : orbit(yaw: 15, pitch: 0)
        case "2": option ? pan(right: 0, up: -40) : orbit(yaw: 0, pitch: -15)
        case "8": option ? pan(right: 0, up: 40) : orbit(yaw: 0, pitch: 15)
        case ".", "f", "\u{F729}": frame()
        case "+", "=": zoom(0.8)
        case "-": zoom(1.25)
        default: return false
        }
        return true
    }
}

/// One mesh to show.
nonisolated struct ViewportItem: Equatable, Sendable {
    var url: URL
    var colorHex: String
    /// Dimmed, for the parts around the chosen one.
    var ghost = false
}

// MARK: The view

struct Viewport: NSViewRepresentable {
    var items: [ViewportItem]
    /// The P2S's 256 × 256 mm plate under the part.
    var bed = true
    var model: ViewportModel

    func makeNSView(context: Context) -> ViewportView {
        let view = ViewportView(model: model)
        model.view = view
        view.show(items, bed: bed)
        return view
    }

    func updateNSView(_ view: ViewportView, context: Context) {
        view.model = model
        model.view = view
        view.show(items, bed: bed)
        view.place(model.camera)
    }
}

final class ViewportView: SCNView {
    var model: ViewportModel
    private let cameraNode = SCNNode()
    private let content = SCNNode()
    private let bedNode = SCNNode()
    private var shown: [ViewportItem] = []
    private var shownBed = false
    private var dragging = false

    /// Meshes already read, by file and when it changed.
    private static var cache: [String: SCNGeometry] = [:]

    init(model: ViewportModel) {
        self.model = model
        super.init(frame: .zero, options: nil)
        let scene = SCNScene()
        self.scene = scene
        backgroundColor = NSColor(calibratedWhite: 0.93, alpha: 1)
        antialiasingMode = .multisampling4X
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.zNear = 1
        cameraNode.camera?.zFar = 20000
        cameraNode.camera?.fieldOfView = 35
        scene.rootNode.addChildNode(cameraNode)
        pointOfView = cameraNode
        scene.rootNode.addChildNode(content)
        scene.rootNode.addChildNode(bedNode)
        light(scene)
        setAccessibilityLabel("3D view of the part")
        setAccessibilityHelp("Drag to orbit, Shift-drag or middle-drag to pan, scroll to zoom. 1 front, 3 right, 7 top, 0 isometric, 5 perspective, . frame.")
    }

    required init?(coder: NSCoder) { fatalError("Use init(model:)") }

    override var acceptsFirstResponder: Bool { true }

    private func light(_ scene: SCNScene) {
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light!.type = .ambient
        ambient.light!.intensity = 450
        scene.rootNode.addChildNode(ambient)
        for (direction, intensity) in [(SIMD3<Float>(-0.6, -1, -0.5), 1000.0), (SIMD3<Float>(0.8, -0.3, 0.6), 450.0)] {
            let node = SCNNode()
            node.light = SCNLight()
            node.light!.type = .directional
            node.light!.intensity = intensity
            node.simdLook(at: direction, up: .init(0, 1, 0), localFront: .init(0, 0, -1))
            // Keep the lights with the camera, so the side you look at is lit.
            cameraNode.addChildNode(node)
        }
    }

    // MARK: Content

    func show(_ items: [ViewportItem], bed: Bool) {
        guard items != shown || bed != shownBed else { return }
        let fresh = shown.map(\.url) != items.map(\.url)
        shown = items
        shownBed = bed
        content.childNodes.forEach { $0.removeFromParentNode() }
        var low = SIMD3<Float>(repeating: .greatestFiniteMagnitude), high = -low, triangles = 0
        for item in items {
            guard let geometry = Self.geometry(item.url) else { continue }
            let copy = geometry.copy() as! SCNGeometry
            copy.materials = [Self.material(item)]
            let node = SCNNode(geometry: copy)
            node.eulerAngles.x = -.pi / 2            // the STL's Z up is SceneKit's Y up
            node.renderingOrder = item.ghost ? 1 : 0
            content.addChildNode(node)
            let (a, b) = node.boundingBox
            let corners = [SIMD3<Float>(Float(a.x), Float(a.y), Float(a.z)), SIMD3<Float>(Float(b.x), Float(b.y), Float(b.z))]
                .map { simd_float3(node.simdConvertPosition($0, to: nil)) }
            low = simd_min(low, simd_min(corners[0], corners[1]))
            high = simd_max(high, simd_max(corners[0], corners[1]))
            if !item.ghost { triangles += copy.elements.reduce(0) { $0 + $1.primitiveCount } }
        }
        bedNode.childNodes.forEach { $0.removeFromParentNode() }
        let found = low.x <= high.x
        if bed, found, items.count == 1 { addBed(under: low, high) }
        model.bounds = found ? (low, high) : nil
        model.size = found ? high - low : nil
        model.triangles = triangles
        if fresh { model.frame() }
    }

    /// The plate, centred under the part, with a grid every 10 mm.
    private func addBed(under low: SIMD3<Float>, _ high: SIMD3<Float>) {
        let side: CGFloat = 256
        let plate = SCNBox(width: side, height: 1, length: side, chamferRadius: 4)
        let material = SCNMaterial()
        material.diffuse.contents = Self.gridImage
        material.lightingModel = .lambert
        plate.materials = [material]
        let node = SCNNode(geometry: plate)
        let centre = (low + high) / 2
        node.simdPosition = .init(centre.x, low.y - 0.6, centre.z)
        bedNode.addChildNode(node)
    }

    private static let gridImage: NSImage = {
        let size = NSSize(width: 512, height: 512)
        return NSImage(size: size, flipped: false) { rect in
            NSColor(calibratedWhite: 0.80, alpha: 1).setFill()
            rect.fill()
            NSColor(calibratedWhite: 0.72, alpha: 1).setStroke()
            let path = NSBezierPath()
            for i in 0...25 {
                let p = CGFloat(i) * rect.width / 25.6
                path.move(to: .init(x: p, y: 0)); path.line(to: .init(x: p, y: rect.height))
                path.move(to: .init(x: 0, y: p)); path.line(to: .init(x: rect.width, y: p))
            }
            path.lineWidth = 1
            path.stroke()
            return true
        }
    }()

    private static func material(_ item: ViewportItem) -> SCNMaterial {
        let material = SCNMaterial()
        var (r, g, b) = Hex.rgb(item.colorHex) ?? (0.62, 0.62, 0.66)
        // Black plastic still shows its shape: lift the darkest colours a little, and let them shine more.
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        if luminance < 0.2 { let lift = 0.2 - luminance; (r, g, b) = (r + lift, g + lift, b + lift) }
        material.diffuse.contents = item.ghost ? NSColor(calibratedWhite: 0.7, alpha: 1) : NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        material.specular.contents = NSColor(calibratedWhite: luminance < 0.2 ? 0.45 : 0.25, alpha: 1)
        material.shininess = 0.3
        material.lightingModel = .blinn
        if item.ghost {
            material.transparency = 0.28
            material.writesToDepthBuffer = false
        }
        material.isDoubleSided = true
        return material
    }

    static func geometry(_ url: URL) -> SCNGeometry? {
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        let key = url.path + "@" + String(modified.timeIntervalSince1970)
        if let known = cache[key] { return known }
        let asset = MDLAsset(url: url)
        guard let mesh = asset.childObjects(of: MDLMesh.self).first as? MDLMesh else { return nil }
        // Flat shading, as a printed part's faces are.
        mesh.addNormals(withAttributeNamed: MDLVertexAttributeNormal, creaseThreshold: 0.6)
        let geometry = SCNGeometry(mdlMesh: mesh)
        cache[key] = geometry
        return geometry
    }

    // MARK: The camera

    func place(_ camera: OrbitCamera) {
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        cameraNode.simdPosition = camera.eye
        cameraNode.simdLook(at: camera.target, up: camera.up, localFront: .init(0, 0, -1))
        cameraNode.camera?.usesOrthographicProjection = camera.orthographic
        cameraNode.camera?.orthographicScale = camera.distance * tan(17.5 * .pi / 180)
        SCNTransaction.commit()
    }

    // MARK: Mouse, trackpad and keys

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        dragging = true
        if event.clickCount == 2 { model.frame() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging else { return }
        if event.modifierFlags.contains(.shift) || event.buttonNumber == 2 {
            model.pan(right: -event.deltaX * 1.2, up: event.deltaY * 1.2)
        } else {
            model.orbit(yaw: -event.deltaX * 0.4, pitch: event.deltaY * 0.32)
        }
    }

    override func mouseUp(with event: NSEvent) { dragging = false }
    override func otherMouseDown(with event: NSEvent) { window?.makeFirstResponder(self); dragging = true }
    override func otherMouseDragged(with event: NSEvent) { mouseDragged(with: event) }
    override func otherMouseUp(with event: NSEvent) { dragging = false }
    override func rightMouseDown(with event: NSEvent) { window?.makeFirstResponder(self); dragging = true }
    override func rightMouseDragged(with event: NSEvent) { mouseDragged(with: event) }
    override func rightMouseUp(with event: NSEvent) { dragging = false }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.shift) {
            model.pan(right: -event.scrollingDeltaX * 1.5, up: event.scrollingDeltaY * 1.5)
        } else if event.hasPreciseScrollingDeltas && abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
            model.orbit(yaw: -event.scrollingDeltaX * 0.4, pitch: 0)
        } else {
            model.zoom(exp(-event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.08)))
        }
    }

    override func magnify(with event: NSEvent) { model.zoom(1 / max(0.1, 1 + event.magnification)) }

    override func keyDown(with event: NSEvent) {
        let characters = (event.charactersIgnoringModifiers ?? "").lowercased()
        let option = event.modifierFlags.contains(.option) || event.modifierFlags.contains(.control)
        if !model.key(characters, option: option) { super.keyDown(with: event) }
    }
}
