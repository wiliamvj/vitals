import SwiftUI

struct GlassTabs: View {
    @Binding var selection: Resource
    @State private var dragX: CGFloat?
    @State private var isLifted = false
    @State private var settle: Task<Void, Never>?

    private let tabs = Resource.allCases
    private let height: CGFloat = 32
    private let inset: CGFloat = 3

    var body: some View {
        GeometryReader { proxy in
            let width = (proxy.size.width - inset * 2) / CGFloat(tabs.count)
            let x = dragX ?? CGFloat(index(of: selection)) * width
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    ForEach(tabs) { tab in
                        Text(tab.title)
                            .fontWeight(selection == tab ? .semibold : .regular)
                            .frame(width: width, height: height)
                    }
                }
                // Sempre atrás do texto: por cima, o vidro esconde o nome da aba durante o arraste.
                Color.clear
                    .frame(width: width, height: height)
                    .glassEffect(.clear.tint(tabs[nearest(x, width)].color.opacity(isLifted ? 0.25 : 0.45)).interactive(),
                                 in: .capsule)
                    .scaleEffect(x: isLifted ? 1.12 : 1, y: isLifted ? 1.22 : 1)
                    .offset(x: x)
                    .zIndex(-1)
                    .allowsHitTesting(false)
            }
            .padding(inset)
            .contentShape(.capsule)
            .gesture(drag(width: width))
        }
        .frame(height: height + inset * 2)
        // O trilho não é vidro: vidro sobre vidro não refrata e apagaria o efeito da gota.
        .background(.primary.opacity(0.08), in: .capsule)
        .focusable(interactions: .activate)
        .onMoveCommand { direction in
            if direction == .left { select(index(of: selection) - 1) }
            if direction == .right { select(index(of: selection) + 1) }
        }
        .accessibilityRepresentation {
            Picker("Recurso", selection: $selection) {
                ForEach(tabs) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
        }
    }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard abs(value.translation.width) > 3 || dragX != nil else { return }
                settle?.cancel()
                let limit = width * CGFloat(tabs.count - 1)
                withAnimation(.interactiveSpring(response: 0.25, dampingFraction: 0.75)) {
                    isLifted = true
                    dragX = min(limit, max(0, value.location.x - inset - width / 2))
                }
            }
            .onEnded { value in
                select(dragX.map { nearest($0, width) } ?? Int((value.location.x - inset) / width))
            }
    }

    private func select(_ index: Int) {
        let target = tabs[min(tabs.count - 1, max(0, index))]
        settle?.cancel()
        withAnimation(.spring(response: 0.38, dampingFraction: 0.68)) {
            isLifted = dragX != nil || target != selection
            dragX = nil
            selection = target
        }
        settle = Task {
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { isLifted = false }
        }
    }

    private func index(of resource: Resource) -> Int { tabs.firstIndex(of: resource) ?? 0 }

    private func nearest(_ x: CGFloat, _ width: CGFloat) -> Int {
        guard width > 0 else { return 0 }
        return min(tabs.count - 1, max(0, Int((x / width).rounded())))
    }
}

struct CleanupSection: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Liberar espaço")
                Text("Caches, node_modules, Docker e mais").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Analisar") {
                NSApp.activate()
                openWindow(id: "cleanup")
            }
            .buttonStyle(.glass)
        }
        .padding(12)
        .background(.primary.opacity(0.07), in: .rect(cornerRadius: 14))
        .padding(.vertical, 4)
    }
}

struct RingView: View {
    let fraction: Double
    let color: Color

    var body: some View {
        ZStack {
            Circle().stroke(.primary.opacity(0.12), lineWidth: 11)
            Circle().trim(from: 0, to: fraction)
                .stroke(color, style: StrokeStyle(lineWidth: 11, lineCap: .butt))
                .rotationEffect(.degrees(-90))
        }
        .padding(5.5)
        .accessibilityHidden(true)
    }
}

struct UsageRow<Trailing: View>: View {
    let icon: NSImage
    let name: String
    let value: String
    let fraction: Double
    let color: Color
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: icon).resizable().frame(width: 26, height: 26).accessibilityHidden(true)
            VStack(spacing: 5) {
                HStack {
                    Text(name).lineLimit(1).truncationMode(.middle).help(name)
                    Spacer(minLength: 8)
                    Text(value).monospacedDigit().fixedSize()
                }
                Capsule().fill(.primary.opacity(0.12)).frame(height: 4)
                    .overlay(alignment: .leading) {
                        GeometryReader { proxy in
                            Capsule().fill(color).frame(width: proxy.size.width * min(1, max(0, fraction)))
                        }
                    }
            }
            trailing
        }
        .padding(.vertical, 5)
    }
}

