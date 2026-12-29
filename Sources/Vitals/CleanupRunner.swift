import Foundation

enum CleanupOutcome: Sendable, Equatable {
    case cleaned(Int64)
    case trashed(Int64)
    case skipped(String)
    /// Saiu uma parte; o resto não pôde ser apagado.
    case partial(Int64)
    /// O app foi para a Lixeira e os dados dele foram apagados.
    case split(freed: Int64, trashed: Int64)
}

struct CleanupRunner: Sendable {
    var home = NSHomeDirectory()
    let running: [RunningApp]
    var usesTrash = false

    /// Tudo é conferido de novo aqui: entre a análise e o clique, um app pode ter aberto ou o git mudado.
    func run(_ item: CleanupItem, openFiles: Set<String>) -> CleanupOutcome {
        guard item.blocked == nil else { return .skipped(item.blocked ?? "") }
        let toTrash = usesTrash && item.supportsTrash
        switch item.action {
        case .caches(let plan):
            let bytes = CacheCleaner.clean(plan, root: home + "/Library/Caches", running: running, toTrash: toTrash)
            return toTrash ? .trashed(bytes) : .cleaned(bytes)
        case .command(let tool, let arguments):
            guard !arguments.isEmpty, Shell.execute(tool, arguments, timeout: 900).succeeded else {
                return .skipped(String(localized: "O comando falhou"))
            }
            return .cleaned(item.bytes ?? 0)
        case .artifact(let path):
            guard let rule = ArtifactRule.all.first(where: { $0.name == (path as NSString).lastPathComponent }),
                  CleanupScanner.verdict(rule, path: path) != .protected else {
                return .skipped(String(localized: "Protegido: não é ignorado pelo git"))
            }
            return remove([path], openFiles: openFiles, keepsRoot: false, toTrash: toTrash)
        case .remove(let paths):
            return remove(paths, openFiles: openFiles, keepsRoot: false, toTrash: toTrash)
        case .empty(let path):
            return remove([path], openFiles: openFiles, keepsRoot: true, toTrash: toTrash)
        case .uninstall(let app, let data):
            return uninstall(app, data: data, openFiles: openFiles, toTrash: toTrash)
        case .snapshots:
            let before = Snapshots.realFree()
            guard Snapshots.release() else { return .skipped(String(localized: "Cancelado ou sem permissão")) }
            // O APFS devolve o espaço dos snapshots aos poucos.
            Thread.sleep(forTimeInterval: 2)
            return .cleaned(max(0, Snapshots.realFree() - before))
        }
    }

    private func uninstall(_ app: String, data: [String], openFiles: Set<String>, toTrash: Bool) -> CleanupOutcome {
        guard isRemovableApp(app) else { return .skipped(String(localized: "Não é um app que dá para remover")) }
        guard !Self.isInUse([app], openFiles: openFiles) else { return .skipped(String(localized: "Em uso agora")) }
        let appBytes = Self.size([app])
        guard trashApp(app) else { return .skipped(String(localized: "Não foi possível mover o app para a Lixeira")) }
        guard !data.isEmpty else { return .trashed(appBytes) }
        switch remove(data, openFiles: openFiles, keepsRoot: false, toTrash: toTrash) {
        case .trashed(let bytes): return .trashed(appBytes + bytes)
        case .cleaned(let bytes), .partial(let bytes): return .split(freed: bytes, trashed: appBytes)
        case .skipped, .split: return .trashed(appBytes)
        }
    }

    /// Só um .app de verdade, direto em Aplicativos, que não é da Apple nem está aberto.
    private func isRemovableApp(_ path: String) -> Bool {
        let parent = (path as NSString).deletingLastPathComponent
        guard ["/Applications", home + "/Applications"].contains(parent), path.hasSuffix(".app"),
              Self.isRealDirectory(path), let id = Bundle(path: path)?.bundleIdentifier,
              !id.lowercased().hasPrefix("com.apple.") else { return false }
        return !running.contains { $0.bundleID == id }
    }

