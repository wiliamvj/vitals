import Foundation

struct ArtifactRule: Sendable {
    let name: String
    let siblings: [String]
    let kind: CleanupKind
    /// Nomes genéricos podem ser código ou entrega versionada; exigem confirmação do git.
    var isAmbiguous = false

    static let all: [ArtifactRule] = [
        .init(name: "node_modules", siblings: ["package.json"], kind: .downloads),
        .init(name: ".next", siblings: ["package.json"], kind: .rebuilds),
        .init(name: ".nuxt", siblings: ["package.json"], kind: .rebuilds),
        .init(name: ".svelte-kit", siblings: ["package.json"], kind: .rebuilds),
        .init(name: ".turbo", siblings: ["package.json", "turbo.json"], kind: .rebuilds),
        .init(name: ".expo", siblings: ["package.json"], kind: .rebuilds),
        .init(name: ".angular", siblings: ["angular.json"], kind: .rebuilds),
        .init(name: ".parcel-cache", siblings: ["package.json"], kind: .rebuilds),
        .init(name: "dist", siblings: ["package.json"], kind: .rebuilds, isAmbiguous: true),
        .init(name: "coverage", siblings: ["package.json"], kind: .rebuilds, isAmbiguous: true),
        .init(name: "Pods", siblings: ["Podfile"], kind: .downloads),
        .init(name: "build", siblings: ["build.gradle", "build.gradle.kts", "package.json", "pubspec.yaml"],
              kind: .rebuilds, isAmbiguous: true),
        .init(name: ".gradle", siblings: ["settings.gradle", "settings.gradle.kts", "build.gradle", "gradlew"], kind: .rebuilds),
        .init(name: ".dart_tool", siblings: ["pubspec.yaml"], kind: .rebuilds),
        .init(name: "target", siblings: ["Cargo.toml", "pom.xml"], kind: .rebuilds, isAmbiguous: true),
        .init(name: ".venv", siblings: [], kind: .downloads),
        .init(name: "venv", siblings: ["requirements.txt", "pyproject.toml", "setup.py"], kind: .downloads, isAmbiguous: true),
        .init(name: ".pytest_cache", siblings: [], kind: .rebuilds),
        .init(name: ".mypy_cache", siblings: [], kind: .rebuilds),
        .init(name: ".ruff_cache", siblings: [], kind: .rebuilds),
    ]
}

struct CleanupScanner: Sendable {
    var home = NSHomeDirectory()
    var usesTools = true
    let running: [RunningApp]
    /// O lsof da análise; sem ele, o cache dos apps roda um próprio.
    var openFiles: Set<String>?

    static let minimumBytes: Int64 = 1_000_000
    typealias Step = @Sendable () -> [CleanupItem]

    /// Etapas independentes, para a janela mostrar o que já foi achado enquanto o resto roda.
    func steps() -> [Step] {
        // Apps sem uso e snapshots leem o estado real do Mac, fora da home; ficam de fora numa home de teste.
        [projects, apps, leftovers, iCloudArchives, toolCaches, packages, xcode, android]
            + (usesTools ? [unusedApps, snapshots, homebrew, docker] : [])
    }

    // MARK: Projetos

