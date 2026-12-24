import Foundation

struct FolderItem: Identifiable, Codable, Equatable {
    var id: String { path }
    let path: String
    let bytes: Int64
    var displayName: String { (path as NSString).abbreviatingWithTildeInPath }
}

enum FolderScanner {
    private static let home = NSHomeDirectory()

    static var hasFullDiskAccess: Bool {
        let handle = FileHandle(forReadingAtPath: home + "/Library/Application Support/com.apple.TCC/TCC.db")
        try? handle?.close()
        return handle != nil
    }

    static func largest(_ limit: Int) -> [FolderItem] {
        let paths = candidates(fullAccess: hasFullDiskAccess)
        guard !paths.isEmpty else { return [] }
        let items = Shell.run("/usr/bin/du", ["-skx"] + paths, qos: .background)
            .split(separator: "\n")
            .compactMap { line -> FolderItem? in
                let parts = line.split(separator: "\t", maxSplits: 1)
                guard parts.count == 2, let kilobytes = Int64(parts[0]) else { return nil }
                return FolderItem(path: String(parts[1]), bytes: kilobytes * 1024)
            }
        return Array(items.sorted { $0.bytes > $1.bytes }.prefix(limit))
    }

    // Sem Acesso Total ao Disco, ler essas pastas faria o macOS abrir um pedido de permissão para cada uma.
    private static let protectedHome: Set<String> = [
        "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", ".Trash",
    ]
    private static let protectedLibrary: Set<String> = [
        "Containers", "Group Containers", "Mail", "Messages", "Safari", "Calendars", "Photos",
        "Suggestions", "Biome", "Cookies", "HomeKit", "IdentityServices", "Metadata", "Sharing",
        "Shortcuts", "StatusKit", "Autosave Information", "Daemon Containers", "DuetExpertCenter",
        "IntelligencePlatform", "PersonalizationPortrait", "Reminders", "Trial", "ContainerManager",
    ]
    // Pastas de nuvem podem baixar arquivos só por serem percorridas.
    private static let cloud: Set<String> = ["Mobile Documents", "CloudStorage"]

    private static func candidates(fullAccess: Bool) -> [String] {
        let library = home + "/Library"
        var result = ["/Applications"]
        result += children(home).filter { $0 != "Library" && (fullAccess || !protectedHome.contains($0)) }
            .map { home + "/" + $0 }
        let split: Set<String> = ["Application Support", "Containers", "Group Containers"]
        for name in children(library) where !cloud.contains(name) && (fullAccess || !protectedLibrary.contains(name)) {
            let path = library + "/" + name
            result += split.contains(name) ? children(path).map { path + "/" + $0 } : [path]
        }
        return result
    }

    private static func children(_ path: String) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        return names.filter { name in
            let attributes = try? FileManager.default.attributesOfItem(atPath: path + "/" + name)
            return attributes?[.type] as? FileAttributeType != .typeSymbolicLink
        }
    }
}
