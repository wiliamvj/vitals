import SwiftUI

@MainActor
final class CleanupWindow: NSObject, NSWindowDelegate {
    private(set) var window: NSWindow?
    private var model: CleanupModel?

    func open() {
        // Apps só de barra de menus não entram no Cmd+Tab; com a janela aberta, este entra.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        guard window == nil else { return reopen() }
        let model = model ?? CleanupModel()
        self.model = model
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 720),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: true)
        window.title = String(localized: "Limpeza")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        let background = NSVisualEffectView()
        background.material = .underWindowBackground
        let content = NSHostingView(rootView: CleanupView(model: model))
        content.sizingOptions = .minSize
        content.autoresizingMask = [.width, .height]
        background.addSubview(content)
        window.contentView = background
        content.frame = background.bounds
        window.center()
        window.setFrameAutosaveName("cleanup")
        self.window = window
        model.windowOpened()
        window.makeKeyAndOrderFront(nil)
    }

    func reopen() {
        window?.deminiaturize(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        window = nil
        model?.windowClosed()
        // Uma limpeza em andamento continua, e reabrir a janela mostra o progresso dela.
        if model?.phase != .cleaning { model = nil }
        // Sem isso, a memória da lista continua com o app depois de fechar a janela.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            FileIcon.clear()
            malloc_zone_pressure_relief(nil, 0)
        }
    }
}
