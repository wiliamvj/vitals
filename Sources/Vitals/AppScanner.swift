import AppKit

/// Apps sem uso, restos de apps removidos, cópias antigas do iCloud e snapshots do Time Machine.
extension CleanupScanner {
    struct InstalledApp {
        let path: String
        let id: String
        let name: String
    }

    /// O filtro de dias da janela vai de 30 a 90; a análise traz tudo a partir do menor.
    static let unusedDayOptions = [30, 60, 90]

    // Nomes de fabricante genéricos demais para associar uma pasta a um único app.
    private static let genericVendors: Set<String> = ["github", "electron", "company", "example", "yourcompany", "apple"]
    // Bibliotecas que vários apps embutem: a pasta delas pode ser de um app que continua instalado.
    private static let sharedVendors: Set<String> = [
        "com.apple", "com.crashlytics", "com.firebase", "org.sparkle-project", "com.electron", "com.github",
        "com.install4j", "net.java", "org.swift", "org.cups", "org.chromium", "com.squirrel",
    ]
    private static let libraryFolders = [
        "Application Support", "Caches", "Preferences", "HTTPStorages", "WebKit", "Saved Application State",
        "Application Scripts", "Containers", "Logs",
    ]

    // MARK: Apps sem uso

    @Sendable func unusedApps() -> [CleanupItem] {
        let cutoff = Date().addingTimeInterval(-Double(Self.unusedDayOptions[0]) * 86_400)
        let fullAccess = FolderScanner.hasFullDiskAccess
        let candidates: [(app: InstalledApp, used: Date?, reference: Date)] =
            installedApps(roots: ["/Applications", home + "/Applications"], depth: 1).compactMap { app in
                guard !app.id.lowercased().hasPrefix("com.apple."), app.id != Bundle.main.bundleIdentifier,
                      !running.contains(where: { $0.bundleID == app.id }) else { return nil }
                let metadata = NSMetadataItem(url: URL(fileURLWithPath: app.path))
                let used = metadata?.value(forAttribute: "kMDItemLastUsedDate") as? Date
                // Sem data nenhuma o Spotlight não indexou o app; sem saber o uso, ele não entra.
                guard let reference = used ?? metadata?.value(forAttribute: "kMDItemDateAdded") as? Date,
                      reference < cutoff else { return nil }
                return (app, used, reference)
            }
        // A pasta do fabricante (ex.: Autodesk) só vai junto se nenhum app em uso for dele, e só para um app, para não contar duas vezes.
        let unusedPaths = Set(candidates.map(\.app.path))
        let busyVendors = Set(installedApps(roots: Self.searchRoots, depth: 4).filter { !unusedPaths.contains($0.path) }
            .compactMap { Self.vendorKey($0.id) })
        var vendorOwner: [String: String] = [:]
        for candidate in candidates.sorted(by: { $0.app.name < $1.app.name }) {
            if let vendor = Self.vendorKey(candidate.app.id), !busyVendors.contains(vendor), vendorOwner[vendor] == nil {
                vendorOwner[vendor] = candidate.app.path
            }
        }
        return candidates.map { app, used, reference in
            let vendor = Self.vendorKey(app.id).flatMap { vendorOwner[$0] == app.path ? $0 : nil }
            let data = dataPaths(of: app, vendor: vendor, fullAccess: fullAccess)
            let sizes = Dictionary(measured([app.path] + data, minimum: 0, directoriesOnly: false), uniquingKeysWith: { a, _ in a })
            let appBytes = sizes[app.path] ?? 0
            let dataBytes = data.reduce(0) { $0 + (sizes[$1] ?? 0) }
            let when = used.map { String(localized: "Aberto pela última vez \($0.formatted(.relative(presentation: .named)))") }
                ?? String(localized: "Nunca aberto")
            let parts = dataBytes >= Self.minimumBytes
                ? String(localized: "app \(Format.disk(appBytes)) + dados \(Format.disk(dataBytes))")
                : String(localized: "app \(Format.disk(appBytes))")
            return CleanupItem(id: "unused-" + app.path, group: .unusedApps, name: app.name, detail: when + " · " + parts,
                               kind: .review, bytes: appBytes + dataBytes, action: .uninstall(app: app.path, data: data),
                               lastUsed: reference, reveal: app.path)
        }
    }

