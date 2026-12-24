import AppKit
import Darwin

struct ProcessItem: Identifiable, Equatable {
    let id: String
    let name: String
    let path: String
    let bundlePath: String?
    let pids: [pid_t]
    let isLocked: Bool
    var cpu: Double
    var memory: UInt64
}

actor ProcessSampler {
    private struct Raw {
        let pid: pid_t
        let uid: uid_t
        let cpuTime: Double
        let rss: UInt64
        let path: String
    }

    private var previous: [pid_t: (time: Double, path: String)] = [:]
    private var previousDate: Date?

    func reset() {
        previous = [:]
        previousDate = nil
    }

    /// Só há uso de CPU a partir da segunda amostra; a primeira devolve `hasCPU == false`.
    func sample() -> (items: [ProcessItem], hasCPU: Bool) {
        let raws = Self.readProcesses()
        let now = Date()
        let elapsed = previousDate.map { now.timeIntervalSince($0) } ?? 0
        var groups: [String: [Raw]] = [:]
        for raw in raws {
            let key = Self.bundlePath(raw.path).map { "\(raw.uid):\($0)" } ?? "pid:\(raw.pid)"
            groups[key, default: []].append(raw)
        }
        let items = groups.map { key, members -> ProcessItem in
            let bundle = Self.bundlePath(members[0].path)
            var cpu = 0.0
            if elapsed > 0 {
                for raw in members {
                    if let old = previous[raw.pid], old.path == raw.path {
                        cpu += max(0, raw.cpuTime - old.time) / elapsed * 100
                    }
                }
            }
            return ProcessItem(
                id: key,
                name: Self.name(path: members[0].path, bundle: bundle),
                path: members[0].path,
                bundlePath: bundle,
                pids: members.map(\.pid),
                isLocked: members.contains { Self.isLocked(uid: $0.uid, path: $0.path, pid: $0.pid) },
                cpu: cpu,
                memory: members.reduce(0) { $0 + (Self.footprint($1.pid) ?? $1.rss) }
            )
        }
        previous = Dictionary(raws.map { ($0.pid, ($0.cpuTime, $0.path)) }, uniquingKeysWith: { $1 })
        previousDate = now
        return (items, elapsed > 0)
    }

    // O ps tem privilégio para ler processos de outros usuários (ex.: WindowServer); as APIs públicas não.
    private static func readProcesses() -> [Raw] {
        Shell.run("/bin/ps", ["-Axo", "pid=,uid=,time=,rss=,comm="], qos: .userInitiated)
            .split(separator: "\n")
            .compactMap { line in
                let parts = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
                guard parts.count == 5, let pid = pid_t(parts[0]), pid > 0, let uid = uid_t(parts[1]),
                      let rss = UInt64(parts[3]) else { return nil }
                let command = parts[4].trimmingCharacters(in: .whitespaces)
                return Raw(pid: pid, uid: uid, cpuTime: seconds(parts[2]), rss: rss * 1024,
                           path: executablePath(pid) ?? command)
            }
    }

    static func seconds(_ text: Substring) -> Double {
        let dayParts = text.split(separator: "-")
        let days = dayParts.count == 2 ? Double(dayParts[0]) ?? 0 : 0
        let clock = (dayParts.last ?? "").split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
        return days * 86_400 + clock
    }

    static func executablePath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
    }

    private static func footprint(_ pid: pid_t) -> UInt64? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return result == 0 ? info.ri_phys_footprint : nil
    }

    /// O .app mais externo: soma os processos auxiliares (abas do navegador etc.) ao app principal.
    static func bundlePath(_ path: String) -> String? {
        guard path.hasPrefix("/"), let range = path.range(of: ".app/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    private static func isLocked(uid: uid_t, path: String, pid: pid_t) -> Bool {
        if uid != getuid() || pid == getpid() { return true }
        return path.contains("/System/Library/")
            || ["/usr/libexec/", "/usr/sbin/", "/sbin/"].contains { path.hasPrefix($0) }
    }

    private static func name(path: String, bundle: String?) -> String {
        let last = ((bundle ?? path) as NSString).lastPathComponent
        return bundle == nil ? last : (last as NSString).deletingPathExtension
    }
}

enum ProcessKiller {
    /// Um PID pode ser reaproveitado entre a lista e o clique; só vale se ainda for o mesmo executável.
    @MainActor
    static func alive(_ item: ProcessItem) -> [pid_t] {
        item.pids.filter { pid in
            guard let path = ProcessSampler.executablePath(pid) else { return false }
            if let bundle = item.bundlePath { return path.hasPrefix(bundle + "/") }
            return path == item.path
        }
    }

    @MainActor
    private static func applications(_ item: ProcessItem) -> [NSRunningApplication] {
        guard let bundle = item.bundlePath else { return [] }
        return NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == bundle && !$0.isTerminated }
    }

    @MainActor
    static func terminate(_ item: ProcessItem) {
        guard !item.isLocked else { return }
        let apps = applications(item)
        if apps.isEmpty {
            alive(item).forEach { kill($0, SIGTERM) }
        } else {
            apps.forEach { $0.terminate() }
        }
    }

    @MainActor
    static func force(_ item: ProcessItem) {
        guard !item.isLocked else { return }
        applications(item).forEach { $0.forceTerminate() }
        alive(item).forEach { kill($0, SIGKILL) }
    }

    @MainActor
    static func hasExited(_ item: ProcessItem) -> Bool {
        applications(item).isEmpty && alive(item).isEmpty
    }
}
