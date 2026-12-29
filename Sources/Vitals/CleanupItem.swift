import Foundation

enum CleanupGroup: Int, CaseIterable, Sendable {
    case apps, unusedApps, leftovers, iCloud, system, development, containers, projects

    var title: String {
        switch self {
        case .apps: String(localized: "Apps")
        case .unusedApps: String(localized: "Apps sem uso")
        case .leftovers: String(localized: "Restos de apps removidos")
        case .iCloud: "iCloud"
        case .system: String(localized: "Sistema")
        case .development: String(localized: "Desenvolvimento")
        case .containers: String(localized: "Docker")
        case .projects: String(localized: "Projetos")
        }
    }
}

enum CleanupKind: Sendable {
    case rebuilds, downloads
    /// Pode conter algo que não volta; nunca entra em "Recomendado" nem em "Tudo".
    case review

    var title: String {
        switch self {
        case .rebuilds: String(localized: "Recria sozinho")
        case .downloads: String(localized: "Baixa de novo")
        case .review: String(localized: "Confira antes")
        }
    }
}

enum CleanupAction: Sendable {
    case remove([String])
    case empty(String)
    case artifact(String)
    case caches(CachePlan)
    case command(String, [String])
    /// O app vai sempre para a Lixeira: fica fora da home, e assim dá para voltar atrás.
    case uninstall(app: String, data: [String])
    case snapshots
}

struct CleanupItem: Identifiable, Sendable {
    let id: String
    let group: CleanupGroup
    let name: String
    let detail: String
    let kind: CleanupKind
    /// nil quando a ferramenta não informa antes quanto vai liberar.
    var bytes: Int64?
    var blocked: String?
    let action: CleanupAction
    /// Último uso do app, para o filtro de dias de "Apps sem uso".
    var lastUsed: Date?
    /// Arquivos do usuário: a linha ganha "Mostrar no Finder".
    var reveal: String?

    /// Os snapshots pedem senha de administrador; um atalho de seleção não pode disparar isso.
    var inPresets: Bool {
        if case .snapshots = action { return false }
        return true
    }

    /// Comandos apagam por conta própria, e a Lixeira não pode ir para ela mesma.
    var supportsTrash: Bool {
        switch action {
        case .command, .snapshots: false
        case .empty(let path): !path.hasSuffix("/.Trash")
        case .remove, .artifact, .caches, .uninstall: true
        }
    }
}
