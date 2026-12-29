import SwiftUI

struct CleanupView: View {
    @Bindable var model: CleanupModel
    @AppStorage("cleanupToTrash") private var toTrash = false

    var body: some View {
        VStack(spacing: 0) {
            hero
            if model.phase == .done, model.snapshotHint { snapshotTip }
            if model.phase == .picking { chips }
            list
            Divider()
            footer
        }
        .frame(minWidth: 560, idealWidth: 640, minHeight: 520, idealHeight: 720)
    }

    // MARK: Topo

    private var hero: some View {
        VStack(spacing: 6) {
            PulseLine(progress: pulse).frame(height: 84)
            Text(title).font(.system(size: 42, weight: .semibold)).monospacedDigit()
            Text(subtitle).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            DiskBar(disk: model.disk, gain: isPicking ? directBytes : 0).padding(.top, 10)
        }
        .padding(.horizontal, 24).padding(.bottom, 16)
    }

    private var isPicking: Bool { model.phase == .picking || model.phase == .confirming }

    /// O que vai para a Lixeira ainda ocupa o disco até ela ser esvaziada.
    private var directBytes: Int64 {
        model.chosen.filter { !toTrash || !$0.supportsTrash }.reduce(0) { $0 + ($1.bytes ?? 0) }
    }

    private var pulse: Double {
        guard isPicking else { return model.progress }
        return model.foundBytes == 0 ? 0 : Double(model.chosenBytes) / Double(model.foundBytes)
    }

    private var title: String {
        switch model.phase {
        case .idle, .scanning: Format.disk(model.foundBytes)
        case .picking, .confirming: Format.disk(model.chosenBytes)
        case .cleaning: Format.disk(model.freed + model.trashed)
        case .done where model.freed == 0 && model.trashed > 0: String(localized: "\(Format.disk(model.trashed)) na Lixeira")
        case .done: String(localized: "\(Format.disk(model.freed)) liberados")
        }
    }

    private var subtitle: String {
        switch model.phase {
        case .idle, .scanning: return String(localized: "Procurando na sua pasta pessoal…")
        case .picking, .confirming: return String(localized: "selecionados de \(Format.disk(model.foundBytes)) encontrados")
        case .cleaning:
            if model.isStopping { return String(localized: "Parando depois deste item…") }
            return model.current.map { String(localized: "Limpando \($0.name) · \($0.detail)") } ?? ""
        case .done:
            let failed = model.outcomes.values.filter {
                switch $0 {
                case .cleaned, .trashed, .split: false
                case .skipped, .partial: true
                }
            }.count
            let cleaned = model.outcomes.count - failed
            return failed == 0 ? String(localized: "\(cleaned) itens limpos, nenhum erro")
                : String(localized: "\(cleaned) itens limpos, \(failed) com pendência")
        }
    }

    private var chips: some View {
        HStack(spacing: 8) {
            Button("Recomendado") { model.select(.recommended) }
            Button("Tudo") { model.select(.all) }.help("Não inclui os itens marcados como “Confira antes”")
            Button("Nada") { model.select(.none) }
            Spacer()
            Text("\(model.selected.count) itens").foregroundStyle(.secondary).monospacedDigit()
        }
        .buttonStyle(.glass)
        .padding(.horizontal, 24).padding(.bottom, 10)
    }

