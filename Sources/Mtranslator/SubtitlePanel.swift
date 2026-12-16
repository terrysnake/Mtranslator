import AppKit
import SwiftUI

@MainActor
final class SubtitlePanel: NSObject, NSWindowDelegate {
    static let frameName = "Mtranslator.Subtitles"
    private var panel: NSPanel?
    private weak var studio: Studio?

    func present(_ studio: Studio) {
        self.studio = studio
        if panel == nil {
            guard let screen = NSApp.mainWindow?.screen ?? NSScreen.main else { return }
            let rect = SubtitleGeometry.initial(in: screen.visibleFrame)
            // The content view owns the entire gesture. Native border resizing
            // would compete for the outermost few points of this borderless panel.
            let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.isFloatingPanel = true
            panel.title = "译声悬浮字幕"
            panel.hidesOnDeactivate = false
            panel.isMovableByWindowBackground = false
            panel.acceptsMouseMovedEvents = true
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.isReleasedWhenClosed = false
            panel.minSize = SubtitleGeometry.minimumSize
            panel.setFrameUsingName(Self.frameName, force: true)
            panel.contentView = SubtitleSurface(size: panel.frame.size, studio: studio) { [weak self] in
                self?.resetFrame()
            }
            panel.delegate = self
            self.panel = panel
            NotificationCenter.default.addObserver(self, selector: #selector(fitToScreen),
                name: NSApplication.didChangeScreenParametersNotification, object: nil)
        }
        fitToScreen()
        panel?.orderFrontRegardless()
    }

    @objc private func fitToScreen() {
        guard let panel, let screen = panel.screen ?? NSScreen.main else { return }
        let rect = SubtitleGeometry.fitting(panel.frame, in: screen.visibleFrame)
        if rect != panel.frame { panel.setFrame(rect, display: true) }
    }

    private func resetFrame() {
        guard let panel, let screen = panel.screen ?? NSScreen.main else { return }
        panel.setFrame(SubtitleGeometry.initial(in: screen.visibleFrame), display: true)
        panel.saveFrame(usingName: Self.frameName)
    }

    func hide() {
        studio?.adjustingOverlayTransparency = false
        panel?.orderOut(nil)
    }

    func windowWillClose(_ notification: Notification) {
        studio?.showOverlay = false
    }
}

/// Keep a stable AppKit drag target even as SwiftUI replaces the caption text.
/// Only the actual controls receive clicks through the hosting layer.
@MainActor
private final class SubtitleSurface: NSView {
    private let controls: NSHostingView<SubtitleControls>
    private let studio: Studio
    private var drag: SubtitleGeometry.Drag?

    init(size: NSSize, studio: Studio, reset: @escaping () -> Void) {
        self.studio = studio
        controls = NSHostingView(rootView: SubtitleControls(studio: studio, reset: reset))
        super.init(frame: NSRect(origin: .zero, size: size))
        let buttonSize = controls.fittingSize
        let captions = NSHostingView(rootView: FloatingCaptions(studio: studio, controlsWidth: buttonSize.width))
        captions.sizingOptions = []
        captions.frame = bounds
        captions.autoresizingMask = [.width, .height]
        addSubview(captions)

        controls.frame = NSRect(x: bounds.width - buttonSize.width - SubtitleGeometry.cornerWidth,
                                y: bounds.height - buttonSize.height - SubtitleGeometry.edgeWidth,
                                width: buttonSize.width, height: buttonSize.height)
        controls.autoresizingMask = [.minXMargin, .minYMargin]
        addSubview(controls)
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.inVisibleRect, .activeAlways, .cursorUpdate, .mouseMoved, .mouseEnteredAndExited],
            owner: self))
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if isControl(at: local) { return super.hitTest(point) }
        return self
    }

    private func isControl(at point: NSPoint) -> Bool {
        var frame = controls.frame
        if studio.adjustingOverlayTransparency {
            let width = SubtitleGeometry.transparencyWidth(before: frame.minX)
            frame.origin.x -= width
            frame.size.width += width
        }
        return frame.contains(point)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // A queued event's window-relative point may refer to an earlier frame.
    // Read its original screen position before moving or resizing the window.
    private func screenPoint(_ event: NSEvent, in window: NSWindow) -> NSPoint {
        event.cgEvent?.unflippedLocation ?? window.convertPoint(toScreen: event.locationInWindow)
    }

    override func mouseDown(with event: NSEvent) {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        if studio.adjustingOverlayTransparency { studio.adjustingOverlayTransparency = false }
        let local = convert(event.locationInWindow, from: nil)
        let edges = SubtitleGeometry.edges(at: local, in: bounds.size)
        drag = SubtitleGeometry.Drag(edges: edges, initialFrame: window.frame,
                                     start: screenPoint(event, in: window),
                                     screen: screen.visibleFrame)
        updateCursor(at: local)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let drag else { return }
        let result = drag.frame(at: screenPoint(event, in: window))
        if result != window.frame { window.setFrame(result, display: true) }
    }

    override func mouseUp(with event: NSEvent) {
        guard let window, let drag else { return }
        let end = screenPoint(event, in: window)
        var result = window.frame
        if drag.edges.isEmpty,
           let destination = NSScreen.screens.first(where: { $0.frame.contains(end) }) ?? window.screen ?? NSScreen.main {
            result = SubtitleGeometry.fitting(result, in: destination.visibleFrame)
        }
        if result != window.frame { window.setFrame(result, display: true) }
        if result != drag.initialFrame { window.saveFrame(usingName: SubtitlePanel.frameName) }
        self.drag = nil
        updateCursor(at: convert(window.convertPoint(fromScreen: end), from: nil))
    }

    override func mouseMoved(with event: NSEvent) { updateCursor(at: convert(event.locationInWindow, from: nil)) }
    override func cursorUpdate(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { if drag == nil { NSCursor.arrow.set() } }

    private func updateCursor(at point: NSPoint) {
        if drag == nil && (isControl(at: point) || !bounds.contains(point)) {
            NSCursor.arrow.set()
            return
        }
        let edges = drag?.edges ?? SubtitleGeometry.edges(at: point, in: bounds.size)
        if edges.isEmpty {
            (drag == nil ? NSCursor.openHand : .closedHand).set()
        } else {
            edges.resizeCursor.set()
        }
    }
}

private extension SubtitleGeometry.Edges {
    @MainActor var resizeCursor: NSCursor {
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition
            switch self {
            case [.left, .top]: position = .topLeft
            case [.right, .top]: position = .topRight
            case [.left, .bottom]: position = .bottomLeft
            case [.right, .bottom]: position = .bottomRight
            case .left: position = .left
            case .right: position = .right
            case .top: position = .top
            default: position = .bottom
            }
            return .frameResize(position: position, directions: .all)
        }
        if self == .left || self == .right { return .resizeLeftRight }
        if self == .top || self == .bottom { return .resizeUpDown }
        return .crosshair
    }
}
