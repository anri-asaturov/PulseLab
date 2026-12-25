import AppKit
import PulseCore
import SwiftUI

/// A session as a row of the list below the camera.
struct SessionRow: Identifiable {
    let address: SessionAddress
    let status: SessionStatus
    let since: Date
    let name: String
    let icon: NSImage?

    var id: String { address.id }

    init(_ entry: SessionEntry) {
        (address, status, since) = (entry.address, entry.status, entry.since)
        name = SessionProcess.project(of: address.pid) ?? address.app.name
        icon = SessionProcess.app(of: address.pid)?.icon
    }
}

/// The list of sessions that hangs from the camera.
@MainActor
final class CameraPanel {
    @Observable
    final class Content {
        var rows: [SessionRow] = []
        var hovered: SessionRow.ID?
        var isOpen = false
        var shape = PanelShape(neck: .zero, body: .zero)
    }

    private let content = Content()
    private let window = NSPanel(
        // A click shouldn't bring PulseLab to the front.
        contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var closing: Task<Void, Never>?
    private var shrinking: Task<Void, Never>?

    init(open: @escaping (SessionAddress) -> Void) {
        // Below the lights, which stay visible around the camera, and below what macOS shows there.
        window.level = .mainMenu
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.contentView = FirstClickView(rootView: CameraPanelView(content: content, open: open))
    }

    /// Opens it, or updates what it shows.
    func show(_ rows: [SessionRow], at notch: Notch, middle: CGFloat? = nil) {
        closing?.cancel()
        closing = nil
        shrinking?.cancel()
        let shape = PanelShape(rows: rows.count, at: notch, middle: middle)
        if content.isOpen {
            update(rows, shape)
            return
        }
        content.rows = rows
        content.shape = shape
        window.setFrame(shape.frame, display: true)
        // Everything has to be in its place before it appears.
        window.contentView?.layoutSubtreeIfNeeded()
        window.orderFrontRegardless()
        content.isOpen = true
    }

    /// Changes it while it's open. The window has to have room for both sizes in the meantime.
    private func update(_ rows: [SessionRow], _ shape: PanelShape) {
        let last = content.shape
        let isMoving = shape.body.midX != last.body.midX || shape.frame.maxY != last.frame.maxY
        if isMoving || !window.frame.contains(shape.frame) { window.setFrame(shape.frame, display: true) }
        let isAnimated = !isMoving && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(isAnimated ? .easeOut(duration: 0.18) : nil) {
            content.rows = rows
            content.shape = shape
        }
        guard window.frame != shape.frame else { return }
        shrinking = Task {
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            window.setFrame(shape.frame, display: true)
        }
    }

    func close() {
        guard content.isOpen else { return }
        content.isOpen = false
        content.hovered = nil
        closing = Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            window.orderOut(nil)
        }
    }

    /// Follows the pointer, and tells whether it's still on the panel. Views can't do this by themselves
    /// while another app is in front.
    func track(_ pointer: CGPoint) -> Bool {
        let row = content.shape.row(at: pointer).flatMap { content.rows.indices.contains($0) ? content.rows[$0].id : nil }
        if row != content.hovered { content.hovered = row }
        return content.shape.contains(pointer)
    }
}

/// Where the panel goes, in screen coordinates: a neck around the camera, and a wider body below it.
struct PanelShape: Equatable {
    static let rowHeight: CGFloat = 34
    static let padding: CGFloat = 8

    let neck: CGRect
    let body: CGRect

    var frame: CGRect { neck.union(body) }
    /// How far the neck is from the middle of the body.
    var neckShift: CGFloat { neck.midX - body.midX }

    init(neck: CGRect, body: CGRect) {
        (self.neck, self.body) = (neck, body)
    }

    /// - Parameter middle: The middle of the body, which stays where it is when macOS shows something at the
    ///   camera. That isn't always in the middle of it.
    init(rows: Int, at notch: Notch, middle: CGFloat? = nil) {
        // Leaves room for the lights around the camera.
        let edge: CGFloat = 9
        let camera = notch.camera
        let height = Self.rowHeight * CGFloat(rows) + 2 * Self.padding
        let width = max(350, camera.width + 80)
        neck = CGRect(
            x: camera.minX - edge, y: camera.minY - edge, width: camera.width + 2 * edge, height: notch.top - camera.minY + edge)
        // Windows only come in whole points.
        body = CGRect(x: (middle ?? camera.midX) - width / 2, y: neck.minY - height, width: width, height: height).integral
    }