    @Sendable private func projects() -> [CleanupItem] {
        // Fotos, mídia e apps não têm projetos; ~/go/pkg guarda cópias de módulos, não código do usuário.
        let skipped = ["Library", "Applications", "Pictures", "Music", "Movies", "Public", "go/pkg"]
            .flatMap { ["-o", "-path", home + "/" + $0] }.dropFirst()
        let names = ArtifactRule.all.flatMap { ["-o", "-name", $0.name] }.dropFirst()
        // As demais pastas ocultas são de ferramentas (ex.: ~/.vscode), e apagar node_modules ali as quebraria.
        let arguments = ["-x", home, "-mindepth", "1", "(", "-type", "d", "("] + skipped + [")", "-prune", ")"]
            + ["-o", "(", "-type", "d", "("] + names + [")", "-print", "-prune", ")"]
            + ["-o", "(", "-type", "d", "(", "-name", ".*", "-o", "-name", "*.app", ")", "-prune", ")"]
        let paths = Shell.run("/usr/bin/find", arguments).split(separator: "\n").map(String.init)
            .filter { rule(for: $0) != nil }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        return measured(paths).compactMap { path, bytes in
            guard let rule = rule(for: path) else { return nil }
            let project = (path as NSString).deletingLastPathComponent
            let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
            let verdict = Self.verdict(rule, path: path)
            return CleanupItem(
                id: path, group: .projects, name: short(project),
                detail: ([rule.name] + (modified.map { [formatter.string(from: $0)] } ?? [])).joined(separator: " · "),
                kind: verdict == .outsideGit ? .review : rule.kind, bytes: bytes,
                blocked: verdict == .protected ? String(localized: "Protegido: não é ignorado pelo git") : nil,
                action: .artifact(path))
        }
    }

    private func rule(for path: String) -> ArtifactRule? {
        let parent = (path as NSString).deletingLastPathComponent
        guard let rule = ArtifactRule.all.first(where: { $0.name == (path as NSString).lastPathComponent }) else { return nil }
        return rule.siblings.isEmpty || rule.siblings.contains { FileManager.default.fileExists(atPath: parent + "/" + $0) }
            ? rule : nil
    }

    enum GitVerdict { case safe, outsideGit, protected }

    static func verdict(_ rule: ArtifactRule, path: String) -> GitVerdict {
        var folder = (path as NSString).deletingLastPathComponent
        let project = folder
        while folder != "/", !FileManager.default.fileExists(atPath: folder + "/.git") {
            folder = (folder as NSString).deletingLastPathComponent
        }
        guard folder != "/" else { return rule.isAmbiguous ? .outsideGit : .safe }
        // Sem as ferramentas da Apple, /usr/bin/git abre um diálogo de instalação.
        guard let git = Shell.tool("git") ?? (hasDeveloperTools ? "/usr/bin/git" : nil) else {
            return rule.isAmbiguous ? .protected : .safe
        }
        let tracked = Shell.execute(git, ["-C", project, "ls-files", "--", rule.name], timeout: 20)
        guard tracked.succeeded, tracked.output.isEmpty else { return .protected }
        guard rule.isAmbiguous else { return .safe }
        return Shell.execute(git, ["-C", project, "check-ignore", "-q", rule.name], timeout: 20).succeeded ? .safe : .protected
    }

    static let hasDeveloperTools = Shell.execute("/usr/bin/xcode-select", ["-p"]).succeeded

    // MARK: Apps

    @Sendable private func apps() -> [CleanupItem] {
        let plan = CacheCleaner.plan(root: home + "/Library/Caches", running: running, openFiles: openFiles)
        var items: [CleanupItem] = []
        if plan.bytes > 0 || plan.inUseBytes > 0 {
            let detail = plan.inUseBytes > 0
                ? String(localized: "\(Format.disk(plan.inUseBytes)) em uso por apps abertos ficam de fora")
                : "~/Library/Caches"
            items.append(CleanupItem(id: "caches", group: .apps, name: String(localized: "Cache dos apps"), detail: detail,
                                     kind: .rebuilds, bytes: plan.bytes,
                                     blocked: plan.bytes == 0 ? String(localized: "Em uso agora") : nil, action: .caches(plan)))
        }
        items += folder("Library/Application Support/Claude/vm_bundles", String(localized: "VM do Claude Desktop"), .apps, .downloads,
                        app: "com.anthropic.claudefordesktop")
        let trash = home + "/.Trash"
        if (try? FileManager.default.contentsOfDirectory(atPath: trash)) == nil {
            if FileManager.default.fileExists(atPath: trash) {
                items.append(CleanupItem(id: trash, group: .apps, name: String(localized: "Lixeira"), detail: "~/.Trash", kind: .review,
                                         bytes: nil, blocked: String(localized: "Precisa de Acesso Total ao Disco"), action: .empty(trash)))
            }
        } else if let bytes = measured([trash]).first?.1 {
            items.append(CleanupItem(id: trash, group: .apps, name: String(localized: "Lixeira"), detail: "~/.Trash",
                                     kind: .review, bytes: bytes, action: .empty(trash)))
        }
        return items
    }