    /// Pastas com o nome do app, do identificador ou, se nenhum outro app instalado é dele, do fabricante.
    private func dataPaths(of app: InstalledApp, vendor: String?, fullAccess: Bool) -> [String] {
        let library = home + "/Library/"
        let id = app.id.lowercased()
        let names = Set([Self.key(app.name), Self.key(app.id)] + (vendor.map { [$0] } ?? []))
        var paths: [String] = []
        for folder in ["Application Support", "Caches", "Logs"] {
            paths += directories(library + folder).filter { names.contains(Self.key($0)) }.map { library + folder + "/" + $0 }
        }
        // Containers do macOS só saem com Acesso Total ao Disco.
        let byID = ["Preferences", "HTTPStorages", "WebKit", "Saved Application State", "Application Scripts"]
            + (fullAccess ? ["Containers"] : [])
        for folder in byID {
            let children = (try? FileManager.default.contentsOfDirectory(atPath: library + folder)) ?? []
            paths += children.filter {
                let base = Self.stripSuffix($0).lowercased()
                return base == id || base.hasPrefix(id + ".")
            }.map { library + folder + "/" + $0 }
        }
        return Array(Set(paths)).sorted()
    }

    // MARK: Restos de apps removidos

    @Sendable func leftovers() -> [CleanupItem] {
        let library = home + "/Library/"
        let installed = installedApps(roots: Self.searchRoots, depth: 4).map(\.id) + running.map(\.bundleID)
        let vendors = Set(installed.compactMap { Self.normalized($0).flatMap(Self.vendor) })
        let fullAccess = FolderScanner.hasFullDiskAccess
        var found: [String: (ids: Set<String>, paths: [String])] = [:]

        func orphan(_ id: String) -> String? {
            guard let normalized = Self.normalized(id), let vendor = Self.vendor(normalized),
                  !Self.sharedVendors.contains(vendor), !vendors.contains(vendor),
                  NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) == nil else { return nil }
            return vendor
        }
        for folder in Self.libraryFolders {
            for child in (try? FileManager.default.contentsOfDirectory(atPath: library + folder)) ?? [] {
                let id = Self.stripSuffix(child)
                guard let vendor = orphan(id) else { continue }
                found[vendor, default: ([], [])].ids.insert(id)
                found[vendor, default: ([], [])].paths.append(library + folder + "/" + child)
            }
        }
        // Um LaunchAgent cujo programa sumiu tenta abrir a cada login e falha.
        let agents = library + "LaunchAgents"
        for file in (try? FileManager.default.contentsOfDirectory(atPath: agents)) ?? [] where file.hasSuffix(".plist") {
            guard let plist = NSDictionary(contentsOfFile: agents + "/" + file),
                  let program = plist["Program"] as? String ?? (plist["ProgramArguments"] as? [String])?.first,
                  program.hasPrefix("/"), !FileManager.default.fileExists(atPath: program) else { continue }
            let id = Self.stripSuffix(file)
            let vendor = Self.normalized(id).flatMap(Self.vendor) ?? id
            found[vendor, default: ([], [])].ids.insert(id)
            found[vendor, default: ([], [])].paths.append(agents + "/" + file)
        }

