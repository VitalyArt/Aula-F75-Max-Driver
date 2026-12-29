import SceneKit
import SwiftUI

import IOKit.hidsystem

struct PanelStatus: Equatable {
    var usb = false
    var bluetooth = false
    var receiver = false
    var gameLock: Bool?
    var caps = false
    var num: Bool?

    // Read the host's latch, never the transient numericPad event flag.
    @MainActor private static var cached: (Double, Bool?) = (-1, nil)
    @MainActor static func readNumLock() -> Bool? {
        let now = ProcessInfo.processInfo.systemUptime
        if now - cached.0 >= 1 { cached = (now, queryNumLock()) }
        return cached.1
    }

    private static func queryNumLock() -> Bool? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var handle: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &handle) == KERN_SUCCESS else { return nil }
        defer { IOServiceClose(handle) }
        var state = false
        return IOHIDGetModifierLockState(handle, Int32(kIOHIDNumLockState), &state) == KERN_SUCCESS ? state : nil
    }
}

struct Keyboard3D: NSViewRepresentable {
    var isScreenPreview = false
    var scrollsPage = false
    let colors: [String: Color]
    let selected: Set<String>
    let frames: [ScreenPreviewFrame]
    let reset: Int
    let battery: Int?
    let panel: PanelStatus
    let select: (KeyboardKey) -> Void

    func makeNSView(context: Context) -> KeyboardScene {
        KeyboardScene(frame: .zero, options: nil)
    }

    func updateNSView(_ view: KeyboardScene, context: Context) {
        view.scrollsPage = scrollsPage
        view.isScreenPreview = isScreenPreview
        view.select = select
        view.setFrames(frames)
        view.refresh(colors, selected, view.playbackImage(), reset, battery, panel)
    }
}

final class KeyboardScene: SCNView {
    private let board = SCNNode()
    // Long lens keeps the top-down view close to the product photograph.
    private static let cameraDistance: CGFloat = 104
    private let lens = SCNCamera()
    private let spec = KeyboardLayout.f75Max
    private var caps: [String: SCNMaterial] = [:]
    private var lamps: [String: SCNMaterial] = [:]
    private var outlines: [String: SCNNode] = [:]
    private var legends: [String: SCNMaterial] = [:]
    private let lcdZoom = NSPopover()
    private let lcdImage = NSImageView()
    private var previousPanel: PanelStatus?
    private var signal = SCNMaterial()
    private var display = SCNMaterial()
    private var lastReset = 0
    private var start = CGPoint.zero
    private var initial = SCNVector3Zero
    var isScreenPreview = false
    private var dragged = false
    var select: ((KeyboardKey) -> Void)?

