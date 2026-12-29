import AppKit
import Observation

@MainActor @Observable
final class CleanupModel {
    enum Phase { case idle, scanning, picking, confirming, cleaning, done }
    enum Selection { case recommended, all, none }

    private(set) var phase = Phase.idle
    /// Tudo o que a análise achou; `items` esconde os apps usados dentro do prazo escolhido.
    private(set) var found: [CleanupItem] = []
    private(set) var selected: Set<String> = []
    private(set) var outcomes: [String: CleanupOutcome] = [:]
    private(set) var current: CleanupItem?
    private(set) var progress = 0.0
    private(set) var freed: Int64 = 0
    private(set) var trashed: Int64 = 0
    private(set) var disk = DiskUsage()
    private(set) var isStopping = false
    /// A limpeza terminou, mas snapshots do Time Machine ainda seguram boa parte do espaço.
    private(set) var snapshotHint = false
    private(set) var isReleasing = false

    var unusedDays: Int {
        didSet {
            UserDefaults.standard.set(unusedDays, forKey: "unusedDays")
            selected.formIntersection(items.map(\.id))
        }
    }

    init() {
        let saved = UserDefaults.standard.integer(forKey: "unusedDays")
        unusedDays = CleanupScanner.unusedDayOptions.contains(saved) ? saved : 90
    }

    var items: [CleanupItem] {
        let cutoff = Date().addingTimeInterval(-Double(unusedDays) * 86_400)
        return found.filter { $0.lastUsed.map { $0 < cutoff } ?? true }
    }

    @ObservationIgnored private var scanID = 0

    var chosen: [CleanupItem] { items.filter { selected.contains($0.id) } }
    var chosenBytes: Int64 { chosen.reduce(0) { $0 + ($1.bytes ?? 0) } }
    var foundBytes: Int64 { items.reduce(0) { $0 + ($1.blocked == nil ? $1.bytes ?? 0 : 0) } }

    private var running: [RunningApp] {
        NSWorkspace.shared.runningApplications.map { RunningApp(name: $0.localizedName ?? "", bundleID: $0.bundleIdentifier ?? "") }
    }

    func windowOpened() {
        if phase == .idle || phase == .done { scan() }
    }

    func windowClosed() {
        guard phase != .cleaning else { return }
        scanID += 1
        phase = .idle
        found = []
    }

    func scan() {
        guard phase != .cleaning else { return }
        scanID += 1
        let id = scanID, running = running
        phase = .scanning
        found = []
        snapshotHint = false
        selected = []
        outcomes = [:]
        progress = 0
        freed = 0
        trashed = 0
        refreshDisk()
        Task {
            let openFiles = await Task.detached(priority: .utility) { CleanupRunner.openFiles() }.value
            guard id == scanID else { return }
            let steps = CleanupScanner(running: running, openFiles: openFiles).steps()
            await withTaskGroup(of: [CleanupItem].self) { group in
                var pending = steps.makeIterator()
                // Três por vez: mais que isso disputa o disco e deixa o Mac lento.
                for _ in 0..<3 { if let step = pending.next() { group.addTask(priority: .utility) { step() } } }
                var finished = 0
                for await batch in group {
                    guard id == scanID else { return group.cancelAll() }
                    finished += 1
                    progress = Double(finished) / Double(steps.count)
                    add(batch, openFiles: openFiles)
                    if let step = pending.next() { group.addTask(priority: .utility) { step() } }
                }
            }
            guard id == scanID else { return }
            phase = .picking
            select(.recommended)
        }
    }

    private func add(_ batch: [CleanupItem], openFiles: Set<String>) {
        let checked = batch.map { item -> CleanupItem in
            var item = item
            let paths: [String] = switch item.action {
            case .remove(let paths): paths
            case .artifact(let path), .empty(let path): [path]
            case .uninstall(let app, let data): [app] + data
            case .caches, .command, .snapshots: []
            }
            if item.blocked == nil, CleanupRunner.isInUse(paths, openFiles: openFiles) { item.blocked = String(localized: "Em uso agora") }
            return item
        }
        found = (found + checked).sorted {
            ($0.group.rawValue, $1.bytes ?? 0, $0.name) < ($1.group.rawValue, $0.bytes ?? 0, $1.name)
        }
    }

    func select(_ selection: Selection) {
        selected = Set(items.filter { item in
            guard item.blocked == nil, item.inPresets else { return false }
            switch selection {
            case .recommended: return item.kind == .rebuilds
            case .all: return item.kind != .review
            case .none: return false
            }
        }.map(\.id))
    }

    func toggle(_ item: CleanupItem) {
        guard phase == .picking, item.blocked == nil else { return }
        if selected.remove(item.id) == nil { selected.insert(item.id) }
    }

    func askToClean() { if phase == .picking, !selected.isEmpty { phase = .confirming } }
    func back() { if phase == .confirming { phase = .picking } }
    func stop() { isStopping = true }

    func clean(toTrash: Bool) {
        guard phase == .confirming else { return }
        phase = .cleaning
        isStopping = false
        progress = 0
        // Containers por último: apagá-los antes deixaria "sem uso" imagens e volumes que não estavam na lista.
        let queue = chosen.filter { $0.id != "docker-container" } + chosen.filter { $0.id == "docker-container" }
        let runner = CleanupRunner(running: running, usesTrash: toTrash)
        let freeBefore = Snapshots.realFree()
        Task {
            for (index, item) in queue.enumerated() {
                if isStopping { break }
                current = item
                let outcome = await Task.detached(priority: .utility) {
                    runner.run(item, openFiles: CleanupRunner.openFiles())
                }.value
                outcomes[item.id] = outcome
                switch outcome {
                case .cleaned(let bytes), .partial(let bytes): freed += bytes
                case .trashed(let bytes): trashed += bytes
                case .split(let cleaned, let moved):
                    freed += cleaned
                    trashed += moved
                case .skipped: break
                }
                progress = Double(index + 1) / Double(queue.count)
                refreshDisk()
            }
            current = nil
            let gained = Snapshots.realFree() - freeBefore
            let snapshotsCleaned = outcomes["snapshots"] != nil
            if freed >= 1_000_000_000, gained < freed / 2, !snapshotsCleaned {
                snapshotHint = await Task.detached(priority: .utility) { Snapshots.count() }.value > 0
            }
            phase = .done
        }
    }

    func releaseSnapshots() {
        guard !isReleasing else { return }
        isReleasing = true
        Task {
            let released = await Task.detached(priority: .utility) { Snapshots.release() }.value
            isReleasing = false
            if released { snapshotHint = false }
            refreshDisk()
        }
    }

    private func refreshDisk() {
        if let usage = SystemMetrics.disk() { disk = usage }
    }
}
