import AppKit
import Observation

enum Resource: String, CaseIterable, Identifiable {
    case cpu = "CPU", ram = "RAM", disk = "Disco"
    var id: Self { self }
    var title: String {
        switch self {
        case .cpu: "CPU"
        case .ram: "RAM"
        case .disk: String(localized: "Disco")
        }
    }
}

@MainActor @Observable
final class Monitor {
    enum KillPhase { case confirm, waiting, force, failed }

    private(set) var cpu = 0.0
    private(set) var memory = MemoryUsage()
    private(set) var disk = DiskUsage()
    private(set) var load = 0.0
    private(set) var readRate = 0.0
    private(set) var writeRate = 0.0
    private(set) var topCPU: [ProcessItem] = []
    private(set) var topRAM: [ProcessItem] = []
    private(set) var folders: [FolderItem] = []
    private(set) var foldersDate: Date?
    private(set) var isScanning = false
    private(set) var hasFullDiskAccess = false
    /// Snapshots locais do Time Machine; só lidos com a janela aberta.
    private(set) var snapshots = 0
    private(set) var isReleasingSnapshots = false
    private(set) var target: ProcessItem?
    private(set) var phase = KillPhase.confirm
    /// Valores inteiros à parte para o ícone só ser redesenhado quando muda algo visível.
    @ObservationIgnored private(set) var percents = [0, 0, 0]
    /// Barras apagadas neste instante da piscada de alerta.
    @ObservationIgnored private(set) var dimmed: Set<Int> = [] {
        didSet { if dimmed != oldValue { onIconChange?() } }
    }
    @ObservationIgnored var onIconChange: (() -> Void)?

    var showNumbers = UserDefaults.standard.bool(forKey: "showNumbers") {
        didSet {
            UserDefaults.standard.set(showNumbers, forKey: "showNumbers")
            onIconChange?()
        }
    }

    var tab = Resource.cpu {
        didSet {
            guard tab != oldValue else { return }
            if phase != .waiting { cancelKill() }
        }
    }

    @ObservationIgnored private let sampler = ProcessSampler()
    @ObservationIgnored private var isOpen = false
    @ObservationIgnored private var previousTicks = SystemMetrics.cpuTicks()
    @ObservationIgnored private var previousIO: (counters: DiskCounters, date: Date)?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var diskDate = Date.distantPast
    @ObservationIgnored private var lastCPU = 0.0
    @ObservationIgnored private var processTask: Task<Void, Never>?
    @ObservationIgnored private var killTask: Task<Void, Never>?
    @ObservationIgnored private var blinkTask: Task<Void, Never>?
    @ObservationIgnored private var lastAlert: [Int: Date] = [:]

    static let intervals = [2, 5, 10, 30, 60]

    var interval: Int {
        didSet {
            guard interval != oldValue else { return }
            UserDefaults.standard.set(interval, forKey: "interval")
            startRefreshing()
            if isOpen { startSamplingProcesses() }
        }
    }

    static let alertPercents = [50, 60, 70, 75, 80, 85, 90, 95]

    var alertPercent: Int {
        didSet {
            guard alertPercent != oldValue else { return }
            UserDefaults.standard.set(alertPercent, forKey: "alertPercent")
            stopBlinking()
            lastAlert = [:]
            onIconChange?()
            alert(percents.indices.filter { percents[$0] >= alertPercent && percents[$0] < oldValue })
        }
    }

    var animatesAlert: Bool {
        didSet {
            guard animatesAlert != oldValue else { return }
            UserDefaults.standard.set(animatesAlert, forKey: "animatesAlert")
            stopBlinking()
            lastAlert = [:]
            // Ao ligar, quem já está em alerta pisca para mostrar o efeito.
            alert(percents.indices.filter { percents[$0] >= alertPercent })
        }
    }

