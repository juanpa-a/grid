import AppKit
import Core

/// Covers the screen under the Dock and the menu bar. The desktop stays still and the map moves over it.
@MainActor
final class MapPanel: NSPanel {
    private struct Place: Equatable {
        var x = 0
        var y = 0
    }

    private static let gap: CGFloat = 40

    private let stage = CALayer()
    private let desktop = CALayer()
    /// Keeps the windows from passing behind the menu bar.
    private let viewport = CALayer()
    private let map = CALayer()
    private var scenes: [String: (place: Place, layer: CALayer)] = [:]
    private var here = Place()

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Not opaque, so apps underneath don't stop drawing because nobody can see them.
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
        animationBehavior = .none
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let content = NSView()
        content.wantsLayer = true
        contentView = content
        content.layer?.addSublayer(stage)
        viewport.masksToBounds = true
        map.anchorPoint = .zero
        stage.addSublayer(desktop)
        stage.addSublayer(viewport)
        viewport.addSublayer(map)
    }

    /// Looks exactly like the screen it covers.
    func open(on screen: NSScreen, desktop picture: CGImage, at name: String, _ scene: CGImage) {
        setFrame(screen.frame, display: false)
        withoutAnimation {
            clear()
            stage.frame = CGRect(origin: .zero, size: screen.frame.size)
            stage.opacity = 1
            desktop.frame = stage.bounds
            desktop.contents = picture
            desktop.isHidden = false
            viewport.frame = CGRect(
                x: 0, y: 0, width: screen.frame.width, height: screen.visibleFrame.maxY - screen.frame.minY
            )
            map.position = .zero
            place(name, scene)
        }
        orderFrontRegardless()
        CATransaction.flush()
    }

    /// The next workspace is always the one beside this, even if there was an empty one in between.
    func travel(_ direction: Direction, to name: String, _ scene: CGImage?, duration: Double) {
        switch direction {
        case .left: here.x -= 1
        case .right: here.x += 1
        case .up: here.y += 1
        case .down: here.y -= 1
        }
        // In the middle of another trip it turns from wherever it is.
        let start = map.presentation()?.position ?? map.position
        let corner = corner(of: here)
        withoutAnimation {
            place(name, scene)
            // Without a picture, what comes in is the real thing.
            desktop.isHidden = scene == nil
            stage.removeAllAnimations()
            stage.opacity = 1
            map.position = CGPoint(x: -corner.x, y: -corner.y)
        }
        let trip = CABasicAnimation(keyPath: "position")
        trip.fromValue = NSValue(point: start)
        trip.toValue = NSValue(point: map.position)
        trip.duration = duration
        trip.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
        map.add(trip, forKey: "trip")
    }

    func fade(_ duration: Double) {
        withoutAnimation { stage.opacity = 0 }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = duration
        stage.add(fade, forKey: "fade")
    }

    func dismiss() {
        orderOut(nil)
        withoutAnimation { clear() }
    }

    private func place(_ name: String, _ scene: CGImage?) {
        for (other, spot) in scenes where other == name || spot.place == here {
            spot.layer.removeFromSuperlayer()
            scenes[other] = nil
        }
        guard let scene else { return }
        let layer = CALayer()
        layer.contents = scene
        layer.frame = CGRect(origin: corner(of: here), size: frame.size)
        map.addSublayer(layer)
        scenes[name] = (here, layer)
    }

    private func corner(of place: Place) -> CGPoint {
        CGPoint(x: CGFloat(place.x) * (frame.width + Self.gap), y: CGFloat(place.y) * (frame.height + Self.gap))
    }

    /// Full size pictures take a lot of memory, so none stays here.
    private func clear() {
        scenes.values.forEach { $0.layer.removeFromSuperlayer() }
        scenes = [:]
        here = Place()
        desktop.contents = nil
        map.removeAllAnimations()
    }
}