    private var snapshotTip: some View {
        HStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
            Text("O espaço livre quase não mudou: snapshots do Time Machine ainda guardam esses arquivos.")
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if model.isReleasing {
                ProgressView().controlSize(.small)
            } else {
                Button("Liberar agora") { model.releaseSnapshots() }.buttonStyle(.glassProminent)
            }
        }
        .padding(12)
        .background(.primary.opacity(0.07), in: .rect(cornerRadius: 12))
        .padding(.horizontal, 24).padding(.bottom, 12)
    }

    // MARK: Lista

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(CleanupGroup.allCases, id: \.self) { group in
                    let items = model.items.filter { $0.group == group }
                    // Apps sem uso aparecem mesmo vazios pelo filtro de dias: com 90, pode haver apps de 30 escondidos.
                    let hasHidden = group == .unusedApps && model.found.contains { $0.group == group }
                    if !items.isEmpty || hasHidden {
                        HStack {
                            Text(group.title).font(.headline)
                            if group == .unusedApps { daysPicker }
                            Spacer()
                            Text(Format.disk(items.reduce(0) { $0 + ($1.bytes ?? 0) })).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 4)
                        ForEach(items) { CleanupRow(item: $0, model: model) }
                        if items.isEmpty {
                            Text("Nenhum app sem abrir há \(model.unusedDays) dias").font(.caption).foregroundStyle(.secondary)
                                .padding(.horizontal, 8).padding(.vertical, 6)
                        }
                    }
                }
                if model.items.isEmpty, model.phase == .picking {
                    Text("Nada para limpar").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(40)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 16)
        }
        .frame(maxHeight: .infinity)
    }

    private var daysPicker: some View {
        HStack(spacing: 4) {
            Text("sem abrir há").foregroundStyle(.secondary)
            Picker("Sem abrir há", selection: $model.unusedDays) {
                ForEach(CleanupScanner.unusedDayOptions, id: \.self) { Text("\($0) dias").tag($0) }
            }
            .labelsHidden().fixedSize()
            .disabled(model.phase != .picking)
        }
        .font(.callout)
    }

    // MARK: Rodapé

    private var footer: some View {
        HStack(spacing: 10) {
            footerText.foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer()
            switch model.phase {
            case .idle, .scanning:
                ProgressView().controlSize(.small)
            case .picking:
                Button("Analisar de novo") { model.scan() }.buttonStyle(.glass)
                Button("Limpar…") { model.askToClean() }.buttonStyle(.glassProminent).disabled(model.selected.isEmpty)
            case .confirming:
                Button("Voltar") { model.back() }.buttonStyle(.glass)
                Button(toTrash ? "Mover para a Lixeira" : "Apagar") { model.clean(toTrash: toTrash) }.buttonStyle(.glassProminent).tint(.red)
            case .cleaning:
                Button("Parar") { model.stop() }.buttonStyle(.glass).disabled(model.isStopping)
            case .done:
                Button("Analisar de novo") { model.scan() }.buttonStyle(.glass)
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 24).padding(.vertical, 16)
    }

    @ViewBuilder private var footerText: some View {
        switch model.phase {
        case .idle, .scanning: Text("Só leitura: a análise não altera nada.")
        case .picking:
            VStack(alignment: .leading, spacing: 6) {
                Text("Nada é apagado antes de você confirmar.")
                Toggle("Mover para a Lixeira em vez de apagar", isOn: $toTrash).toggleStyle(.checkbox).controlSize(.regular)
            }
        case .confirming:
            VStack(alignment: .leading, spacing: 2) {
                if toTrash {
                    Text("Mover \(model.chosen.count) itens (\(Format.disk(model.chosenBytes))) para a Lixeira?").bold().foregroundStyle(.primary)
                    Text("O espaço só é liberado quando você esvaziar a Lixeira.")
                    let direct = model.chosen.filter { !$0.supportsTrash }
                    if !direct.isEmpty {
                        Text("Apagados direto, sem volta: \(direct.map(\.name).formatted(.list(type: .and)))").foregroundStyle(.red)
                    }
                } else {
                    Text("Apagar \(model.chosen.count) itens (\(Format.disk(model.chosenBytes)))?").bold().foregroundStyle(.primary)
                    if model.chosen.contains(where: { if case .uninstall = $0.action { true } else { false } }) {
                        Text("Os apps vão para a Lixeira; os dados deles são apagados.")
                    }
                }
                if toTrash {
                    EmptyView()
                } else if model.chosen.contains(where: { $0.kind == .review }) {
                    Text("Não dá para desfazer. A seleção inclui itens que podem ter dados seus.").foregroundStyle(.red)
                } else {
                    Text("Não dá para desfazer.")
                }
            }
        case .cleaning: Text("Parar mantém o que ainda não foi apagado.")
        case .done where model.trashed > 0:
            Text("\(Format.disk(model.trashed)) na Lixeira. Esvazie-a para liberar o espaço.")
        case .done: Text("Se o espaço livre não subir na hora, é o macOS terminando de liberar.")
        }
    }
}

private struct CleanupRow: View {
    let item: CleanupItem
    let model: CleanupModel