    // MARK: Ferramentas

    @Sendable private func toolCaches() -> [CleanupItem] {
        children(".cache", .development, .downloads) { "~/.cache/" + $0 }
    }

    @Sendable private func packages() -> [CleanupItem] {
        var modules = home + "/go/pkg/mod"
        if usesTools, let go = Shell.tool("go") {
            let path = Shell.execute(go, ["env", "GOMODCACHE"], timeout: 10).output.trimmingCharacters(in: .whitespacesAndNewlines)
            if path.hasPrefix(home + "/") { modules = path }
        }
        var items = folder("Library/Caches/go-build", String(localized: "Compilação do Go"), .development, .rebuilds)
        items += folder(String(modules.dropFirst(home.count + 1)), String(localized: "Módulos do Go"), .development, .downloads)
        items += folder(".npm/_cacache", "npm", .development, .downloads)
        items += folder(".npm/_npx", "npx", .development, .downloads)
        items += folder(".bun/install/cache", "bun", .development, .downloads)
        items += folder(".gradle/caches", "Gradle", .development, .downloads)
        items += folder(".gradle/wrapper/dists", "Gradle Wrapper", .development, .downloads)
        items += folder(".pub-cache/hosted", "Flutter / Dart pub", .development, .downloads)
        items += folder(".pub-cache/git", "Flutter / Dart pub (git)", .development, .downloads)
        items += folder(".dartServer", "Dart analysis server", .development, .rebuilds)
        if usesTools, let pnpm = Shell.tool("pnpm") {
            items.append(CleanupItem(id: "pnpm", group: .development, name: "pnpm",
                                     detail: String(localized: "Só pacotes que nenhum projeto usa"), kind: .downloads,
                                     bytes: nil, action: .command(pnpm, ["store", "prune"])))
        }
        return items
    }

    @Sendable private func xcode() -> [CleanupItem] {
        let developer = "Library/Developer/"
        var items = folder(developer + "Xcode/DerivedData", "Xcode DerivedData", .development, .rebuilds, app: "com.apple.dt.Xcode")
        items += children(developer + "Xcode/iOS DeviceSupport", .development, .downloads) { "iOS DeviceSupport " + $0 }
        items += folder(developer + "CoreSimulator/Caches", String(localized: "Cache dos simuladores"), .development, .rebuilds)
        let devices = home + "/" + developer + "CoreSimulator/Devices"
        guard usesTools, Self.hasDeveloperTools, FileManager.default.fileExists(atPath: devices),
              Shell.execute("/usr/bin/xcrun", ["-f", "simctl"], timeout: 20).succeeded else { return items }
        let list = Shell.execute("/usr/bin/xcrun", ["simctl", "list", "devices", "unavailable", "-j"], timeout: 60).output
        if let json = try? JSONSerialization.jsonObject(with: Data(list.utf8)) as? [String: Any],
           let runtimes = json["devices"] as? [String: [[String: Any]]] {
            let ids = runtimes.values.joined().compactMap { $0["udid"] as? String }
            let bytes = measured(ids.map { devices + "/" + $0 }, minimum: 0).reduce(0) { $0 + $1.1 }
            if !ids.isEmpty {
                items.append(CleanupItem(id: "sim-unavailable", group: .development, name: String(localized: "Simuladores sem runtime"),
                                         detail: String(localized: "\(ids.count) dispositivos que não abrem mais"), kind: .rebuilds, bytes: bytes,
                                         action: .command("/usr/bin/xcrun", ["simctl", "delete", "unavailable"])))
            }
        }
        let runtimes = Shell.execute("/usr/bin/xcrun", ["simctl", "runtime", "list", "-j"], timeout: 60).output
        if let json = try? JSONSerialization.jsonObject(with: Data(runtimes.utf8)) as? [String: [String: Any]] {
            for (id, info) in json {
                let platform = (info["platformIdentifier"] as? String ?? "").split(separator: ".").last ?? ""
                items.append(CleanupItem(id: "runtime-" + id, group: .development,
                                         name: "Runtime \(platform) \(info["version"] as? String ?? "")",
                                         detail: String(localized: "Os simuladores desta versão param de abrir"), kind: .downloads,
                                         bytes: (info["sizeBytes"] as? NSNumber)?.int64Value,
                                         action: .command("/usr/bin/xcrun", ["simctl", "runtime", "delete", id])))
            }
        }
        return items
    }