    func contains(_ point: CGPoint) -> Bool {
        // A bit larger, because the topmost position is on the edge itself.
        neck.insetBy(dx: -2, dy: -2).contains(point) || body.insetBy(dx: -2, dy: -2).contains(point)
    }

    func row(at point: CGPoint) -> Int? {
        guard body.contains(point) else { return nil }
        let distance = body.maxY - Self.padding - point.y
        return distance >= 0 ? Int(distance / Self.rowHeight) : nil
    }
}

/// Takes the first click, although another app is in front.
private final class FirstClickView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct CameraPanelView: View {
    let content: CameraPanel.Content
    let open: (SessionAddress) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = content.shape
        VStack(spacing: 0) {
            ForEach(content.rows) { row in
                Button { open(row.address) } label: { SessionRowView(row: row, isHovered: content.hovered == row.id) }
                    .buttonStyle(.plain)
            }
        }
        // It's only for the pointer, but a row would get a ring when the one before it goes away.
        .focusEffectDisabled()
        .padding(PanelShape.padding)
        .frame(width: shape.body.width, height: shape.body.height)
        .padding(.top, shape.neck.height)
        .background { Outline(neck: shape.neck.size, shift: shape.neckShift, radius: 16).fill(.black) }
        // It opens often, so it hardly moves. Only this is animated, because the size of the window can
        // change at the same time.
        .animation(.easeOut(duration: content.isOpen ? 0.18 : 0.12)) {
            $0.scaleEffect(content.isOpen || reduceMotion ? 1 : 0.97, anchor: .top)
                .opacity(content.isOpen ? 1 : 0)
        }
        .environment(\.colorScheme, .dark)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
    }
}

private struct SessionRowView: View {
    let row: SessionRow
    let isHovered: Bool

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let icon = row.icon { Image(nsImage: icon).resizable() } else { Image(systemName: "terminal") }
            }
            .frame(width: 20, height: 20)
            Text(row.name).fontWeight(.medium).truncationMode(.middle)
            Spacer(minLength: 12)
            Circle().fill(Color(cgColor: row.status.state.color.screenColor(level: 1.3))).frame(width: 8, height: 8)
            // As wide as the longest one, so that the dots line up.
            Text(SessionState.waiting.name).hidden()
                .overlay(alignment: .leading) { Text(row.status.state.name).fixedSize().contentTransition(.opacity) }
                .foregroundStyle(.secondary)
            TimelineView(.periodic(from: row.since, by: 60)) { context in
                Text(Self.age(context.date.timeIntervalSince(row.since))).monospacedDigit().foregroundStyle(.secondary)
            }
            .frame(width: 52, alignment: .trailing)
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: PanelShape.rowHeight)
        .background {
            RoundedRectangle(cornerRadius: 9).fill(.white)
                .animation(.easeOut(duration: 0.1)) { $0.opacity(isHovered ? 0.15 : 0) }
        }
        .contentShape(.rect)
    }

    private static func age(_ seconds: TimeInterval) -> String {
        guard seconds >= 60 else { return "now" }
        return Duration.seconds(seconds).formatted(
            .units(allowed: [.hours, .minutes], width: .narrow, fractionalPart: .hide(rounded: .down)))
    }
}

/// The neck and the body as one shape, with round corners between them.
private struct Outline: Shape {
    var neck: CGSize
    var shift: CGFloat
    let radius: CGFloat

    var animatableData: AnimatablePair<CGSize.AnimatableData, CGFloat> {
        get { AnimatablePair(neck.animatableData, shift) }
        set { (neck.animatableData, shift) = (newValue.first, newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        let middle = rect.midX + shift
        let (left, right) = (middle - neck.width / 2, middle + neck.width / 2)
        let shoulder = rect.minY + neck.height
        var path = Path()
        path.move(to: CGPoint(x: left, y: rect.minY))
        path.addLine(to: CGPoint(x: right, y: rect.minY))
        path.addArc(
            tangent1End: CGPoint(x: right, y: shoulder), tangent2End: CGPoint(x: rect.maxX, y: shoulder), radius: 8)
        path.addArc(
            tangent1End: CGPoint(x: rect.maxX, y: shoulder), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: radius)
        path.addArc(
            tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: radius)
        path.addArc(
            tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: shoulder), radius: radius)
        path.addArc(
            tangent1End: CGPoint(x: rect.minX, y: shoulder), tangent2End: CGPoint(x: left, y: shoulder), radius: radius)
        path.addArc(
            tangent1End: CGPoint(x: left, y: shoulder), tangent2End: CGPoint(x: left, y: rect.minY), radius: 8)
        path.closeSubpath()
        return path
    }
}
