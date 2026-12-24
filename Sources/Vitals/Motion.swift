import SwiftUI

// Animadas pelo SwiftUI, a gota e o anel recalculavam a janela a cada quadro, e cada troca de aba custava dez vezes
// mais. Com Core Animation o app só descreve o movimento, e o sistema desenha os quadros.

struct GlassDrop: NSViewRepresentable {
    let x: CGFloat
    let size: CGSize
    let color: NSColor
    let isDragging: Bool

    func makeNSView(context: Context) -> DropView { DropView() }
    func updateNSView(_ view: DropView, context: Context) {
        view.move(to: x, size: size, color: color, isDragging: isDragging)
    }
}

final class DropView: NSView {
    private let holder = NSView()
    private let glass = NSGlassEffectView()
    private let tint = NSView()
    private var x: CGFloat?
    private var isDragging = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        holder.wantsLayer = true
        holder.clipsToBounds = false
        glass.style = .clear
        glass.autoresizingMask = [.width, .height]
        tint.wantsLayer = true
        tint.autoresizingMask = [.width, .height]
        holder.addSubview(tint)
        holder.addSubview(glass)
        addSubview(holder)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func move(to newX: CGFloat, size: CGSize, color: NSColor, isDragging: Bool) {
        guard size.width > 0, let layer = holder.layer, let tintLayer = tint.layer else { return }
        let isFirst = x == nil, isMoving = x != newX, wasDragging = self.isDragging
        let oldPosition = layer.presentation()?.position ?? layer.position
        let oldTransform = layer.presentation()?.transform ?? layer.transform
        let oldColor = tintLayer.presentation()?.backgroundColor ?? tintLayer.backgroundColor
        x = newX
        self.isDragging = isDragging

        holder.frame = NSRect(origin: NSPoint(x: newX, y: 0), size: size)
        glass.cornerRadius = size.height / 2
        tintLayer.cornerRadius = size.height / 2
        let newColor = color.withAlphaComponent(isDragging ? 0.4 : 0.65).cgColor
        tintLayer.backgroundColor = newColor
        let lifted = Self.lift(size)
        layer.transform = isDragging ? lifted : CATransform3DIdentity

        guard !isFirst, isMoving || isDragging != wasDragging,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let slide = CASpringAnimation(perceptualDuration: isDragging ? 0.2 : 0.38, bounce: isDragging ? 0.15 : 0.3)
        slide.keyPath = "position"
        slide.fromValue = NSValue(point: oldPosition)
        layer.add(slide, forKey: "slide")

        let fade = CABasicAnimation(keyPath: "backgroundColor")
        fade.fromValue = oldColor
        fade.duration = 0.3
        tintLayer.add(fade, forKey: "fade")

        if isDragging {
            guard !wasDragging else { return }
            let rise = CASpringAnimation(perceptualDuration: 0.25, bounce: 0.25)
            rise.keyPath = "transform"
            rise.fromValue = NSValue(caTransform3D: oldTransform)
            layer.add(rise, forKey: "lift")
        } else {
            let pulse = CAKeyframeAnimation(keyPath: "transform")
            pulse.values = [oldTransform, lifted, CATransform3DIdentity].map { NSValue(caTransform3D: $0) }
            pulse.keyTimes = [0, 0.35, 1]
            pulse.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
            pulse.duration = 0.5
            layer.add(pulse, forKey: "lift")
        }
    }

    /// O AppKit ancora a camada no canto; a translação faz a gota crescer a partir do centro.
    private static func lift(_ size: CGSize) -> CATransform3D {
        let scale = CGSize(width: 1.12, height: 1.22)
        return CATransform3DScale(CATransform3DMakeTranslation(size.width * (1 - scale.width) / 2,
                                                               size.height * (1 - scale.height) / 2, 0),
                                  scale.width, scale.height, 1)
    }
}

struct RingArc: NSViewRepresentable {
    let fraction: Double
    let color: NSColor
    let lineWidth: CGFloat
    /// O arco só desliza quando isto muda; uma leitura nova aparece direto.
    let resource: Resource

    func makeNSView(context: Context) -> ArcView { ArcView() }
    func updateNSView(_ view: ArcView, context: Context) { view.show(self) }
}

final class ArcView: NSView {
    private let arc = CAShapeLayer()
    private var resource: Resource?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        arc.fillColor = nil
        layer?.addSublayer(arc)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        arc.frame = bounds
        let path = CGMutablePath()
        path.addArc(center: CGPoint(x: bounds.midX, y: bounds.midY), radius: min(bounds.width, bounds.height) / 2,
                    startAngle: .pi / 2, endAngle: -.pi * 1.5, clockwise: true)
        arc.path = path
        CATransaction.commit()
    }

    func show(_ ring: RingArc) {
        let oldEnd = arc.presentation()?.strokeEnd ?? arc.strokeEnd
        let oldColor = arc.presentation()?.strokeColor ?? arc.strokeColor
        let isSwitching = resource != nil && resource != ring.resource
        resource = ring.resource
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        arc.lineWidth = ring.lineWidth
        arc.strokeEnd = ring.fraction
        arc.strokeColor = ring.color.cgColor
        CATransaction.commit()
        guard isSwitching, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        for (key, value) in [("strokeEnd", oldEnd as Any), ("strokeColor", oldColor as Any)] {
            let slide = CABasicAnimation(keyPath: key)
            slide.fromValue = value
            slide.duration = 0.35
            slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            arc.add(slide, forKey: key)
        }
    }
}
