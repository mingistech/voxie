import SwiftUI
import AppKit

// Borderless nonactivating panels have no title bar to start a system drag.
// Keep the clicked point anchored to the pointer as the panel moves.
private final class WidgetWindow: NSPanel {
    private var anchor: NSPoint?

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            anchor = event.locationInWindow
        case .leftMouseDragged:
            if let anchor {
                let pointer = convertPoint(toScreen: event.locationInWindow)
                setFrameOrigin(NSPoint(x: pointer.x - anchor.x, y: pointer.y - anchor.y))
            }
        case .leftMouseUp:
            anchor = nil
        default:
            break
        }
        super.sendEvent(event)
    }
}

// The floating panel shares the original conversation, including any in-flight turn.
@MainActor final class MiniPanel: NSObject, NSWindowDelegate {
    weak var standard: NSWindow?
    private var panel: NSPanel?
    private let defaults = UserDefaults.standard
    private let modeKey = "Voxie.miniMode"
    private let positionKey = "Voxie.miniPosition"

    func attach(_ window: NSWindow, chat: Conversation) {
        guard standard !== window else { return }
        standard = window
        if defaults.bool(forKey: modeKey) { show(chat) }
    }

    func show(_ chat: Conversation) {
        guard let standard else { return }
        if panel == nil {
            let size = NSSize(width: 120, height: 140)
            let widget = WidgetWindow(contentRect: NSRect(origin: .zero, size: size),
                                 styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
            widget.title = "Voxie Mini"
            widget.isReleasedWhenClosed = false
            widget.isFloatingPanel = true
            widget.level = .floating
            widget.hidesOnDeactivate = false
            widget.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            widget.isOpaque = false
            widget.backgroundColor = .clear
            widget.hasShadow = true
            widget.isMovableByWindowBackground = false
            widget.contentView = NSHostingView(rootView: MiniView(chat: chat) { [weak self] in
                self?.expand()
            })
            let origin = defaults.string(forKey: positionKey).map { NSPointFromString($0) }
                ?? NSPoint(x: standard.frame.maxX - size.width, y: standard.frame.maxY - size.height)
            let frame = NSRect(origin: origin, size: size)
            let screen = NSScreen.screens.first { $0.visibleFrame.contains(frame) } ?? standard.screen ?? NSScreen.main
            if let bounds = screen?.visibleFrame {
                widget.setFrameOrigin(NSPoint(x: min(max(origin.x, bounds.minX), bounds.maxX - size.width),
                                              y: min(max(origin.y, bounds.minY), bounds.maxY - size.height)))
            }
            widget.delegate = self
            panel = widget
        }
        defaults.set(true, forKey: modeKey)
        if let panel { defaults.set(NSStringFromPoint(panel.frame.origin), forKey: positionKey) }
        panel?.orderFrontRegardless()
        standard.orderOut(nil)
    }

    func windowDidMove(_ notification: Notification) {
        if let panel { defaults.set(NSStringFromPoint(panel.frame.origin), forKey: positionKey) }
    }

    private func expand() {
        defaults.set(false, forKey: modeKey)
        standard?.makeKeyAndOrderFront(nil)
        panel?.orderOut(nil)
        panel = nil
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct WindowReader: NSViewRepresentable {
    let attach: @MainActor (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window { attach(window) }
        }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct MiniView: View {
    let chat: Conversation
    let expand: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VoiceCircle(level: chat.level, phase: chat.phase, mini: true)
                .frame(height: 74)
                .help(chat.target.isEmpty ? "Select a chat in Bionic" : chat.target)
            if chat.error != nil || !chat.permission {
                Button("View issue", action: expand).buttonStyle(.plain)
                    .foregroundStyle(.orange).font(.caption.bold()).frame(height: 20)
            } else {
                Text(chat.phase.rawValue).font(.caption.bold()).frame(height: 20)
            }
            VoiceControls(chat: chat, mini: true).frame(height: 38)
                .offset(x: chat.phase == .listening ? -14 : 0)
        }
        .padding(.bottom, 8)
        .frame(width: 120, height: 140)
        .contentShape(Rectangle())
        .background(Color(red: 0.035, green: 0.019, blue: 0.041))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.17)).allowsHitTesting(false) }
        .overlay(alignment: .bottomTrailing) {
            Button(action: expand) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 26, height: 26).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel("Expand Voxie").help("Expand Voxie").padding(6)
        }
        .preferredColorScheme(.dark)
    }
}
