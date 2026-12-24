import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let blue = NSColor(srgbRed: 0.23, green: 0.56, blue: 1.00, alpha: 1)
let green = NSColor(srgbRed: 0.16, green: 0.85, blue: 0.45, alpha: 1)
// Entre o verde e o vermelho, evita o marrom da mistura direta.
let amber = NSColor(srgbRed: 1.00, green: 0.78, blue: 0.25, alpha: 1)
let red = NSColor(srgbRed: 1.00, green: 0.30, blue: 0.33, alpha: 1)

let pulse = CGMutablePath()
pulse.addLines(between: [
    CGPoint(x: 212, y: 500), CGPoint(x: 352, y: 500), CGPoint(x: 432, y: 640), CGPoint(x: 532, y: 300),
    CGPoint(x: 628, y: 744), CGPoint(x: 700, y: 500), CGPoint(x: 812, y: 500),
])

for (points, scale) in [16, 32, 128, 256, 512].flatMap({ [($0, 1), ($0, 2)] }) {
    let pixels = points * scale
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let transform = NSAffineTransform()
    transform.scale(by: CGFloat(pixels) / 1024)
    transform.concat()
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: NSColor(srgbRed: 0.05, green: 0.06, blue: 0.11, alpha: 1),
               ending: NSColor(srgbRed: 0.17, green: 0.19, blue: 0.29, alpha: 1))!.draw(in: tile, angle: 90)
    let context = NSGraphicsContext.current!.cgContext
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: [blue.cgColor, green.cgColor, amber.cgColor, red.cgColor] as CFArray,
                              locations: [0.15, 0.48, 0.7, 0.9])!
    // Linha mais grossa nos tamanhos pequenos, para não sumir.
    let width: CGFloat = points >= 128 ? 66 : 84
    context.addPath(pulse.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1))
    context.clip()
    context.drawLinearGradient(gradient, start: CGPoint(x: 212, y: 0), end: CGPoint(x: 812, y: 0),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    NSGraphicsContext.restoreGraphicsState()
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name))
}