    /// Apps instalados por um instalador são do administrador; aí o macOS pede a senha, como no Finder.
    private func trashApp(_ path: String) -> Bool {
        if (try? FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)) != nil { return true }
        let name = (path as NSString).lastPathComponent
        var target = home + "/.Trash/" + name
        if FileManager.default.fileExists(atPath: target) {
            target = home + "/.Trash/" + (name as NSString).deletingPathExtension + " \(Int(Date().timeIntervalSince1970)).app"
        }
        let script = [
            "on run argv",
            #"do shell script "/bin/mv " & quoted form of item 1 of argv & " " & quoted form of item 2 of argv & " && /usr/sbin/chown -R " & item 3 of argv & " " & quoted form of item 2 of argv with administrator privileges"#,
            "end run",
        ]
        let arguments = script.flatMap { ["-e", $0] } + [path, target, "\(getuid())"]
        return Shell.execute("/usr/bin/osascript", arguments, timeout: 300).succeeded
    }

    private func remove(_ paths: [String], openFiles: Set<String>, keepsRoot: Bool, toTrash: Bool) -> CleanupOutcome {
        let targets = paths.filter { FileManager.default.fileExists(atPath: $0) }
        guard targets.allSatisfy(isInsideHome) else { return .skipped(String(localized: "Fora da sua pasta")) }
        guard !Self.isInUse(targets, openFiles: openFiles) else { return .skipped(String(localized: "Em uso agora")) }
        let before = Self.size(targets)
        if toTrash {
            // Nunca apaga de vez se a Lixeira falhar: o usuário escolheu poder voltar atrás.
            guard targets.allSatisfy({ Self.trash($0, recreates: keepsRoot) }) else {
                return .skipped(String(localized: "Não foi possível mover para a Lixeira"))
            }
            return .trashed(before)
        }
        for path in targets {
            if keepsRoot {
                for child in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] { Self.delete(path + "/" + child) }
            } else {
                Self.delete(path)
            }
        }
        let left = Self.size(targets.filter { FileManager.default.fileExists(atPath: $0) })
        let freed = max(0, before - left)
        return left > 1_000_000 ? .partial(freed) : .cleaned(freed)
    }

    // Um link simbólico no caminho poderia levar a exclusão para fora da home.
    private func isInsideHome(_ path: String) -> Bool {
        let real = (path as NSString).resolvingSymlinksInPath, root = (home as NSString).resolvingSymlinksInPath
        return real.hasPrefix(root + "/") && real != root + "/Library" && real != root + "/Documents"
    }

    private static func delete(_ path: String) {
        guard (try? FileManager.default.removeItem(atPath: path)) == nil else { return }
        // O Go grava os módulos como somente leitura.
        _ = Shell.execute("/bin/chmod", ["-RP", "u+w", path])
        try? FileManager.default.removeItem(atPath: path)
    }

    static func trash(_ path: String, recreates: Bool) -> Bool {
        let url = URL(fileURLWithPath: path), manager = FileManager.default
        if (try? manager.trashItem(at: url, resultingItemURL: nil)) == nil {
            _ = Shell.execute("/bin/chmod", ["-RP", "u+w", path])
            guard (try? manager.trashItem(at: url, resultingItemURL: nil)) != nil else { return false }
        }
        if recreates { try? manager.createDirectory(at: url, withIntermediateDirectories: false) }
        return true
    }

    static func isRealDirectory(_ path: String) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType == .typeDirectory
    }

    static func openFiles() -> Set<String> {
        Set(Shell.run("/usr/sbin/lsof", ["-nPw", "-u", "\(getuid())", "-Fn"]).split(separator: "\n")
            .filter { $0.hasPrefix("n/") }.map { String($0.dropFirst()) })
    }

    static func isInUse(_ paths: [String], openFiles: Set<String>) -> Bool {
        openFiles.contains { file in paths.contains { file == $0 || file.hasPrefix($0 + "/") } }
    }

    private static func size(_ paths: [String]) -> Int64 {
        guard !paths.isEmpty else { return 0 }
        return Shell.run("/usr/bin/du", ["-skx"] + paths).split(separator: "\n").reduce(0) {
            $0 + (Int64($1.split(separator: "\t").first ?? "") ?? 0) * 1024
        }
    }
}
