import SwiftUI

@MainActor
final class StatusItem: NSObject, NSPopoverDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let monitor: Monitor
    private let openCleanup: () -> Void
    private(set) var popover: NSPopover?
    private var closedAt = Date.distantPast
    private var drawn: Drawn?

    private struct Drawn: Equatable {
        var percents: [Int]
        var alerts: [Bool]
        var dimmed: Set<Int>
        var showsNumbers: Bool
    }

    init(monitor: Monitor, openCleanup: @escaping () -> Void) {
        self.monitor = monitor
        self.openCleanup = openCleanup
        super.init()
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        monitor.onIconChange = { [weak self] in self?.redraw() }
        redraw()
    }

    private func redraw() {
        let next = Drawn(percents: monitor.percents, alerts: monitor.percents.map { $0 >= monitor.alertPercent },
                         dimmed: monitor.dimmed, showsNumbers: monitor.showNumbers)
        if var same = drawn {
            // Cada troca de imagem é a parte cara do app parado; menos de 4% não chega a um pixel e meio da barra.
            let moved = zip(same.percents, next.percents).contains { abs($0 - $1) >= (next.showsNumbers ? 1 : 4) }
            same.percents = next.percents
            guard moved || same != next else { return }
        }
        drawn = next
        item.button?.image = MenuBarIcon.image(next.percents, alertPercent: monitor.alertPercent, dimmed: next.dimmed)
        let title = next.showsNumbers ? " " + next.percents.map(String.init).joined(separator: " · ") : ""
        if item.button?.title != title { item.button?.title = title }
        item.button?.setAccessibilityLabel(
            String(localized: "CPU \(next.percents[0])%, RAM \(next.percents[1])%, disco \(next.percents[2])%"))
    }

    @objc func toggle() {
        if let popover { return popover.performClose(nil) }
        // O clique que fecha a janela também chega aqui e a abriria de novo.
        guard let button = item.button, Date().timeIntervalSince(closedAt) > 0.25 else { return }
        monitor.popoverChanged(isOpen: true)
        let content = NSHostingController(rootView: PopoverView(monitor: monitor) { [weak self] in
            self?.popover?.performClose(nil)
            self?.openCleanup()
        })
        content.sizingOptions = .preferredContentSize
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        popover.contentViewController = content
        self.popover = popover
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        content.view.window?.makeKey()
    }

    func popoverWillClose(_ notification: Notification) { closedAt = Date() }

    func popoverDidClose(_ notification: Notification) {
        popover?.contentViewController = nil
        popover = nil
        monitor.popoverChanged(isOpen: false)
        FileIcon.clear()
        // Devolve ao sistema a memória da janela que acabou de ser desmontada.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { malloc_zone_pressure_relief(nil, 0) }
    }
}