    init() {
        let savedAlert = UserDefaults.standard.integer(forKey: "alertPercent")
        alertPercent = Self.alertPercents.contains(savedAlert) ? savedAlert : 90
        animatesAlert = UserDefaults.standard.object(forKey: "animatesAlert") as? Bool
            ?? !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let saved = UserDefaults.standard.integer(forKey: "interval")
        interval = Self.intervals.contains(saved) ? saved : 5
        if let data = UserDefaults.standard.data(forKey: "folders"),
           let saved = try? JSONDecoder().decode([FolderItem].self, from: data) {
            folders = saved
            foldersDate = UserDefaults.standard.object(forKey: "foldersDate") as? Date
        }
        startRefreshing()
        // Com a tela apagada ninguém vê o ícone.
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.timer?.invalidate() }
        }
        center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.previousTicks = SystemMetrics.cpuTicks()
                self?.startRefreshing()
            }
        }
    }

    private func startRefreshing() {
        timer?.invalidate()
        let pause = Double(interval)
        let timer = Timer(fire: Date().addingTimeInterval(1), interval: pause, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        // A folga deixa o macOS juntar este despertar com outros e gastar menos bateria.
        timer.tolerance = pause / 4
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func popoverChanged(isOpen: Bool) {
        guard isOpen != self.isOpen else { return }
        self.isOpen = isOpen
        processTask?.cancel()
        guard isOpen else {
            previousIO = nil
            if phase != .waiting { cancelKill() }
            return
        }
        hasFullDiskAccess = FolderScanner.hasFullDiskAccess
        refresh()
        refreshSnapshots()
        startSamplingProcesses()
    }

    private func startSamplingProcesses() {
        processTask?.cancel()
        let pause = Double(interval)
        processTask = Task { [weak self, sampler] in
            await sampler.reset()
            while !Task.isCancelled {
                let result = await sampler.sample()
                guard let self, !Task.isCancelled else { return }
                self.update(result)
                try? await Task.sleep(for: .seconds(result.hasCPU ? pause : 0.7))
            }
        }
    }

    private func refresh() {
        var latestCPU = lastCPU
        if let now = SystemMetrics.cpuTicks() {
            if let old = previousTicks {
                let busy = Double(now.busy &- old.busy), idle = Double(now.idle &- old.idle)
                // Abrir a janela logo após uma leitura daria uma amostra curta demais para valer.
                if busy + idle >= 100 {
                    latestCPU = busy / (busy + idle)
                    previousTicks = now
                }
            } else {
                previousTicks = now
            }
        }
        lastCPU = latestCPU
        let latestMemory = SystemMetrics.memory()
        // Perguntar o espaço livre custa mil vezes mais que ler CPU e RAM, e o disco muda devagar:
        // fechado, só a cada 5 min. Abrir a janela lê de novo se já passaram 30 s.
        if Date().timeIntervalSince(diskDate) >= (isOpen ? 30 : 300), let usage = SystemMetrics.disk() {
            disk = usage
            diskDate = Date()
            if isOpen { refreshSnapshots() }
        }
        // Com o popover fechado, publicar estes valores redesenharia uma janela invisível a cada leitura.
        if isOpen {
            cpu = latestCPU
            memory = latestMemory
            load = SystemMetrics.loadAverage()
            updateDiskRates()
        }
        let next = [latestCPU, latestMemory.fraction, disk.fraction].map { Int(($0 * 100).rounded()) }
        guard next != percents else { return }
        let entered = next.indices.filter { next[$0] >= alertPercent && percents[$0] < alertPercent }
        percents = next
        onIconChange?()
        alert(entered)
    }

    /// A animação é curta e só na entrada: contínua, gastaria CPU enquanto o alerta durasse.
    private func alert(_ entered: [Int]) {
        guard animatesAlert else { return }
        // Um valor oscilando em torno do limite não pode ficar piscando a cada leitura.
        let fresh = entered.filter { Date().timeIntervalSince(lastAlert[$0] ?? .distantPast) > 60 }
        guard !fresh.isEmpty else { return }
        for index in fresh { lastAlert[index] = Date() }
        blinkTask?.cancel()
        dimmed = []
        blinkTask = Task { [weak self] in
            for step in 0..<12 {
                guard let self, !Task.isCancelled else { return }
                self.dimmed = step.isMultiple(of: 2) ? Set(fresh) : []
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
    }

    private func stopBlinking() {
        blinkTask?.cancel()
        dimmed = []
    }

    private func updateDiskRates() {
        let counters = SystemMetrics.diskCounters(), now = Date()
        if let old = previousIO, case let elapsed = now.timeIntervalSince(old.date), elapsed > 0.5 {
            readRate = Double(counters.read - min(counters.read, old.counters.read)) / elapsed
            writeRate = Double(counters.written - min(counters.written, old.counters.written)) / elapsed
        }
        previousIO = (counters, now)
    }

    private func update(_ sample: ProcessSampler.Sample) {
        // A lista congela durante a confirmação para a linha não fugir debaixo do cursor.
        guard target == nil else { return }
        topRAM = sample.topRAM
        if sample.hasCPU { topCPU = sample.topCPU }
    }

    // MARK: Encerrar

    func askToKill(_ item: ProcessItem) {
        guard !item.isLocked else { return }
        killTask?.cancel()
        target = item
        phase = .confirm
    }

    func cancelKill() {
        killTask?.cancel()
        target = nil
        phase = .confirm
    }

    func confirmKill() {
        guard let target else { return }
        ProcessKiller.terminate(target)
        waitForExit(of: target, otherwise: .force)
    }

    func forceKill() {
        guard let target else { return }
        ProcessKiller.force(target)
        waitForExit(of: target, otherwise: .failed)
    }

    private func waitForExit(of item: ProcessItem, otherwise next: KillPhase) {
        phase = .waiting
        killTask?.cancel()
        killTask = Task { [weak self] in
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                if ProcessKiller.hasExited(item) {
                    self.topCPU.removeAll { $0.id == item.id }
                    self.topRAM.removeAll { $0.id == item.id }
                    self.target = nil
                    self.phase = .confirm
                    return
                }
            }
            self?.phase = next
        }
    }

    // MARK: Snapshots

    private func refreshSnapshots() {
        Task {
            snapshots = await Task.detached(priority: .utility) { Snapshots.count() }.value
        }
    }

    func releaseSnapshots() {
        guard !isReleasingSnapshots else { return }
        isReleasingSnapshots = true
        Task {
            _ = await Task.detached(priority: .utility) { Snapshots.release() }.value
            isReleasingSnapshots = false
            diskDate = .distantPast
            refresh()
            refreshSnapshots()
        }
    }

    // MARK: Pastas

    func scanFolders() {
        guard !isScanning else { return }
        isScanning = true
        Task {
            let result = await Task.detached(priority: .background) { FolderScanner.largest(3) }.value
            isScanning = false
            guard !result.isEmpty else { return }
            folders = result
            foldersDate = Date()
            UserDefaults.standard.set(try? JSONEncoder().encode(result), forKey: "folders")
            UserDefaults.standard.set(foldersDate, forKey: "foldersDate")
        }
    }
}
