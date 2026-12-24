import Foundation

enum CleanupGroup: Int, CaseIterable, Sendable {
    case apps, development, containers, projects

    var title: String {
        switch self {
        case .apps: String(localized: "Apps")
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

    /// Comandos apagam por conta própria, e a Lixeira não pode ir para ela mesma.
    var supportsTrash: Bool {
        switch action {
        case .command: false
        case .empty(let path): !path.hasSuffix("/.Trash")
        case .remove, .artifact, .caches: true
        }
    }
}