    @Sendable private func android() -> [CleanupItem] {
        let sdk = "Library/Android/sdk/"
        var items: [CleanupItem] = []
        for (folder, name) in [("system-images", "Android system image "), ("ndk", "Android NDK "),
                               ("build-tools", "Android build-tools "), ("platforms", "Android platform ")] {
            items += children(sdk + folder, .development, .downloads) { name + $0 }
        }
        items += folder(".android/cache", "Android cache", .development, .downloads)
        let avds = home + "/.android/avd"
        for name in directories(avds) where name.hasSuffix(".avd") {
            guard let bytes = measured([avds + "/" + name]).first?.1 else { continue }
            items.append(CleanupItem(id: avds + "/" + name, group: .development, name: String(localized: "Emulador \(String(name.dropLast(4)))"),
                                     detail: String(localized: "Apaga também os dados salvos nele"), kind: .review, bytes: bytes,
                                     action: .remove([avds + "/" + name, avds + "/" + name.dropLast(4) + ".ini"])))
        }
        return items
    }

    @Sendable private func homebrew() -> [CleanupItem] {
        guard let brew = Shell.tool("brew") else { return [] }
        let output = Shell.execute(brew, ["cleanup", "-n", "-s", "--prune=all"], timeout: 60).output
        guard let match = output.firstMatch(of: #/approximately ([0-9.]+ ?[KMGT]?B)/#), let bytes = Self.bytes(String(match.1)),
              bytes >= Self.minimumBytes else { return [] }
        return [CleanupItem(id: "brew", group: .development, name: "Homebrew",
                            detail: String(localized: "Versões antigas e downloads"), kind: .downloads, bytes: bytes,
                            action: .command(brew, ["cleanup", "-s", "--prune=all"]))]
    }

    // MARK: Docker

    @Sendable private func docker() -> [CleanupItem] {
        guard let docker = Shell.tool("docker") else { return [] }
        let usage = Shell.execute(docker, ["system", "df", "--format", "{{.Type}}\t{{.Reclaimable}}"], timeout: 30)
        guard usage.succeeded else {
            return [CleanupItem(id: "docker", group: .containers, name: "Docker", detail: "", kind: .review, bytes: nil,
                                blocked: String(localized: "Abra o Docker ou o OrbStack e analise de novo"), action: .command(docker, []))]
        }
        return usage.output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t")
            guard parts.count == 2, let bytes = Self.bytes(String(parts[1].split(separator: "(")[0])), bytes >= Self.minimumBytes
            else { return nil }
            func item(_ name: String, _ detail: String, _ kind: CleanupKind, _ command: String) -> CleanupItem {
                CleanupItem(id: "docker-" + command, group: .containers, name: name, detail: detail, kind: kind, bytes: bytes,
                            action: .command(docker, [command, "prune", "-f"] + (command == "container" ? [] : ["-a"])))
            }
            switch parts[0] {
            case "Images": return item(String(localized: "Imagens sem uso"), String(localized: "Nenhum container usa"), .downloads, "image")
            case "Build Cache": return item(String(localized: "Cache de build"), "docker builder", .rebuilds, "builder")
            case "Containers":
                return item(String(localized: "Containers parados"), String(localized: "O que foi gravado dentro deles se perde"), .review, "container")
            case "Local Volumes":
                return item(String(localized: "Volumes sem uso"), String(localized: "Podem ter bancos de dados locais"), .review, "volume")
            default: return nil
            }
        }
    }