struct RowButton: View {
    let symbol: String
    let help: LocalizedStringKey
    var hoverColor: Color?
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                .frame(width: 24, height: 24)
                .foregroundStyle(isHovered && hoverColor != nil ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(isHovered && isEnabled ? hoverColor : nil).interactive(isEnabled), in: .circle)
        .onHover { isHovered = $0 && isEnabled }
        .help(help)
        .accessibilityLabel(help)
    }
}

struct KillButton: View {
    let item: ProcessItem
    let action: () -> Void

    var body: some View {
        if item.isLocked {
            RowButton(symbol: "lock.fill", help: "\(item.name) é do sistema e não pode ser encerrado", action: {})
                .disabled(true)
        } else {
            RowButton(symbol: "xmark", help: "Encerrar \(item.name)", hoverColor: .red, action: action)
        }
    }
}

struct KillPanel: View {
    let monitor: Monitor
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message).fixedSize(horizontal: false, vertical: true)
            if monitor.phase == .waiting {
                ProgressView().controlSize(.small)
            } else {
                HStack {
                    Spacer()
                    Button(monitor.phase == .failed ? "Fechar" : "Cancelar") { monitor.cancelKill() }.buttonStyle(.glass)
                    if monitor.phase == .confirm {
                        Button("Encerrar") { monitor.confirmKill() }.buttonStyle(.glassProminent).tint(.red)
                    } else if monitor.phase == .force {
                        Button("Forçar encerramento") { monitor.forceKill() }.buttonStyle(.glassProminent).tint(.red)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.07), in: .rect(cornerRadius: 14))
    }

    private var message: String {
        switch monitor.phase {
        case .confirm: String(localized: "Encerrar \(name)? Alterações não salvas podem ser perdidas.")
        case .waiting: String(localized: "Encerrando \(name)…")
        case .force: String(localized: "\(name) ainda está aberto. Ele pode estar esperando você salvar algo.")
        case .failed: String(localized: "Não foi possível encerrar \(name).")
        }
    }
}

struct LoadingRow: View {
    let text: LocalizedStringKey
    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
    }
}

struct SettingToggle: View {
    let title: LocalizedStringKey
    @Binding var isOn: Bool
    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.mini)
        }
    }
}

/// onAppear não é confiável no MenuBarExtra: a janela é reaproveitada entre aberturas.
struct VisibilityReader: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> ObserverView { ObserverView(onChange: onChange) }
    func updateNSView(_ view: ObserverView, context: Context) {}

    final class ObserverView: NSView {
        private let onChange: (Bool) -> Void
        init(onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            NotificationCenter.default.removeObserver(self)
            guard let window else { return onChange(false) }
            NotificationCenter.default.addObserver(self, selector: #selector(report),
                                                   name: NSWindow.didChangeOcclusionStateNotification, object: window)
            report()
        }
        @objc private func report() { onChange(window?.occlusionState.contains(.visible) == true) }
    }
}

enum Format {
    static func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }

    // RAM em base 1024 e disco em base 1000, como o macOS mostra.
    static func memory(_ bytes: UInt64) -> String { scaled(Double(bytes), base: 1024) }
    static func disk(_ bytes: Int64) -> String { scaled(Double(bytes), base: 1000) }

    static func rate(_ bytesPerSecond: Double) -> String { number(bytesPerSecond / 1_000_000, digits: 1) }

    static func ago(_ date: Date?) -> String {
        guard let date, Date().timeIntervalSince(date) >= 60 else { return String(localized: "agora") }
        return date.formatted(.relative(presentation: .numeric))
    }

    private static func scaled(_ bytes: Double, base: Double) -> String {
        let giga = bytes / pow(base, 3)
        if giga >= 1000 { return number(giga / base, digits: 1) + " TB" }
        if giga >= 1 { return number(giga, digits: giga >= 100 ? 0 : 1) + " GB" }
        return number(bytes / pow(base, 2), digits: 0) + " MB"
    }

    private static func number(_ value: Double, digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)))
    }
}

@MainActor
enum FileIcon {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(_ path: String) -> NSImage {
        if let cached = cache.object(forKey: path as NSString) { return cached }
        let icon = NSWorkspace.shared.icon(forFile: path)
        cache.setObject(icon, forKey: path as NSString)
        return icon
    }
}