        var items: [CleanupItem] = []
        var small: [String] = [], smallBytes: Int64 = 0, smallCount = 0
        for (vendor, entry) in found.sorted(by: { $0.key < $1.key }) {
            let containers = entry.paths.filter { $0.hasPrefix(library + "Containers/") }
            let removable = fullAccess ? entry.paths : entry.paths.filter { !containers.contains($0) }
            let bytes = measured(removable, minimum: 0, directoriesOnly: false).reduce(0) { $0 + $1.1 }
            let name = Self.productName(ids: entry.ids, vendor: vendor)
            if removable.isEmpty {
                items.append(CleanupItem(id: "leftover-" + vendor, group: .leftovers, name: name,
                                         detail: String(localized: "\(containers.count) pastas em Containers"), kind: .review,
                                         bytes: nil, blocked: String(localized: "Precisa de Acesso Total ao Disco"),
                                         action: .remove(containers)))
            } else if bytes >= Self.minimumBytes {
                var detail = String(localized: "\(vendor) · o app não está mais instalado")
                if removable.count < entry.paths.count { detail += " · " + String(localized: "Containers precisam de Acesso Total ao Disco") }
                items.append(CleanupItem(id: "leftover-" + vendor, group: .leftovers, name: name, detail: detail,
                                         kind: .review, bytes: bytes, action: .remove(removable)))
            } else {
                small += removable
                smallBytes += bytes
                smallCount += 1
            }
        }
        if !small.isEmpty {
            items.append(CleanupItem(id: "leftover-small", group: .leftovers, name: String(localized: "Restos pequenos"),
                                     detail: String(localized: "\(smallCount) apps · menos de 1 MB cada"), kind: .review,
                                     bytes: smallBytes, action: .remove(small)))
        }
        return items
    }

    // Partes do identificador que não dizem qual é o app.
    private static let genericParts: Set<String> = [
        "app", "apps", "browser", "client", "desktop", "mac", "macos", "osx", "helper", "agent", "shared", "stub",
        "installer", "data", "ui", "storage", "extension", "widget", "widgets", "service", "services",
    ]

    /// "com.kyome.RunCat" vira "RunCat"; vários produtos do mesmo fabricante viram o nome do fabricante.
    static func productName(ids: Set<String>, vendor: String) -> String {
        let company = String(vendor.split(separator: ".").last ?? Substring(vendor))
        // Só partes genéricas, como em com.duckduckgo.macos.browser: o produto tem o nome do fabricante.
        let products = Set(ids.map { id in
            id.split(separator: ".").dropFirst(2).map(String.init)
                .last { !genericParts.contains($0.lowercased()) && !$0.allSatisfy(\.isNumber) } ?? company
        })
        if products.count == 1, let product = products.first, product != company { return product }
        return company.prefix(1).uppercased() + company.dropFirst()
    }

    // MARK: iCloud

    /// Ao desligar o iCloud Drive, o macOS deixa uma cópia local com a data no nome.
    @Sendable func iCloudArchives() -> [CleanupItem] {
        let cloud = home + "/Library/CloudStorage"
        let paths = directories(cloud).filter { $0.hasPrefix("iCloudDrive-iCloudDrive (") }.map { cloud + "/" + $0 }
            + directories(home).filter { $0.hasPrefix("iCloud Drive (Archive)") }.map { home + "/" + $0 }
        return measured(paths).map { path, bytes in
            let folder = (path as NSString).lastPathComponent
            let name = folder.hasPrefix("iCloudDrive-iCloudDrive (")
                ? String(localized: "Cópia antiga do iCloud Drive · \(String(folder.dropFirst(25).dropLast()))") : folder
            return CleanupItem(id: path, group: .iCloud, name: name,
                               detail: String(localized: "Ficou ao desligar o iCloud Drive · são arquivos seus, confira no Finder"),
                               kind: .review, bytes: bytes, action: .remove([path]), reveal: path)
        }
    }

    // MARK: Snapshots

    @Sendable func snapshots() -> [CleanupItem] {
        let count = Snapshots.count()
        guard count > 0 else { return [] }
        return [CleanupItem(id: "snapshots", group: .system, name: String(localized: "Snapshots do Time Machine"),
                            detail: String(localized: "\(count) locais · guardam o que você apagou por até 24 h · pede a senha de administrador"),
                            kind: .rebuilds, bytes: nil, action: .snapshots)]
    }

    // MARK: Auxiliares

    private static let searchRoots = ["/Applications", NSHomeDirectory() + "/Applications", "/System/Applications",
                                      "/System/Library/CoreServices", "/Library/Application Support"]

    func installedApps(roots: [String], depth: Int) -> [InstalledApp] {
        let existing = roots.filter { FileManager.default.fileExists(atPath: $0) }
        guard !existing.isEmpty else { return [] }
        let output = Shell.run("/usr/bin/find", existing + ["-maxdepth", "\(depth)", "-name", "*.app", "-prune"])
        return output.split(separator: "\n").compactMap { line in
            let path = String(line)
            guard CleanupRunner.isRealDirectory(path), let bundle = Bundle(path: path), let id = bundle.bundleIdentifier else { return nil }
            let name = FileManager.default.displayName(atPath: path)
            return InstalledApp(path: path, id: id, name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name)
        }
    }

    static func key(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    static func stripSuffix(_ name: String) -> String {
        for suffix in [".plist", ".savedState", ".binarycookies"] where name.hasSuffix(suffix) {
            return String(name.dropLast(suffix.count))
        }
        return name
    }

    /// "2BUA8C4S2C.com.1password" e "group.com.x.y" viram "com.1password" e "com.x.y". Nil se não parece um identificador.
    static func normalized(_ id: String) -> String? {
        var parts = id.lowercased().split(separator: ".").map(String.init)
        if let first = parts.first, first.count == 10, first.allSatisfy({ $0.isLetter || $0.isNumber }),
           first.contains(where: \.isNumber) { parts.removeFirst() }
        if parts.first == "group" || parts.first == "systemgroup" { parts.removeFirst() }
        guard parts.count >= 3, let tld = parts.first, (2...4).contains(tld.count), tld.allSatisfy(\.isLetter) else { return nil }
        return parts.joined(separator: ".")
    }

    static func vendor(_ normalized: String) -> String? {
        let parts = normalized.split(separator: ".")
        return parts.count >= 2 ? parts[0] + "." + parts[1] : nil
    }

    /// A parte do fabricante no identificador, quando dá para usá-la como nome de pasta.
    static func vendorKey(_ id: String) -> String? {
        guard let normalized = normalized(id) else { return nil }
        let name = key(String(normalized.split(separator: ".")[1]))
        return name.count >= 4 && !genericVendors.contains(name) ? name : nil
    }
}