    var body: some View {
        HStack(spacing: 12) {
            status.frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if let reveal = item.reveal {
                Button("Mostrar") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: reveal)]) }
                    .buttonStyle(.link).font(.caption)
            }
            if item.blocked == nil {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(item.kind.title).font(.caption).foregroundStyle(.secondary)
            } else {
                Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary)
            }
            Text(item.bytes.map(Format.disk) ?? "—").monospacedDigit()
                .strikethrough(isCleaned).frame(width: 70, alignment: .trailing)
        }
        .padding(8)
        .background(.primary.opacity(model.current?.id == item.id ? 0.08 : 0), in: .rect(cornerRadius: 10))
        .contentShape(.rect)
        .opacity(item.blocked != nil || isCleaned ? 0.55 : 1)
        // Um toque na linha, e não um Button, para o "Mostrar" dentro dela continuar clicável.
        .onTapGesture { model.toggle(item) }
        // Fora da escolha, um clique não faz nada; o círculo não pode parecer clicável.
        .allowsHitTesting(model.phase == .picking)
        .help(help)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(model.selected.contains(item.id) ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.toggle(item) }
    }

    private var help: String {
        switch item.action {
        case .uninstall(let app, let data): ([app] + data).map { ($0 as NSString).abbreviatingWithTildeInPath }.joined(separator: "\n")
        case .remove(let paths) where paths.count > 1: paths.map { ($0 as NSString).abbreviatingWithTildeInPath }.joined(separator: "\n")
        default: item.id.hasPrefix("/") ? item.id : item.detail
        }
    }

    private var isCleaned: Bool {
        switch model.outcomes[item.id] {
        case .cleaned, .trashed, .split: true
        default: false
        }
    }

    private var detail: String {
        switch model.outcomes[item.id] {
        case .skipped(let reason): reason
        case .partial: String(localized: "Uma parte não pôde ser apagada")
        default: item.blocked ?? item.detail
        }
    }

    private var color: Color {
        switch item.kind {
        case .rebuilds: Resource.ram.color
        case .downloads: .orange
        case .review: Color(nsColor: Resource.alertColor)
        }
    }

    @ViewBuilder private var status: some View {
        if model.current?.id == item.id {
            ProgressView().controlSize(.small)
        } else if let outcome = model.outcomes[item.id] {
            switch outcome {
            case .cleaned, .split: Image(systemName: "checkmark").foregroundStyle(.green).fontWeight(.bold)
            case .trashed: Image(systemName: "trash").foregroundStyle(.secondary)
            case .skipped, .partial: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        } else if item.blocked == nil {
            Image(systemName: model.selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(model.selected.contains(item.id) ? AnyShapeStyle(.blue) : AnyShapeStyle(.secondary))
                .font(.system(size: 16))
                .opacity(model.phase == .scanning ? 0.3 : 1)
        }
    }
}

private struct PulseLine: View {
    let progress: Double

    var body: some View {
        ZStack {
            PulseShape().stroke(.primary.opacity(0.1), style: style)
            PulseShape().trim(from: 0, to: progress)
                .stroke(LinearGradient(stops: [
                    .init(color: Resource.cpu.color, location: 0.15), .init(color: Resource.ram.color, location: 0.48),
                    .init(color: .yellow, location: 0.7), .init(color: Color(nsColor: Resource.alertColor), location: 0.95),
                ], startPoint: .leading, endPoint: .trailing), style: style)
                .animation(.smooth(duration: 0.5), value: progress)
        }
        .padding(.vertical, 6)
        .accessibilityHidden(true)
    }

    private var style: StrokeStyle { StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round) }
}

private struct PulseShape: Shape {
    func path(in rect: CGRect) -> Path {
        let points: [(Double, Double)] = [(0, 0.55), (0.36, 0.55), (0.41, 0.24), (0.47, 1), (0.53, 0), (0.58, 0.55), (1, 0.55)]
        return Path { path in
            path.addLines(points.map { CGPoint(x: rect.minX + rect.width * $0.0, y: rect.minY + rect.height * $0.1) })
        }
    }
}

private struct DiskBar: View {
    let disk: DiskUsage
    let gain: Int64

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { proxy in
                let share = disk.total == 0 ? 0 : min(disk.fraction, Double(gain) / Double(disk.total))
                HStack(spacing: 0) {
                    Rectangle().fill(.primary.opacity(0.4)).frame(width: proxy.size.width * (disk.fraction - share))
                    Rectangle().fill(Resource.ram.color).frame(width: proxy.size.width * share)
                    Rectangle().fill(.primary.opacity(0.1))
                }
            }
            .frame(height: 10).clipShape(.capsule)
            HStack {
                Text("\(Format.disk(disk.used)) usados")
                Spacer()
                Text(gain > 0 ? "Ficaria com \(Format.disk(disk.free + gain)) livres" : "\(Format.disk(disk.free)) livres")
            }
            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }
}
