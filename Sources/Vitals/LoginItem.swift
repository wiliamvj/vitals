import Foundation
import Observation
import ServiceManagement

/// Usa um LaunchAgent, e não SMAppService.mainApp: sem certificado, a assinatura muda a cada versão
/// e o macOS recusa o registro do app atualizado.
@MainActor @Observable
final class LoginItem {
    private(set) var isEnabled = false
    private(set) var message: String?

    @ObservationIgnored private let agent: URL
    @ObservationIgnored private let appPath: String

    init(folder: URL = .libraryDirectory.appending(path: "LaunchAgents"), appPath: String = Bundle.main.bundlePath) {
        agent = folder.appending(path: "app.vitals.monitor.login.plist")
        self.appPath = appPath
        refresh()
    }

    func refresh() {
        isEnabled = FileManager.default.fileExists(atPath: agent.path)
        let isBlocked = isEnabled && SMAppService.statusForLegacyPlist(at: agent) == .requiresApproval
        message = isBlocked ? String(localized: "Autorize o Vitals em Ajustes > Geral > Itens de Início.") : nil
    }

    func set(_ enabled: Bool) {
        if enabled, appPath.hasPrefix("/Volumes/") || appPath.contains("/AppTranslocation/") {
            message = String(localized: "Arraste o Vitals para Aplicativos antes de ligar esta opção.")
            return
        }
        do {
            if enabled { try install() } else if isEnabled { try FileManager.default.removeItem(at: agent) }
            refresh()
        } catch {
            refresh()
            message = String(localized: "Não foi possível alterar: \(error.localizedDescription)")
        }
    }

    private func install() throws {
        // O "open" não abre uma segunda cópia se o Vitals já estiver rodando.
        let plist: [String: Any] = [
            "Label": "app.vitals.monitor.login",
            "ProgramArguments": ["/usr/bin/open", "-g", appPath],
            "RunAtLoad": true,
            "AssociatedBundleIdentifiers": ["app.vitals.monitor"],
        ]
        try FileManager.default.createDirectory(at: agent.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: agent, options: .atomic)
    }
}