    override init(frame: NSRect, options: [String: Any]? = nil) {
        super.init(frame: frame, options: options)
        backgroundColor = .clear
        layer?.isOpaque = false
        preferredFramesPerSecond = 60
        antialiasingMode = .multisampling4X
        let world = SCNScene()
        world.background.contents = NSColor.clear
        world.lightingEnvironment.contents = Self.studio
        world.lightingEnvironment.intensity = 1.28
        scene = world
        world.rootNode.addChildNode(board)
        let camera = SCNNode()
        lens.wantsHDR = true
        lens.wantsExposureAdaptation = false
        lens.bloomIntensity = 0.125
        lens.bloomThreshold = 0.72
        lens.bloomBlurRadius = 5
        lens.zFar = 150
        camera.camera = lens
        camera.position.z = Self.cameraDistance
        world.rootNode.addChildNode(camera)
        pointOfView = camera
        for (type, power) in [(SCNLight.LightType.ambient, 370), (.directional, 690)] {
            let light = SCNNode()
            light.light = SCNLight()
            light.light?.type = type
            light.light?.intensity = CGFloat(power)
            light.eulerAngles = SCNVector3(-0.48, -0.68, 0)
            world.rootNode.addChildNode(light)
        }
        build()
        lcdZoom.behavior = .transient
        let controller = NSViewController()
        lcdImage.frame = NSRect(x: 0, y: 0, width: 256, height: 256)
        lcdImage.imageScaling = .scaleProportionallyUpOrDown
        controller.view = lcdImage
        lcdZoom.contentViewController = controller
        home()
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    private var zoom: CGFloat = 1
    private var lastColors = [String: Color]()
    private var lastSelection = Set<String>()
    private var lastImage: CGImage?
    private var frames: [ScreenPreviewFrame] = []
    private var durations: [TimeInterval] = []

    func setFrames(_ next: [ScreenPreviewFrame]) {
        guard next.count != frames.count || next.first?.image !== frames.first?.image else { return }
        frames = next
        durations = next.map(\.duration)
    }

    func playbackImage() -> CGImage? {
        guard frames.count > 1 else { return frames.first?.image }
        let index = ScreenPreviewPlayback.frameIndex(durations: durations, at: Date.timeIntervalSinceReferenceDate)
        return frames[index].image
    }

    private func showImage(_ image: CGImage) {
        guard image !== lastImage else { return }
        lastImage = image
        display.diffuse.contents = image
        if lcdZoom.isShown { lcdImage.image = NSImage(cgImage: image, size: .zero) }
    }

    override func magnify(with event: NSEvent) {
        scaleZoom(by: 1 + event.magnification)
    }

    var scrollsPage = false

    override func scrollWheel(with event: NSEvent) {
        guard (!scrollsPage && !event.hasPreciseScrollingDeltas) || event.modifierFlags.contains(.command) else {
            super.scrollWheel(with: event)
            return
        }
        scaleZoom(by: exp(event.scrollingDeltaY * 0.06))
    }

    // Accumulate wheel deltas but submit only the latest pose per frame.
    private var cameraLink: CADisplayLink?
    private var pendingAngles: SCNVector3?
    private var cameraDirty = false

    private func scaleZoom(by factor: CGFloat) {
        let next = min(2, max(0.75, zoom * factor))
        guard next != zoom else { return }
        zoom = next
        scheduleCamera()
    }

    private func scheduleCamera() {
        cameraDirty = true
        guard cameraLink == nil else { return }
        let link = displayLink(target: self, selector: #selector(updateCamera))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        cameraLink = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func updateCamera() {
        guard cameraDirty else {
            cameraLink?.invalidate()
            cameraLink = nil
            return
        }
        cameraDirty = false
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        if let pendingAngles {
            board.eulerAngles = pendingAngles
            self.pendingAngles = nil
        }
        fit()
        SCNTransaction.commit()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window {
            cameraLink?.invalidate()
            cameraLink = nil
            if cameraDirty { updateCamera() }
        }
        super.viewWillMove(toWindow: newWindow)
    }

    private func home() {
        pendingAngles = nil
        cameraDirty = false
        zoom = 1
        board.eulerAngles = SCNVector3(-0.38, 0, 0)
        fit()
    }

    override func layout() {
        super.layout()
        fit()
    }

    private func fit() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let a = board.eulerAngles
        let w = spec.size.width + 1.2
        let h = spec.size.height + 1.1
        let depth = h * abs(sin(a.x)) + 1.5 * abs(cos(a.x))
        let width = w * abs(cos(a.y)) + depth * abs(sin(a.y))
        let height = h * abs(cos(a.x)) + 1.5 * abs(sin(a.x))
        let halfHeight = max(height, width * bounds.height / bounds.width) * 0.533
        lens.fieldOfView = 360 / .pi * atan(halfHeight / (zoom * Self.cameraDistance))
    }

    private func clockFace(_ date: Date, battery: Int?, panel: PanelStatus) -> NSImage {
        let image = NSImage(size: NSSize(width: 256, height: 256))
        image.lockFocus()
        defer { image.unlockFocus() }
        NSColor(white: 0.035, alpha: 1).setFill()
        NSRect(origin: .zero, size: image.size).fill()
        func label(_ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: NSColor) {
            let title = NSAttributedString(string: text, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: size, weight: .regular), .foregroundColor: color
            ])
            title.draw(at: CGPoint(x: x - title.size().width / 2, y: y))
        }
        let format = DateFormatter()
        format.dateFormat = "yyyy/MM/dd"
        label(format.string(from: date), 68, 188, 17, .cyan)
        label((battery.map(String.init) ?? "--") + "% ▰", 204, 188, 18, .cyan)
        format.dateFormat = "HH:mm:ss"
        label(format.string(from: date), 128, 104, 37, .white)
        let flags: [Bool?] = [panel.usb || panel.bluetooth || panel.receiver, panel.usb, panel.bluetooth, panel.receiver, panel.gameLock, panel.caps, panel.num]
        for (index, title) in ["MAC","U","B","2.4","⌘","A","1"].enumerated() {
            let value = flags[index] == nil ? "?" : title
            let on: [NSColor] = [.cyan,.systemBlue,.cyan,.cyan,.yellow,.yellow,.yellow]
            let color = flags[index] == true ? on[index] : NSColor(white: flags[index] == nil ? 0.46 : 0.27, alpha: 1)
            let x = CGFloat(13 + index * 33)
            color.setStroke()
            let border = NSBezierPath(roundedRect: CGRect(x: x, y: 38, width: 30, height: 30), xRadius: 4, yRadius: 4)
            border.lineWidth = 1.5
            border.stroke()
            if index == 4 && flags[index] != nil {
                let shackle = NSBezierPath()
                shackle.appendArc(withCenter: CGPoint(x: x+15, y: 56), radius: 6, startAngle: 0, endAngle: 180)
                shackle.lineWidth = 2
                shackle.stroke()
                color.setFill()
                NSBezierPath(roundedRect: NSRect(x: x+6, y: 44, width: 18, height: 12), xRadius: 2, yRadius: 2).fill()
            } else {
                label(value, x+15, 42, value.count > 1 ? 14 : 19, color)
            }
        }
        return image
    }

    // Equirectangular studio light map. The strips reflect as the board rotates.
    private static let studio: NSImage = {
        let size = NSSize(width: 1024, height: 512)
        let map = NSImage(size: size)
        map.lockFocus()
        defer { map.unlockFocus() }
        NSColor(white: 0.16, alpha: 1).setFill()
        NSRect(origin: .zero, size: size).fill()
        for (x, y, w, h, l) in [(22,244,176,180,1.0), (300,308,316,54,0.86),
                                (632,180,32,296,1.0), (820,250,142,116,0.8), (60,64,840,12,0.55)] {
            NSColor(white: l, alpha: 1).setFill()
            NSBezierPath(roundedRect: NSRect(x:x,y:y,width:w,height:h), xRadius: 8, yRadius: 8).fill()
        }
        return map
    }()

    private func surface(_ node: SCNNode, roughness: CGFloat, metal: CGFloat = 0, darken: Bool = true) {
        guard let mat = node.geometry?.firstMaterial else { return }
        mat.lightingModel = .physicallyBased
        mat.roughness.contents = roughness
        mat.metalness.contents = metal
        if metal == 0 && darken {
            mat.shaderModifiers = [.fragment: """
                #pragma body
                _output.color.rgb *= 0.20;
                """]
        }
    }

    // Signed distance from the rounded top of the cap. Keep the polished
    // shoulder narrow and let the inclined skirt shadow the switch below.
    private static func spill(width: CGFloat) -> String {
        """
        #pragma body
        const float widthU = \(Float(width));
        float2 uv = _surface.diffuseTexcoord;
        float2 p = float2((uv.x - 0.5) * widthU, uv.y - 0.432);
        float2 q = abs(p) - float2(widthU * 0.5 - 0.263, 0.306);
        float dist = length(max(q, float2(0.0))) + min(max(q.x,q.y),0.0) - 0.086;
        float face = 1.0 - smoothstep(-0.012,0.025,dist);
        float shoulder = exp(-abs(dist + 0.007) * 94.0);
        float2 d = min(uv, 1.0 - uv);
        float edge = min(d.x * widthU, d.y);
        float bounce = exp(-max(edge - 0.018, 0.0) * 37.0);
        float grazing = 1.0 - saturate(dot(_surface.normal, _surface.view));
        float reflected = saturate(0.55 - 0.45 * _surface.normal.x);
        float softbox = pow(1.0 - uv.x, 1.8);
        float sheen = mix(0.375, 1.55, softbox);
        if (widthU > 1.85) sheen = mix(0.68,1.21,softbox);
        if (widthU > 5.0) sheen = mix(0.04, 2.3, uv.y);
        _surface.diffuse.rgb *= mix(0.055, sheen, face);
        _surface.specular.rgb *= mix(0.1, 1.0, face);
        _surface.emission.rgb *= 0.002 + 0.998 * bounce;
        _surface.emission.rgb += shoulder * (0.012 + 0.18 * softbox) * (0.35 + reflected + grazing);
        if (widthU > 5.0) _surface.emission.rgb += 0.165 * pow(uv.y, 3.5) * face * (1.0 - grazing);
        """
    }

    private static let diffuser = """
    #pragma body
    float2 uv = _surface.diffuseTexcoord - 0.5;
    float spread = 0.5 + 0.5 * cos(6.283185 * min(abs(uv.x),abs(uv.y)));
    float intensity = max(max(_surface.emission.r, _surface.emission.g), _surface.emission.b);
    _surface.emission.rgb = mix(_surface.emission.rgb, float3(intensity), 0.24);
    float glint = exp(-length((abs(uv) - float2(0.49,0.39)) * float2(21.0,14.0)));
    _surface.emission.rgb *= 0.07 + 0.45 * spread + 1.4 * glint;
    """

    private func build() {
        guard let model = Self.model else {
            assertionFailure("Invalid F75Max.glb")
            return
        }
        for (index, part) in model.parts.enumerated() {
            let node = part.node()
            board.addChildNode(node)
            let material = node.geometry!.firstMaterial!
            if part.physical {
                surface(node, roughness: part.roughness, metal: part.metal, darken: index != 22)
            }
            switch part.role {
            case "capsLock": signal = material
            case "lcd":
                node.name = "LCD"
                display = material
                display.lightingModel = .constant
            case "shell":
                switch index {
                case 0:
                    material.specular.contents = NSColor(white: 0.19, alpha: 1)
                    material.shininess = 0.32
                case 22: material.specular.contents = NSColor(white: 0.14, alpha: 1)
                case 347: material.specular.contents = NSColor.lightGray
                case 348:
                    material.shaderModifiers = [.surface: """
                        #pragma body
                        float3 r = reflect(-_surface.view, normalize(_surface.normal));
                        float strip = smoothstep(0.1,0.78, r.x) * (1.0 - smoothstep(0.45,0.9,abs(r.y)));
                        _surface.emission.rgb += 0.002 + 0.22 * strip;
                        """]
                case 349:
                    material.specular.contents = NSColor.white
                    material.emission.contents = NSColor(white: 0.94, alpha: 1)
                default: break
                }
            default:
                guard let id = part.key, let key = spec.keys.first(where: { $0.id == id }) else { continue }
                node.name = id
                switch part.role {
                case "lamp":
                    lamps[id] = material
                    material.emission.intensity = id == "Space" ? 0.38 : 0.89
                    material.shaderModifiers = [.surface: Self.diffuser]
                case "selection":
                    material.emission.contents = NSColor.systemOrange
                    outlines[id] = node
                case "legend":
                    legends[id] = material
                    material.emission.intensity = 2.7
                case "cap":
                    configureCap(node, key, width: part.width)
                    caps[id] = material
                default: break
                }
            }
        }
    }

    // Decode once. A stage owns its own mutable materials, never a second copy of the mesh data.
    private static let model = try? F75Model()

    private func configureCap(_ node: SCNNode, _ key: KeyboardKey, width: CGFloat) {
        let finish = node.geometry!.firstMaterial!
        finish.specular.contents = NSColor(white: 0.23, alpha: 1)
        finish.shininess = 0.22
        surface(node, roughness: 0.41)
        var shading: [SCNShaderModifierEntryPoint: String] = [.surface: Self.spill(width: width)]
        if key.id == "Space" {
            // The convex spacebar reflects a thin light strip along its front.
            shading[.fragment] = """
                #pragma body
                float y = _surface.diffuseTexcoord.y;
                float roll = smoothstep(0.10,0.76,y);
                _output.color.rgb *= mix(0.26,1.07,roll);
                """
        } else if key.row >= 3 && key.tone == .dark {
            // Black plastic picks up the left strip most strongly. Preserve the
            // skirt's coloured light and fade the strip at grazing angles.
            shading[.fragment] = """
                #pragma body
                float2 localUV = _surface.diffuseTexcoord;
                float faceMix = smoothstep(0.045,0.16,min(localUV.x,1.0-localUV.x)) * smoothstep(0.15,0.85,_surface.normal.z);
                float band = pow(saturate(1.0 - localUV.x), 4.5);
                float reflectionWeight = smoothstep(0.04,0.22,min(localUV.y,1.0-localUV.y)) * faceMix;
                _output.color.rgb *= mix(1.0,\(key.row == 3 ? "0.81" : "0.46") + 0.71 * band,reflectionWeight);
                _output.color.rgb += 0.122 * band * reflectionWeight;
                """
        }
        finish.shaderModifiers = shading
        finish.multiply.intensity = 0.76
    }

    func refresh(_ colors: [String: Color], _ selected: Set<String>, _ screen: CGImage?, _ reset: Int, _ battery: Int? = nil, _ panel: PanelStatus = PanelStatus()) {
        if lastReset != reset {
            lastReset = reset
            home()
        }
        // Keep LCD playback live, but defer clock drawing and RGB material
        // changes while the user rotates the board.
        if isScreenPreview && dragged {
            if let screen { showImage(screen) }
            return
        }
        signal.emission.contents = panel.caps ? NSColor.systemBlue : NSColor.black
        if let screen {
            display.name = nil
            showImage(screen)
        } else {
            let time = String(Int(Date.now.timeIntervalSince1970)) + String(battery ?? -1)
            if display.name != time || previousPanel != panel {
                previousPanel = panel
                display.name = time
                display.diffuse.contents = clockFace(.now, battery: battery, panel: panel)
            }
        }
        lastImage = screen
        if let image = display.diffuse.contents as? NSImage, lcdImage.image !== image {
            lcdImage.image = image
        }
        guard colors != lastColors || selected != lastSelection else { return }
        defer { lastColors = colors; lastSelection = selected }
        // Adjacent keys often have the same colour, especially in Breath mode.
        var previous: (color: Color, rgb: NSColor, legend: NSColor?, cap: NSColor?)?
        for (id, material) in lamps {
            guard colors[id] != lastColors[id] || selected.contains(id) != lastSelection.contains(id) else { continue }
            let color = colors[id] ?? .black
            if previous?.color != color {
                let rgb = NSColor(color)
                previous = (color, rgb, rgb.blended(withFraction: 0.09, of: .white),
                            rgb.blended(withFraction: 0.78, of: .black))
            }
            material.emission.contents = previous?.rgb
            legends[id]?.emission.contents = previous?.legend
            if selected.contains(id) != lastSelection.contains(id) {
                outlines[id]?.isHidden = !selected.contains(id)
            }
            caps[id]?.emission.contents = selected.contains(id) ? NSColor(calibratedRed: 0.56, green: 0.29, blue: 0, alpha: 1) : previous?.cap
        }
    }

    override func mouseDown(with event: NSEvent) {
        start = event.locationInWindow
        initial = pendingAngles ?? board.eulerAngles
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        let dx = event.locationInWindow.x - start.x
        let dy = event.locationInWindow.y - start.y
        guard dragged || hypot(dx, dy) > 3 else { return }
        if !dragged && isScreenPreview { rendersContinuously = true }
        dragged = true
        pendingAngles = SCNVector3(max(-0.65, min(0, initial.x - dy * 0.006)), max(-0.65, min(0.65, initial.y + dx * 0.006)), 0)
        if isScreenPreview {
            if let image = playbackImage() { showImage(image) }
            cameraDirty = true
            updateCamera()
        } else {
            scheduleCamera()
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            if dragged && isScreenPreview { rendersContinuously = false }
            dragged = false
        }
        guard !dragged,
              let id = hitTest(convert(event.locationInWindow, from: nil), options: [.searchMode: SCNHitTestSearchMode.closest.rawValue]).first?.node.name else { return }
        if id == "LCD" {
            if let lastImage { lcdImage.image = NSImage(cgImage: lastImage, size: .zero) }
            let point = convert(event.locationInWindow, from: nil)
            lcdZoom.show(relativeTo: NSRect(origin: point, size: .zero), of: self, preferredEdge: .maxY)
        } else if let key = spec.keys.first(where: { $0.id == id }) {
            select?(key)
        }
    }
}
