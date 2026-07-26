// Renders the Pacer app icon in the "Carbide" language: white stadium oval
// on carbon black, steel inner lane, white runner dot at the start line,
// mil-spec corner brackets. Run: swift scripts/make_icon.swift
import AppKit

let sizes = [16, 32, 64, 128, 256, 512, 1024]
let iconset = "Resources/AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)

func draw(_ px: Int) -> NSImage {
    let s = CGFloat(px)
    let img = NSImage(size: NSSize(width: s, height: s))
    img.lockFocus()
    guard let ctx = NSGraphicsContext.current?.cgContext else { img.unlockFocus(); return img }

    let carbon = NSColor(calibratedRed: 0.043, green: 0.043, blue: 0.047, alpha: 1)  // #0B0B0C
    let panel  = NSColor(calibratedRed: 0.071, green: 0.071, blue: 0.078, alpha: 1)  // #121214
    let white  = NSColor(calibratedRed: 0.949, green: 0.949, blue: 0.957, alpha: 1)  // #F2F2F4
    let steel  = NSColor(calibratedRed: 0.545, green: 0.545, blue: 0.573, alpha: 1)  // #8B8B92

    // Rounded-square carbon background with a faint top sheen
    let bgRect = CGRect(x: 0, y: 0, width: s, height: s)
    let bg = NSBezierPath(roundedRect: bgRect, xRadius: s * 0.22, yRadius: s * 0.22)
    carbon.setFill()
    bg.fill()
    NSGradient(colors: [NSColor(white: 1, alpha: 0.05), NSColor(white: 1, alpha: 0)])?
        .draw(in: bg, angle: -90)

    // Faint machined grid (skip at tiny sizes where it would just be noise)
    if px >= 64 {
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: bgRect, cornerWidth: s * 0.22, cornerHeight: s * 0.22, transform: nil))
        ctx.clip()
        ctx.setStrokeColor(NSColor(white: 1, alpha: 0.035).cgColor)
        ctx.setLineWidth(max(0.5, s * 0.002))
        let step = s / 7
        for i in 1..<7 {
            let t = CGFloat(i) * step
            ctx.move(to: CGPoint(x: t, y: 0)); ctx.addLine(to: CGPoint(x: t, y: s))
            ctx.move(to: CGPoint(x: 0, y: t)); ctx.addLine(to: CGPoint(x: s, y: t))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    func stadium(_ rect: CGRect) -> CGPath {
        CGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil)
    }

    // Track body — the one white accent, a filled stadium ring
    let outer = CGRect(x: s * 0.15, y: s * 0.31, width: s * 0.70, height: s * 0.38)
    let inner = outer.insetBy(dx: s * 0.105, dy: s * 0.105)
    ctx.saveGState()
    ctx.addPath(stadium(outer))
    ctx.addPath(stadium(inner))
    ctx.setFillColor(white.cgColor)
    ctx.fillPath(using: .evenOdd)
    ctx.restoreGState()

    // Single steel lane line inside the ring
    ctx.setStrokeColor(steel.withAlphaComponent(0.7).cgColor)
    ctx.setLineWidth(max(1, s * 0.010))
    let laneRect = CGRect(
        x: (outer.minX + inner.minX) / 2,
        y: (outer.minY + inner.minY) / 2,
        width: (outer.width + inner.width) / 2,
        height: (outer.height + inner.height) / 2)
    ctx.addPath(stadium(laneRect))
    ctx.strokePath()

    // Infield panel
    ctx.addPath(stadium(inner.insetBy(dx: max(1, s * 0.01), dy: max(1, s * 0.01))))
    ctx.setFillColor(panel.cgColor)
    ctx.fillPath()

    // Runner dot at the start line — carbon on white so it cuts the ring
    let dotR = s * 0.042
    let dot = CGRect(x: s / 2 - dotR, y: outer.minY + (outer.height - inner.height) / 4 - dotR,
                     width: dotR * 2, height: dotR * 2)
    ctx.setFillColor(carbon.cgColor)
    ctx.fillEllipse(in: dot)

    // Mil-spec corner brackets (drop at tiny sizes)
    if px >= 64 {
        ctx.setStrokeColor(NSColor(white: 1, alpha: 0.4).cgColor)
        ctx.setLineWidth(max(1, s * 0.012))
        let m = s * 0.14      // inset from the icon edge
        let l = s * 0.055     // arm length
        let pts: [[CGPoint]] = [
            [.init(x: m, y: m + l), .init(x: m, y: m), .init(x: m + l, y: m)],
            [.init(x: s - m - l, y: m), .init(x: s - m, y: m), .init(x: s - m, y: m + l)],
            [.init(x: s - m, y: s - m - l), .init(x: s - m, y: s - m), .init(x: s - m - l, y: s - m)],
            [.init(x: m + l, y: s - m), .init(x: m, y: s - m), .init(x: m, y: s - m - l)],
        ]
        for corner in pts {
            ctx.move(to: corner[0]); ctx.addLine(to: corner[1]); ctx.addLine(to: corner[2])
        }
        ctx.strokePath()
    }

    img.unlockFocus()
    return img
}

for px in sizes {
    for scale in [1, 2] {
        let real = px * scale
        if real > 1024 { continue }
        let img = draw(real)
        guard let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { continue }
        let name = scale == 1 ? "icon_\(px)x\(px).png" : "icon_\(px)x\(px)@2x.png"
        try? png.write(to: URL(fileURLWithPath: "\(iconset)/\(name)"))
    }
}
print("iconset written")