    /// Lê "1.5GB", "300 MB" e "0B".
    static func bytes(_ text: String) -> Int64? {
        guard let match = text.trimmingCharacters(in: .whitespaces).wholeMatch(of: #/([0-9.]+) ?([kKMGT]?)i?B/#),
              let value = Double(match.1) else { return nil }
        let powers: [String: Double] = ["K": 1, "M": 2, "G": 3, "T": 4]
        let power = powers[match.2.uppercased()] ?? 0
        return Int64(value * pow(1000, power))
    }

    // MARK: Auxiliares

    private func folder(_ relative: String, _ name: String, _ group: CleanupGroup, _ kind: CleanupKind, app: String? = nil) -> [CleanupItem] {
        let path = home + "/" + relative
        guard let bytes = measured([path]).first?.1 else { return [] }
        let isOpen = app.map { id in running.contains { $0.bundleID == id } } ?? false
        return [CleanupItem(id: path, group: group, name: name, detail: "~/" + relative, kind: kind, bytes: bytes,
                            blocked: isOpen ? String(localized: "Feche o app para limpar") : nil, action: .empty(path))]
    }

    private func children(_ relative: String, _ group: CleanupGroup, _ kind: CleanupKind, name: (String) -> String) -> [CleanupItem] {
        let root = home + "/" + relative
        return measured(directories(root).map { root + "/" + $0 }).map { path, bytes in
            CleanupItem(id: path, group: group, name: name((path as NSString).lastPathComponent), detail: "~/" + relative,
                        kind: kind, bytes: bytes, action: .remove([path]))
        }
    }

    func directories(_ path: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).filter { CleanupRunner.isRealDirectory(path + "/" + $0) }
    }

    /// Com `directoriesOnly` falso, mede também arquivos soltos, como as preferências de um app.
    func measured(_ paths: [String], minimum: Int64 = minimumBytes, directoriesOnly: Bool = true) -> [(String, Int64)] {
        let existing = directoriesOnly ? paths.filter(CleanupRunner.isRealDirectory)
            : paths.filter { (try? FileManager.default.attributesOfItem(atPath: $0)) != nil }
        // Quatro du em paralelo medem node_modules 2,5 vezes mais rápido que um só; mais que isso disputa o disco.
        let lanes = min(4, existing.count)
        guard lanes > 0 else { return [] }
        let groups = (0..<lanes).map { lane in stride(from: lane, to: existing.count, by: lanes).map { existing[$0] } }
        let results = Results(count: lanes)
        DispatchQueue.concurrentPerform(iterations: lanes) { lane in
            var found: [(String, Int64)] = []
            for start in stride(from: 0, to: groups[lane].count, by: 200) {
                let chunk = Array(groups[lane][start..<min(start + 200, groups[lane].count)])
                found += Shell.run("/usr/bin/du", ["-skx"] + chunk).split(separator: "\n").compactMap { line in
                    let parts = line.split(separator: "\t", maxSplits: 1)
                    guard parts.count == 2, let kilobytes = Int64(parts[0]), kilobytes * 1024 >= minimum else { return nil }
                    return (String(parts[1]), kilobytes * 1024)
                }
            }
            results.set(lane, found)
        }
        return results.all
    }

    private final class Results: @unchecked Sendable {
        private var lanes: [[(String, Int64)]]
        private let lock = NSLock()
        init(count: Int) { lanes = Array(repeating: [], count: count) }
        func set(_ lane: Int, _ value: [(String, Int64)]) { lock.withLock { lanes[lane] = value } }
        var all: [(String, Int64)] { lock.withLock { lanes.flatMap { $0 } } }
    }

    private func short(_ path: String) -> String {
        let relative = path.hasPrefix(home + "/") ? String(path.dropFirst(home.count + 1)) : path
        return relative.split(separator: "/").suffix(2).joined(separator: "/")
    }
}
