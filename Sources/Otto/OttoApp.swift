import AppKit
import OttoCore
import SwiftUI

@main
struct OttoMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = OttoAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class OttoAppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var viewModel: MonitorViewModel!

    func applicationDidFinishLaunching(_ notification: Notification) {
        viewModel = MonitorViewModel()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            renderStatusButton(MenuBarStatusPresentation(snapshot: viewModel.snapshot))
        }

        viewModel.onMenuBarPresentationChanged = { [weak self] presentation in
            self?.renderStatusButton(presentation)
        }

        popover.behavior = .transient
        popover.animates = true
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.delegate = self
        popover.contentViewController = NSHostingController(
            rootView: MenuBarPopoverView(viewModel: viewModel)
        )
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            viewModel.setPopoverOpen(true)
            NSApplication.shared.activate()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        viewModel.setPopoverOpen(false)
    }

    /// Renders a crisp, quiet Stats-family circular gauge glyph (+ numeric count only when bottlenecks exist)
    private func renderStatusButton(_ state: MenuBarStatusPresentation) {
        guard let button = statusItem.button else { return }

        let ringDiameter: CGFloat = 14.0
        let height: CGFloat = 22.0
        let countText: String? = state.count > 0 ? "\(state.count)" : nil
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        let textAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.labelColor
        ]
        let textSize = countText.map { ($0 as NSString).size(withAttributes: textAttrs) } ?? .zero
        let spacing: CGFloat = countText != nil ? 4.0 : 0.0
        let width = ceil(ringDiameter + spacing + textSize.width) + 6.0

        let accentColor: NSColor = {
            switch state.severity {
            case .clean:
                return NSColor(srgbRed: 0x0F / 255.0, green: 0xB8 / 255.0, blue: 0xCE / 255.0, alpha: 1.0)
            case .warning:
                return NSColor(srgbRed: 0xF5 / 255.0, green: 0x7E / 255.0, blue: 0x14 / 255.0, alpha: 1.0)
            case .critical:
                return NSColor(srgbRed: 0xF2 / 255.0, green: 0x3F / 255.0, blue: 0x3A / 255.0, alpha: 1.0)
            }
        }()

        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
            let ringOriginX: CGFloat = 3.0
            let ringOriginY = (rect.height - ringDiameter) / 2.0
            let center = NSPoint(x: ringOriginX + ringDiameter / 2.0, y: ringOriginY + ringDiameter / 2.0)
            let radius: CGFloat = 5.4

            // Neutral base ring
            let track = NSBezierPath()
            track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
            track.lineWidth = 2.0
            NSColor.labelColor.withAlphaComponent(0.32).setStroke()
            track.stroke()

            // Active semantic arc (or subtle cyan resting arc when clean)
            let arcSweep: CGFloat = state.count > 0 ? max(70.0, min(330.0, CGFloat(state.wastePercent) * 3.6)) : 110.0
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: radius, startAngle: 90.0, endAngle: 90.0 - arcSweep, clockwise: true)
            arc.lineWidth = 2.1
            arc.lineCapStyle = .round
            accentColor.setStroke()
            arc.stroke()

            if let countStr = countText {
                let textX = ringOriginX + ringDiameter + spacing
                let textY = (rect.height - textSize.height) / 2.0
                (countStr as NSString).draw(at: NSPoint(x: textX, y: textY), withAttributes: textAttrs)
            }
            return true
        }
        image.isTemplate = false

        button.title = ""
        button.image = image
        button.imagePosition = .imageOnly
        button.toolTip = state.count == 0
            ? "Otto — Nada pesando em 2º plano"
            : "Otto — \(state.count) app(s) pesando em 2º plano"
    }
}
