import AppKit
import Darwin

struct ProcessItem: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let path: String
    let bundlePath: String?
    private(set) var pids: [pid_t]
    private(set) var isLocked: Bool
    private(set) var cpu: Double
    private(set) var memory: UInt64

    mutating func merge(_ pid: pid_t, cpu: Double, memory: UInt64, isLocked: Bool) {
        pids.append(pid)
        self.cpu += cpu
        self.memory += memory
        self.isLocked = self.isLocked || isLocked
    }
}

actor ProcessSampler {
    struct Sample: Sendable {
        let topCPU: [ProcessItem]
        let topRAM: [ProcessItem]
        /// Só há uso de CPU a partir da segunda amostra.
        let hasCPU: Bool
    }

    /// O que não muda durante a vida do processo.
    private struct Identity {
        let start: UInt64
        let group: String
        let name: String
        let path: String
        let bundle: String?
        let isLocked: Bool
    }

    private struct Usage {
        let identity: Identity
        let time: Double
        let memory: UInt64
        var cpu = 0.0
    }

    // O ps custa vinte vezes mais que todo o resto da amostra; os processos dos outros usuários mudam pouco.
    private static let foreignInterval = 15.0
    /// Cinco linhas deixam CPU e RAM com a altura da aba Disco, e a janela não muda de tamanho na troca.
    private static let listed = 5

    private var own: [pid_t: Usage] = [:]
    private var foreign: [pid_t: Usage] = [:]
    private var ownDate: Date?
    private var foreignDate: Date?
    private var foreignHasCPU = false

    func reset() {
        own = [:]
        foreign = [:]
        ownDate = nil
        foreignDate = nil
        foreignHasCPU = false
    }

    func sample() -> Sample {
        let hasCPU = ownDate != nil
        readOwn()
        if !foreignHasCPU || Date().timeIntervalSince(foreignDate ?? .distantPast) >= Self.foreignInterval { readForeign() }

        var groups: [String: ProcessItem] = [:]
        for (pid, usage) in own { Self.add(pid, usage, to: &groups) }
        for (pid, usage) in foreign { Self.add(pid, usage, to: &groups) }
        let items = groups.values
        return Sample(topCPU: Array(items.sorted { $0.cpu > $1.cpu }.prefix(Self.listed)),
                      topRAM: Array(items.sorted { $0.memory > $1.memory }.prefix(Self.listed)), hasCPU: hasCPU)
    }

    private static func add(_ pid: pid_t, _ usage: Usage, to groups: inout [String: ProcessItem]) {
        let identity = usage.identity
        groups[identity.group, default: ProcessItem(id: identity.group, name: identity.name, path: identity.path,
                                                    bundlePath: identity.bundle, pids: [], isLocked: false, cpu: 0, memory: 0)]
            .merge(pid, cpu: usage.cpu, memory: usage.memory, isLocked: identity.isLocked)
    }

    private func readOwn() {
        let now = Date(), elapsed = ownDate.map { now.timeIntervalSince($0) } ?? 0
        var next: [pid_t: Usage] = [:]
        for pid in Self.allPIDs() {
            // Falha para processos de outros usuários, que vêm do ps.
            guard let info = Self.resources(pid) else { continue }
            let old = own[pid].flatMap { $0.identity.start == info.ri_proc_start_abstime ? $0 : nil }
            guard let identity = old?.identity ?? Self.identity(pid, uid: getuid(), start: info.ri_proc_start_abstime) else { continue }
            var usage = Usage(identity: identity, time: Double(info.ri_user_time + info.ri_system_time) * Self.tick,
                              memory: info.ri_phys_footprint)
            if let old, elapsed > 0 { usage.cpu = max(0, usage.time - old.time) / elapsed * 100 }
            next[pid] = usage
        }
        own = next
        ownDate = now
    }

    // O ps tem privilégio para ler processos de outros usuários (ex.: WindowServer); as APIs públicas não.
    private func readForeign() {
        let now = Date(), elapsed = foreignDate.map { now.timeIntervalSince($0) } ?? 0
        var next: [pid_t: Usage] = [:]
        for line in Shell.run("/bin/ps", ["-Axo", "pid=,uid=,time=,rss="], qos: .userInitiated).split(separator: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count == 4, let pid = pid_t(parts[0]), pid > 0, let uid = uid_t(parts[1]), uid != getuid(),
                  let kilobytes = UInt64(parts[3]), let identity = Self.identity(pid, uid: uid, start: 0) else { continue }
            var usage = Usage(identity: identity, time: Self.seconds(parts[2]), memory: kilobytes * 1024)
            if let old = foreign[pid], old.identity.path == identity.path, elapsed > 0 {
                usage.cpu = max(0, usage.time - old.time) / elapsed * 100
            }
            next[pid] = usage
        }
        foreignHasCPU = elapsed > 0
        foreign = next
        foreignDate = now
    }

    private static func identity(_ pid: pid_t, uid: uid_t, start: UInt64) -> Identity? {
        guard let path = executablePath(pid) else { return nil }
        let bundle = bundlePath(path)
        return Identity(start: start, group: bundle.map { "\(uid):\($0)" } ?? "pid:\(pid)", name: name(path: path, bundle: bundle),
                        path: path, bundle: bundle, isLocked: isLocked(uid: uid, path: path, pid: pid))
    }

    private static func allPIDs() -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        return pids.prefix(Int(max(0, count))).filter { $0 > 0 }
    }

    private static let tick: Double = {
        var base = mach_timebase_info()
        mach_timebase_info(&base)
        return Double(base.numer) / Double(base.denom) / 1e9
    }()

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

    private static func resources(_ pid: pid_t) -> rusage_info_v4? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return result == 0 ? info : nil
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
