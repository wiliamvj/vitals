import SwiftUI

@main
struct VitalsApp: App {
    @State private var monitor = Monitor()
    @State private var cleanup = CleanupModel()
    @AppStorage("showNumbers") private var showNumbers = false

    var body: some Scene {
        MenuBarExtra {
            PopoverView(monitor: monitor)
        } label: {
            Image(nsImage: MenuBarIcon.image(monitor.percents, alertPercent: monitor.alertPercent, dimmed: monitor.dimmed))
                .accessibilityLabel("CPU \(monitor.percents[0])%, RAM \(monitor.percents[1])%, disco \(monitor.percents[2])%")
            if showNumbers {
                Text(monitor.percents.map(String.init).joined(separator: " · ")).monospacedDigit()
            }
        }
        .menuBarExtraStyle(.window)

        Window("Limpeza", id: "cleanup") {
            CleanupView(model: cleanup)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 640, height: 720)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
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
