import Foundation

struct RunningApp: Sendable {
    let name: String
    let bundleID: String
}

struct CachePlan: Sendable {
    var paths: [String] = []
    var bytes: Int64 = 0
    var inUseBytes: Int64 = 0
}

enum CacheCleaner {
    static let root = NSHomeDirectory() + "/Library/Caches"

    // Não são só cache: a pasta da JetBrains guarda o histórico local, e as outras, navegadores
    // de teste que não voltam sozinhos.
    private static let preserved: Set<String> = [
        "jetbrains", "ms-playwright", "ms-playwright-go", "cypress", "puppeteer",
    ]
    // Têm linha própria na limpeza; aqui seriam contadas duas vezes.
    private static let listedApart: Set<String> = ["go-build", "homebrew"]
    // Pastas do macOS que não seguem o prefixo com.apple.
    private static let system: Set<String> = [
        "adpwebview", "amsdatamigratortool", "cloudkit", "energykit", "familycircle", "familycircled", "geoservices",
    ]

    static func plan(root: String = root, running: [RunningApp], openFiles: Set<String>? = nil) -> CachePlan {
        let candidates = directories(root).filter { !isPreserved($0, root: root) }
        guard !candidates.isEmpty else { return CachePlan() }
        let open = openFolders(root: root, openFiles: openFiles)
        let sizes = Shell.run("/usr/bin/du", ["-skx"] + candidates.map { root + "/" + $0 })
        var plan = CachePlan()
        for line in sizes.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2, let kilobytes = Int64(parts[0]), kilobytes > 0 else { continue }
            let path = String(parts[1]), name = (path as NSString).lastPathComponent
            if open.contains(name) || running.contains(where: { belongs(name, to: $0) }) {
                plan.inUseBytes += kilobytes * 1024
            } else {
                plan.paths.append(path)
                plan.bytes += kilobytes * 1024
            }
        }
        return plan
    }

    /// Refaz o plano antes de apagar: um app pode ter sido aberto depois do cálculo.
    static func clean(_ approved: CachePlan, root: String = root, running: [RunningApp],
                      toTrash: Bool = false) -> Int64 {
        let current = Set(plan(root: root, running: running).paths)
        let paths = approved.paths.filter(current.contains)
        guard !paths.isEmpty else { return 0 }
        let before = size(paths)
        let manager = FileManager.default
        for path in paths {
            if toTrash {
                _ = CleanupRunner.trash(path, recreates: true)
                continue
            }
            for child in (try? manager.contentsOfDirectory(atPath: path)) ?? [] {
                try? manager.removeItem(atPath: path + "/" + child)
            }
        }
        return max(0, before - size(paths))
    }

    private static func size(_ paths: [String]) -> Int64 {
        Shell.run("/usr/bin/du", ["-skx"] + paths).split(separator: "\n").reduce(0) {
            $0 + (Int64($1.split(separator: "\t").first ?? "") ?? 0) * 1024
        }
    }

    private static func directories(_ root: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).filter {
            // attributesOfItem não segue links simbólicos, então um link nunca entra na limpeza.
            let attributes = try? FileManager.default.attributesOfItem(atPath: root + "/" + $0)
            return attributes?[.type] as? FileAttributeType == .typeDirectory
        }
    }

    private static func isPreserved(_ name: String, root: String) -> Bool {
        let key = name.lowercased()
        if key.hasPrefix("com.apple.") || key.hasPrefix("app.vitals.") { return true }
        if system.contains(key) || preserved.contains(key) || listedApart.contains(key) { return true }
        // O Android Studio também guarda histórico local no cache, dentro da pasta Google.
        return key == "google" && directories(root + "/" + name).contains { $0.hasPrefix("AndroidStudio") }
    }

    static func belongs(_ folder: String, to app: RunningApp) -> Bool {
        let folder = folder.lowercased(), id = app.bundleID.lowercased(), name = app.name.lowercased()
        if !id.isEmpty, folder == id || folder.hasPrefix(id + ".") { return true }
        if !name.isEmpty, folder == name { return true }
        // com.brave.Browser usa também a pasta BraveSoftware, com o nome do fabricante.
        let parts = id.split(separator: ".")
        return parts.count > 2 && parts[1].count >= 4 && folder.hasPrefix(parts[1])
    }

    // Cobre ferramentas de terminal, que não aparecem na lista de apps abertos.
    private static func openFolders(root: String, openFiles: Set<String>?) -> Set<String> {
        let prefix = root + "/"
        let files = openFiles ?? CleanupRunner.openFiles()
        return Set(files.compactMap {
            guard $0.hasPrefix(prefix) else { return nil }
            return $0.dropFirst(prefix.count).split(separator: "/").first.map(String.init)
        })
    }
}
