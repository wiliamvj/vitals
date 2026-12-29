import SwiftUI

struct PopoverView: View {
    @Bindable var monitor: Monitor
    let openCleanup: () -> Void
    @State private var login = LoginItem()

    /// Altura da aba mais alta. Trocar o tamanho da janela a cada aba faz o conteúdo pular e custa caro com o vidro.
    private static let contentHeight: CGFloat = 352

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GlassTabs(selection: $monitor.tab)
            VStack(alignment: .leading, spacing: 14) {
                header
                VStack(spacing: 4) { list }
                Spacer(minLength: 0)
                detail
            }
            .frame(minHeight: Self.contentHeight)
            Divider()
            settings
        }
        .padding(16)
        .frame(width: 330)
    }

    private var header: some View {
        HStack(spacing: 16) {
            RingView(fraction: fraction, color: isAlert ? Resource.alertColor : monitor.tab.nsColor, resource: monitor.tab)
                .frame(width: 76, height: 76)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("\(percent)%").font(.system(size: 34, weight: .semibold)).monospacedDigit()
                    if isAlert {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 18))
                            .accessibilityLabel("Uso muito alto")
                    }
                }
                .foregroundStyle(isAlert ? Color(nsColor: Resource.alertColor) : .primary)
                Text(subtitle).foregroundStyle(.secondary)
                if monitor.tab == .disk {
                    Text("\(Format.disk(monitor.disk.free)) livres").foregroundStyle(.secondary)
                }
            }
        }
    }

    private var percent: Int { Int((fraction * 100).rounded()) }
    private var isAlert: Bool { percent >= monitor.alertPercent }

    private var fraction: Double {
        switch monitor.tab {
        case .cpu: monitor.cpu
        case .ram: monitor.memory.fraction
        case .disk: monitor.disk.fraction
        }
    }

    private var subtitle: String {
        switch monitor.tab {
        case .cpu: SystemMetrics.coreSummary
        case .ram: String(localized: "\(Format.memory(monitor.memory.used)) de \(Format.memory(monitor.memory.total))")
        case .disk: String(localized: "\(Format.disk(monitor.disk.used)) usados de \(Format.disk(monitor.disk.total))")
        }
    }

    @ViewBuilder private var list: some View {
        switch monitor.tab {
        case .cpu:
            processRows(monitor.topCPU, scale: 100) { $0.cpu } label: { Format.percent($0.cpu) }
        case .ram:
            processRows(monitor.topRAM, scale: Double(monitor.topRAM.first?.memory ?? 1)) { Double($0.memory) }
                label: { Format.memory($0.memory) }
        case .disk:
            folderRows
        }
    }

    @ViewBuilder
    private func processRows(_ items: [ProcessItem], scale: Double, value: @escaping (ProcessItem) -> Double,
                             label: @escaping (ProcessItem) -> String) -> some View {
        if items.isEmpty { LoadingRow(text: "Medindo…") }
        ForEach(items) { item in
            UsageRow(icon: FileIcon.image(item.bundlePath ?? item.path), name: item.name,
                     value: label(item), fraction: value(item) / scale, color: monitor.tab.color) {
                KillButton(item: item) { monitor.askToKill(item) }
            }
            if monitor.target?.id == item.id { KillPanel(monitor: monitor, name: item.name) }
        }
    }

    @ViewBuilder private var folderRows: some View {
        if monitor.folders.isEmpty {
            if monitor.isScanning {
                LoadingRow(text: "Calculando as maiores pastas. Pode levar alguns minutos…")
            } else {
                HStack {
                    Text("Maiores pastas").foregroundStyle(.secondary)
                    Spacer()
                    Button("Calcular") { monitor.scanFolders() }.buttonStyle(.glass)
                }
                .padding(.vertical, 8)
            }
        }
        ForEach(monitor.folders) { folder in
            UsageRow(icon: FileIcon.image(folder.path), name: folder.displayName,
                     value: Format.disk(folder.bytes),
                     fraction: Double(folder.bytes) / Double(max(1, monitor.folders[0].bytes)),
                     color: monitor.tab.color) {
                RowButton(symbol: "arrow.up.right", help: "Abrir \(folder.displayName) no Finder") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: folder.path))
                }
            }
        }
        if !monitor.folders.isEmpty {
            HStack {
                Text(monitor.isScanning ? "Recalculando…" : "Calculado \(Format.ago(monitor.foldersDate))")
                Spacer()
                Button("Recalcular") { monitor.scanFolders() }.buttonStyle(.link).disabled(monitor.isScanning)
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        CleanupSection(monitor: monitor, open: openCleanup)
        if !monitor.hasFullDiskAccess {
            HStack {
                Text("Faltam pastas sem Acesso Total ao Disco").lineLimit(1)
                    .help("Documentos, Downloads, Filmes e dados de outros apps ficam de fora sem Acesso Total ao Disco.")
                Spacer()
                Button("Permitir") {
                    open("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
                }
                .buttonStyle(.link)
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var detail: some View {
        HStack {
            Text(detailText).foregroundStyle(.secondary).monospacedDigit()
            Spacer()
            Button {
                if monitor.tab == .disk {
                    NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory()))
                } else {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                }
            } label: {
                Label(monitor.tab == .disk ? "Finder" : "Monitor", systemImage: "arrow.up.right")
            }
            .buttonStyle(.glass)
        }
    }

    private var detailText: String {
        switch monitor.tab {
        case .cpu: String(localized: "Carga média \(monitor.load.formatted(.number.precision(.fractionLength(2))))")
        case .ram: String(localized: "Swap \(Format.memory(monitor.memory.swap))")
        case .disk: String(localized: "Leitura \(Format.rate(monitor.readRate)) · Escrita \(Format.rate(monitor.writeRate)) MB/s")
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingToggle(title: "Abrir ao iniciar o Mac", isOn: Binding(get: { login.isEnabled }, set: login.set))
            if let message = login.message {
                Text(message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            SettingToggle(title: "Mostrar números", isOn: $monitor.showNumbers)
            HStack {
                Text("Alerta vermelho a partir de")
                Spacer()
                Picker("Alerta vermelho a partir de", selection: $monitor.alertPercent) {
                    ForEach(Monitor.alertPercents, id: \.self) { Text(verbatim: "\($0)%").tag($0) }
                }
                .labelsHidden().fixedSize()
            }
            SettingToggle(title: "Piscar a barra ao bater \(monitor.alertPercent)%", isOn: $monitor.animatesAlert)
            HStack {
                Text("Atualizar a cada")
                Spacer()
                Picker("Atualizar a cada", selection: $monitor.interval) {
                    ForEach(Monitor.intervals, id: \.self) { seconds in
                        Text(seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min").tag(seconds)
                    }
                }
                .labelsHidden().fixedSize()
            }
            HStack {
                Spacer()
                Button("Sair") { NSApp.terminate(nil) }.buttonStyle(.glass).keyboardShortcut("q")
            }
        }
    }

    private func open(_ link: String) {
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }
}
