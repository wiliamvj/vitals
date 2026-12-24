import SwiftUI

/// AppKit puro na casca: um MenuBarExtra manteria a janela inteira na memória e passaria pelo SwiftUI
/// a cada mudança do ícone, que era quase todo o consumo com o app parado.
@main
enum VitalsApp {
    @MainActor private static let delegate = AppDelegate()

    @MainActor static func main() {
        NSApplication.shared.delegate = delegate
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApplication.shared.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let monitor = Monitor()
    lazy var cleanup = CleanupWindow()
    private(set) var statusItem: StatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.menu()
        statusItem = StatusItem(monitor: monitor) { [weak self] in self?.cleanup.open() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        cleanup.reopen()
        return false
    }

    /// Só aparece com a janela de limpeza aberta, mas os atalhos dependem dele.
    private static func menu() -> NSMenu {
        let app = NSMenu(), window = NSMenu(title: String(localized: "Janela"))
        app.addItem(withTitle: String(localized: "Ocultar Vitals"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Sair"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        window.addItem(withTitle: String(localized: "Minimizar"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: String(localized: "Fechar"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let main = NSMenu()
        for menu in [app, window] {
            let item = NSMenuItem()
            item.title = menu.title
            item.submenu = menu
            main.addItem(item)
        }
        return main
    }
}

enum MenuBarIcon {
    private static let bar = NSSize(width: 5, height: 15)

    static func image(_ percents: [Int], alertPercent: Int, dimmed: Set<Int> = []) -> NSImage {
        let image = NSImage(size: NSSize(width: 17, height: 15), flipped: false) { _ in
            for (index, percent) in percents.enumerated() {
                let rect = NSRect(origin: NSPoint(x: CGFloat(index) * 6, y: 0), size: bar)
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5).addClip()
                // Cinza médio translúcido: visível na barra clara e na escura.
                NSColor(white: 0.5, alpha: 0.45).setFill()
                rect.fill()
                let color = percent >= alertPercent ? Resource.alertColor : Resource.allCases[index].nsColor
                color.withAlphaComponent(dimmed.contains(index) ? 0.2 : 1).setFill()
                NSRect(x: rect.minX, y: 0, width: bar.width, height: bar.height * CGFloat(percent) / 100).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}

extension Resource {
    static let alertColor = NSColor(srgbRed: 0xef / 255, green: 0x44 / 255, blue: 0x44 / 255, alpha: 1)

    var nsColor: NSColor {
        switch self {
        case .cpu: NSColor(srgbRed: 0x3b / 255, green: 0x82 / 255, blue: 0xf6 / 255, alpha: 1)
        case .ram: NSColor(srgbRed: 0x22 / 255, green: 0xc5 / 255, blue: 0x5e / 255, alpha: 1)
        case .disk: NSColor(srgbRed: 0xa8 / 255, green: 0x55 / 255, blue: 0xf7 / 255, alpha: 1)
        }
    }
    var color: Color { Color(nsColor: nsColor) }
}
