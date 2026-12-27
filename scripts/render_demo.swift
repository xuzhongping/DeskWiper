import Foundation
import AppKit
import CoreGraphics

// Renders a 9-second, 60fps, 1280x800 studio-quality product demo animation for DeskWiper
// and streams raw RGBA frames directly to stdout for ffmpeg encoding.

let W = 1280
let H = 800
let FPS = 60
let DURATION: Double = 9.0
let TOTAL_FRAMES = Int(DURATION * Double(FPS))

struct DemoIcon {
    let name: String
    let badgeColor: NSColor
    let glyph: String
    var x: CGFloat
    var y: CGFloat
    var tx: CGFloat?
    var ty: CGFloat?
    let radius: CGFloat = 28
}

struct DemoDirt {
    let kind: Int // 0=mud, 1=leaf, 2=dust, 3=birdDrop
    let x: CGFloat
    let y: CGFloat
    let r: CGFloat
    let rot: CGFloat
    let appearTime: Double
    var wiped: Bool = false
}

struct DemoSpray {
    var x: CGFloat
    var y: CGFloat
    var vx: CGFloat
    var vy: CGFloat
    var life: CGFloat
    var size: CGFloat
}

struct DemoDrop {
    var x: CGFloat
    var y: CGFloat
    var r: CGFloat
    var alpha: CGFloat
}

struct ArmGeom {
    let pivot: CGPoint
    let angle: CGFloat
    let len: CGFloat
    let bStartRatio: CGFloat = 0.22
    let bEndRatio: CGFloat = 1.0
    let pushDir: CGFloat = -1
    let bendSign: CGFloat = 1
}

// Deterministic RNG so every render is crisp and reproducible
var rngState: UInt64 = 0x20261227DE5C419E
func randUnit() -> CGFloat {
    rngState = rngState &* 6364136223846793005 &+ 1442695040888963407
    return CGFloat((rngState >> 33) & 0xFFFF) / 65535.0
}

// Initial messy desktop icons (casual & fun personal files, no corporate/work files)
let sampleDefs: [(String, NSColor, String)] = [
    ("手绘插画.png", NSColor(calibratedRed: 0.96, green: 0.45, blue: 0.71, alpha: 1), "🖼"),
    ("猫猫照片", NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 1), "📁"),
    ("星际壁纸.heic", NSColor(calibratedRed: 0.65, green: 0.55, blue: 0.98, alpha: 1), "🌌"),
    ("周末露营.mp4", NSColor(calibratedRed: 0.98, green: 0.57, blue: 0.24, alpha: 1), "▶"),
    ("DeskWiper.dmg", NSColor(calibratedRed: 0.58, green: 0.64, blue: 0.72, alpha: 1), "💿"),
    ("吉他弹唱.m4a", NSColor(calibratedRed: 0.97, green: 0.44, blue: 0.44, alpha: 1), "♪"),
    ("旅行相册", NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 1), "📁"),
    ("游戏录像.mov", NSColor(calibratedRed: 0.75, green: 0.52, blue: 0.99, alpha: 1), "🎮"),
    ("美食清单.md", NSColor(calibratedRed: 0.98, green: 0.80, blue: 0.08, alpha: 1), "🍜"),
    ("像素小人.svg", NSColor(calibratedRed: 0.18, green: 0.83, blue: 0.75, alpha: 1), "✦"),
    ("书单笔记.txt", NSColor(calibratedRed: 0.29, green: 0.87, blue: 0.50, alpha: 1), "📖"),
    ("壁纸收藏", NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 1), "📁"),
    ("歌单精选.mp3", NSColor(calibratedRed: 0.98, green: 0.44, blue: 0.52, alpha: 1), "🎵"),
    ("小玩具.swift", NSColor(calibratedRed: 0.98, green: 0.45, blue: 0.09, alpha: 1), "⚡")
]

let scatterPositions: [(CGFloat, CGFloat)] = [
    (420, 175), (610, 130), (835, 195), (1055, 145), (1185, 110),
    (520, 310), (745, 290), (960, 330), (1140, 265), (1185, 385),
    (460, 470), (680, 445), (890, 490), (1080, 460)
]

var icons: [DemoIcon] = zip(sampleDefs, scatterPositions).map { def, pos in
    DemoIcon(name: def.0, badgeColor: def.1, glyph: def.2, x: pos.0, y: pos.1, tx: nil, ty: nil)
}

// Random dirt spots appearing during Scene 1 (all strictly inside wiper blade sweep arc)
var dirts: [DemoDirt] = [
    DemoDirt(kind: 1, x: 560, y: 245, r: 26, rot: 0.45, appearTime: 0.30),
    DemoDirt(kind: 0, x: 785, y: 365, r: 28, rot: 1.1, appearTime: 0.60),
    DemoDirt(kind: 2, x: 640, y: 350, r: 42, rot: 0.2, appearTime: 0.85),
    DemoDirt(kind: 3, x: 955, y: 255, r: 25, rot: -0.08, appearTime: 1.10),
    DemoDirt(kind: 1, x: 710, y: 505, r: 24, rot: -0.7, appearTime: 1.30),
    DemoDirt(kind: 0, x: 1055, y: 395, r: 26, rot: 2.2, appearTime: 1.50)
]

var sprays: [DemoSpray] = []
var drops: [DemoDrop] = []
var spraySpawned = false
var alignedTriggered = false

let cs = CGColorSpaceCreateDeviceRGB()

// Pre-render gorgeous macOS-style desktop wallpaper once
func makeWallpaperImage() -> CGImage {
    let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(H))
    ctx.scaleBy(x: 1, y: -1)

    // Deep twilight blue-indigo radial gradient
    let bgGrad = CGGradient(colorsSpace: cs, colors: [
        NSColor(calibratedRed: 0.11, green: 0.31, blue: 0.82, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.17, green: 0.16, blue: 0.48, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.06, green: 0.09, blue: 0.18, alpha: 1).cgColor
    ] as CFArray, locations: [0, 0.52, 1.0])!
    ctx.drawRadialGradient(bgGrad, startCenter: CGPoint(x: 240, y: 150), startRadius: 0,
                           endCenter: CGPoint(x: 640, y: 450), endRadius: 960, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

    // Soft Sonoma-like flowing light waves
    let wave1 = CGMutablePath()
    wave1.move(to: CGPoint(x: 0, y: 510))
    wave1.addCurve(to: CGPoint(x: 840, y: 430), control1: CGPoint(x: 260, y: 340), control2: CGPoint(x: 520, y: 620))
    wave1.addCurve(to: CGPoint(x: 1280, y: 320), control1: CGPoint(x: 1040, y: 320), control2: CGPoint(x: 1160, y: 360))
    wave1.addLine(to: CGPoint(x: 1280, y: 800))
    wave1.addLine(to: CGPoint(x: 0, y: 800))
    wave1.closeSubpath()

    ctx.saveGState()
    ctx.addPath(wave1)
    ctx.clip()
    let wGrad1 = CGGradient(colorsSpace: cs, colors: [
        NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 0.38).cgColor,
        NSColor(calibratedRed: 0.50, green: 0.45, blue: 0.98, alpha: 0.22).cgColor,
        NSColor(calibratedRed: 0.10, green: 0.12, blue: 0.28, alpha: 0.05).cgColor
    ] as CFArray, locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(wGrad1, start: CGPoint(x: 0, y: 320), end: CGPoint(x: 1280, y: 800), options: [])
    ctx.restoreGState()

    let wave2 = CGMutablePath()
    wave2.move(to: CGPoint(x: 0, y: 650))
    wave2.addCurve(to: CGPoint(x: 1000, y: 530), control1: CGPoint(x: 340, y: 500), control2: CGPoint(x: 680, y: 710))
    wave2.addLine(to: CGPoint(x: 1280, y: 460))
    wave2.addLine(to: CGPoint(x: 1280, y: 800))
    wave2.addLine(to: CGPoint(x: 0, y: 800))
    wave2.closeSubpath()

    ctx.saveGState()
    ctx.addPath(wave2)
    ctx.clip()
    let wGrad2 = CGGradient(colorsSpace: cs, colors: [
        NSColor(calibratedRed: 0.18, green: 0.83, blue: 0.75, alpha: 0.28).cgColor,
        NSColor(calibratedRed: 0.38, green: 0.40, blue: 0.94, alpha: 0.08).cgColor
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(wGrad2, start: CGPoint(x: 1280, y: 460), end: CGPoint(x: 0, y: 800), options: [])
    ctx.restoreGState()

    return ctx.makeImage()!
}

let wallpaperCG = makeWallpaperImage()

// Helper: draw text cleanly in flipped CGContext using NSGraphicsContext
func drawText(_ text: String, at point: CGPoint, font: NSFont, color: NSColor, centered: Bool = false) {
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color
    ]
    let str = NSAttributedString(string: text, attributes: attrs)
    let sz = str.size()
    let x = centered ? point.x - sz.width * 0.5 : point.x
    let y = centered ? point.y - sz.height * 0.5 : point.y
    str.draw(at: NSPoint(x: x, y: y))
}

func computeArms(sweepT: CGFloat, emerge: CGFloat) -> [ArmGeom] {
    let s = 0.5 - 0.5 * cos(sweepT * .pi)
    let ease = s * s * (3.0 - 2.0 * s) * 0.35 + s * 0.65
    let emergeEase = 1.0 - pow(1.0 - emerge, 3.0)
    let baseY = (CGFloat(H) + 46) - emergeEase * 56
    let armLen: CGFloat = 650
    let startA: CGFloat = -0.04
    let endA: CGFloat = -.pi * 0.86
    let a = startA + ease * (endA - startA)
    return [
        ArmGeom(pivot: CGPoint(x: CGFloat(W) * 0.23, y: baseY), angle: a, len: armLen * 0.95),
        ArmGeom(pivot: CGPoint(x: CGFloat(W) * 0.57, y: baseY), angle: a, len: armLen * 0.96)
    ]
}

func closestPointOnBlade(px: CGFloat, py: CGFloat, arm: ArmGeom) -> CGPoint {
    let x1 = arm.pivot.x + cos(arm.angle) * (arm.len * arm.bStartRatio)
    let y1 = arm.pivot.y + sin(arm.angle) * (arm.len * arm.bStartRatio)
    let x2 = arm.pivot.x + cos(arm.angle) * (arm.len * arm.bEndRatio)
    let y2 = arm.pivot.y + sin(arm.angle) * (arm.len * arm.bEndRatio)
    let dx = x2 - x1, dy = y2 - y1
    let lenSq = dx * dx + dy * dy
    guard lenSq > 0.001 else { return CGPoint(x: x1, y: y1) }
    let t = max(0, min(1, ((px - x1) * dx + (py - y1) * dy) / lenSq))
    return CGPoint(x: x1 + t * dx, y: y1 + t * dy)
}

func drawRealisticWiper(ctx: CGContext, arm: ArmGeom, alpha: CGFloat) {
    let L = arm.len
    let bStart = L * arm.bStartRatio
    let bEnd = L * arm.bEndRatio
    let bMid = (bStart + bEnd) * 0.5
    let bLen = bEnd - bStart
    let s = arm.bendSign

    ctx.saveGState()
    ctx.setAlpha(alpha)
    ctx.translateBy(x: arm.pivot.x, y: arm.pivot.y)
    ctx.rotate(by: arm.angle)

    // Cast shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 7 * s), blur: 10, color: NSColor(calibratedWhite: 0, alpha: 0.48).cgColor)
    ctx.setStrokeColor(NSColor(calibratedWhite: 0.05, alpha: 0.85).cgColor)
    ctx.setLineWidth(9)
    ctx.setLineCap(.round)
    ctx.move(to: .zero)
    ctx.addLine(to: CGPoint(x: bMid, y: -9 * s))
    ctx.strokePath()
    ctx.restoreGState()

    // Graphite rubber squeegee lip
    ctx.setStrokeColor(NSColor(calibratedRed: 0.035, green: 0.05, blue: 0.08, alpha: 1).cgColor)
    ctx.setLineWidth(4.8)
    ctx.setLineCap(.round)
    ctx.move(to: CGPoint(x: bStart + 2, y: 2.5 * s))
    ctx.addQuadCurve(to: CGPoint(x: bEnd - 2, y: 2.5 * s), control: CGPoint(x: bMid, y: -0.6 * s))
    ctx.strokePath()

    // Aero blade spine
    ctx.setStrokeColor(NSColor(calibratedRed: 0.11, green: 0.14, blue: 0.19, alpha: 1).cgColor)
    ctx.setLineWidth(8.0)
    ctx.setLineCap(.butt)
    ctx.move(to: CGPoint(x: bStart + 5, y: 0))
    ctx.addQuadCurve(to: CGPoint(x: bEnd - 5, y: 0), control: CGPoint(x: bMid, y: -3.8 * s))
    ctx.strokePath()

    ctx.setStrokeColor(NSColor(calibratedRed: 0.80, green: 0.84, blue: 0.90, alpha: 0.30).cgColor)
    ctx.setLineWidth(1.3)
    ctx.move(to: CGPoint(x: bStart + 12, y: -2.4 * s))
    ctx.addQuadCurve(to: CGPoint(x: bEnd - 12, y: -2.4 * s), control: CGPoint(x: bMid, y: -5.8 * s))
    ctx.strokePath()

    // End caps & pressure claws
    for ex in [bStart + 2, bEnd - 2] {
        let r = CGRect(x: ex - 5.5, y: -4.4, width: 11, height: 8.8)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 3, cornerHeight: 3, transform: nil))
        ctx.setFillColor(NSColor(calibratedRed: 0.09, green: 0.11, blue: 0.15, alpha: 1).cgColor)
        ctx.fillPath()
    }
    for f: CGFloat in [0.16, 0.34, 0.66, 0.84] {
        let cx = bStart + bLen * f
        let archY = -sin(f * .pi) * 3.5 * s
        let cr = CGRect(x: cx - 6, y: archY - 4.2, width: 12, height: 7.4)
        ctx.addPath(CGPath(roundedRect: cr, cornerWidth: 2, cornerHeight: 2, transform: nil))
        ctx.setFillColor(NSColor(calibratedRed: 0.15, green: 0.18, blue: 0.24, alpha: 1).cgColor)
        ctx.fillPath()
        ctx.setFillColor(NSColor(calibratedRed: 0.62, green: 0.68, blue: 0.76, alpha: 1).cgColor)
        ctx.fillEllipse(in: CGRect(x: cx - 1.3, y: archY - 0.8 * s - 1.3, width: 2.6, height: 2.6))
    }

    // Bridge arms
    ctx.setStrokeColor(NSColor(calibratedRed: 0.11, green: 0.13, blue: 0.17, alpha: 1).cgColor)
    ctx.setLineWidth(3.0)
    ctx.move(to: CGPoint(x: bStart + bLen * 0.16, y: -2.8 * s))
    ctx.addQuadCurve(to: CGPoint(x: bMid - 12, y: -6.8 * s), control: CGPoint(x: bStart + bLen * 0.33, y: -8.6 * s))
    ctx.move(to: CGPoint(x: bEnd - bLen * 0.16, y: -2.8 * s))
    ctx.addQuadCurve(to: CGPoint(x: bMid + 12, y: -6.8 * s), control: CGPoint(x: bEnd - bLen * 0.33, y: -8.6 * s))
    ctx.strokePath()

    // Stamped steel dogleg arm + tapered lower arm + hinge
    let hingeX = L * 0.19
    let bendX = L * 0.44
    let armOffset = -13 * s
    ctx.setStrokeColor(NSColor(calibratedRed: 0.08, green: 0.10, blue: 0.13, alpha: 1).cgColor)
    ctx.setLineWidth(6.0)
    ctx.setLineJoin(.round)
    ctx.setLineCap(.round)
    ctx.move(to: CGPoint(x: hingeX, y: -1.8 * s))
    ctx.addLine(to: CGPoint(x: bendX, y: armOffset))
    ctx.addLine(to: CGPoint(x: bMid - 8, y: armOffset * 0.55))
    ctx.addLine(to: CGPoint(x: bMid, y: -4.0 * s))
    ctx.strokePath()

    ctx.setStrokeColor(NSColor(calibratedRed: 0.88, green: 0.91, blue: 0.95, alpha: 0.32).cgColor)
    ctx.setLineWidth(1.2)
    ctx.move(to: CGPoint(x: hingeX + 2, y: -3.6 * s))
    ctx.addLine(to: CGPoint(x: bendX, y: armOffset - 1.8 * s))
    ctx.addLine(to: CGPoint(x: bMid - 9, y: armOffset * 0.55 - 1.8 * s))
    ctx.strokePath()

    let lp = CGMutablePath()
    lp.move(to: CGPoint(x: -5, y: -8.8))
    lp.addLine(to: CGPoint(x: hingeX + 5, y: -5.4))
    lp.addLine(to: CGPoint(x: hingeX + 5, y: 5.4))
    lp.addLine(to: CGPoint(x: -5, y: 8.8))
    lp.closeSubpath()
    ctx.addPath(lp)
    ctx.setFillColor(NSColor(calibratedRed: 0.13, green: 0.16, blue: 0.21, alpha: 1).cgColor)
    ctx.fillPath()

    ctx.addPath(CGPath(roundedRect: CGRect(x: hingeX - 6, y: -6.2, width: 13, height: 12.4), cornerWidth: 3, cornerHeight: 3, transform: nil))
    ctx.setFillColor(NSColor(calibratedRed: 0.16, green: 0.19, blue: 0.25, alpha: 1).cgColor)
    ctx.fillPath()
    ctx.setFillColor(NSColor(calibratedRed: 0.82, green: 0.86, blue: 0.92, alpha: 1).cgColor)
    ctx.fillEllipse(in: CGRect(x: hingeX - 1.5, y: -2.0, width: 4.0, height: 4.0))

    // Center J-hook clip
    ctx.addPath(CGPath(roundedRect: CGRect(x: bMid - 16, y: -9.0, width: 32, height: 11), cornerWidth: 3.5, cornerHeight: 3.5, transform: nil))
    ctx.setFillColor(NSColor(calibratedRed: 0.12, green: 0.15, blue: 0.20, alpha: 1).cgColor)
    ctx.fillPath()

    // Cowl pivot hub
    ctx.setFillColor(NSColor(calibratedRed: 0.04, green: 0.05, blue: 0.08, alpha: 1).cgColor)
    ctx.fillEllipse(in: CGRect(x: -15.5, y: -15.5, width: 31, height: 31))
    ctx.setFillColor(NSColor(calibratedRed: 0.15, green: 0.19, blue: 0.25, alpha: 1).cgColor)
    ctx.fillEllipse(in: CGRect(x: -12, y: -12, width: 24, height: 24))
    ctx.setFillColor(NSColor(calibratedRed: 0.06, green: 0.08, blue: 0.11, alpha: 1).cgColor)
    ctx.fillEllipse(in: CGRect(x: -5.5, y: -5.5, width: 11, height: 11))

    ctx.restoreGState()
}

func drawDirt(ctx: CGContext, d: DemoDirt, t: Double) {
    guard !d.wiped && t >= d.appearTime else { return }
    let pop = min(1.0, CGFloat((t - d.appearTime) / 0.22))
    let scale = 0.5 + 0.5 * (1.0 - pow(1.0 - pop, 3.0))

    ctx.saveGState()
    ctx.setAlpha(pop)
    ctx.translateBy(x: d.x, y: d.y)
    ctx.rotate(by: d.rot)
    ctx.scaleBy(x: scale, y: scale)
    let r = d.r

    switch d.kind {
    case 0: // mud
        ctx.setFillColor(NSColor(calibratedRed: 0.34, green: 0.23, blue: 0.13, alpha: 0.88).cgColor)
        ctx.fillEllipse(in: CGRect(x: -r * 0.45, y: -r * 0.4, width: r * 0.9, height: r * 0.8))
        ctx.fillEllipse(in: CGRect(x: r * 0.25, y: -r * 0.55, width: r * 0.48, height: r * 0.42))
        ctx.fillEllipse(in: CGRect(x: -r * 0.72, y: r * 0.15, width: r * 0.44, height: r * 0.38))
        ctx.fillEllipse(in: CGRect(x: r * 0.35, y: r * 0.35, width: r * 0.28, height: r * 0.28))
    case 1: // autumn leaf
        let lp = CGMutablePath()
        lp.move(to: CGPoint(x: -r * 0.85, y: 0))
        lp.addQuadCurve(to: CGPoint(x: r * 0.85, y: 0), control: CGPoint(x: 0, y: -r * 0.8))
        lp.addQuadCurve(to: CGPoint(x: -r * 0.85, y: 0), control: CGPoint(x: 0, y: r * 0.8))
        lp.closeSubpath()
        ctx.addPath(lp)
        ctx.setFillColor(NSColor(calibratedRed: 0.84, green: 0.44, blue: 0.14, alpha: 0.94).cgColor)
        ctx.fillPath()
        ctx.setStrokeColor(NSColor(calibratedRed: 0.45, green: 0.22, blue: 0.06, alpha: 0.85).cgColor)
        ctx.setLineWidth(1.5)
        ctx.move(to: CGPoint(x: -r * 1.0, y: 0))
        ctx.addLine(to: CGPoint(x: r * 0.7, y: 0))
        ctx.strokePath()
    case 2: // dust smudge
        if let grad = CGGradient(colorsSpace: cs, colors: [
            NSColor(calibratedRed: 0.78, green: 0.75, blue: 0.68, alpha: 0.44).cgColor,
            NSColor(calibratedRed: 0.74, green: 0.71, blue: 0.64, alpha: 0.0).cgColor
        ] as CFArray, locations: [0, 1]) {
            ctx.drawRadialGradient(grad, startCenter: .zero, startRadius: 2, endCenter: .zero, endRadius: r, options: [])
        }
        ctx.setStrokeColor(NSColor(calibratedRed: 0.86, green: 0.85, blue: 0.82, alpha: 0.36).cgColor)
        ctx.setLineWidth(1.4)
        ctx.strokeEllipse(in: CGRect(x: -r * 0.6, y: -r * 0.55, width: r * 1.2, height: r * 1.1))
    default: // comical bird drop
        ctx.setFillColor(NSColor(calibratedRed: 0.94, green: 0.95, blue: 0.92, alpha: 0.92).cgColor)
        ctx.fillEllipse(in: CGRect(x: -r * 0.55, y: -r * 0.45, width: r * 1.1, height: r * 0.92))
        ctx.fillEllipse(in: CGRect(x: -r * 0.18, y: r * 0.12, width: r * 0.36, height: r * 0.75))
        ctx.setFillColor(NSColor(calibratedRed: 0.36, green: 0.38, blue: 0.33, alpha: 0.85).cgColor)
        ctx.fillEllipse(in: CGRect(x: -r * 0.24, y: -r * 0.18, width: r * 0.48, height: r * 0.38))
    }
    ctx.restoreGState()
}

func drawDesktopIcon(ctx: CGContext, ic: DemoIcon) {
    ctx.saveGState()
    ctx.translateBy(x: ic.x, y: ic.y)

    // Translucent macOS tile + colored accent
    let tile = CGRect(x: -24, y: -28, width: 48, height: 48)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 11, cornerHeight: 11, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 4), blur: 10, color: NSColor(calibratedWhite: 0, alpha: 0.42).cgColor)
    ctx.addPath(tilePath)
    ctx.setFillColor(ic.badgeColor.withAlphaComponent(0.92).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.addPath(tilePath)
    ctx.setStrokeColor(NSColor(calibratedWhite: 1, alpha: 0.38).cgColor)
    ctx.setLineWidth(1.0)
    ctx.strokePath()

    // Glyph
    drawText(ic.glyph, at: CGPoint(x: 0, y: -4), font: NSFont.systemFont(ofSize: 22, weight: .bold), color: .white, centered: true)

    // Filename pill
    let labelFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    let lw = (ic.name as NSString).size(withAttributes: [.font: labelFont]).width
    let pill = CGRect(x: -lw * 0.5 - 6, y: 24, width: lw + 12, height: 17)
    ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 4, cornerHeight: 4, transform: nil))
    ctx.setFillColor(NSColor(calibratedWhite: 0, alpha: 0.44).cgColor)
    ctx.fillPath()
    drawText(ic.name, at: CGPoint(x: 0, y: 32.5), font: labelFont, color: .white, centered: true)

    ctx.restoreGState()
}

func drawMenuBarAndDock(ctx: CGContext, dirtCount: Int) {
    // Top macOS Menu Bar
    ctx.setFillColor(NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.13, alpha: 0.58).cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: CGFloat(W), height: 30))

    let mbFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    drawText("   Finder    文件    编辑    显示    前往", at: CGPoint(x: 16, y: 7), font: mbFont, color: NSColor(calibratedWhite: 1, alpha: 0.92))

    // DeskWiper status pill in menu bar
    let statusRect = CGRect(x: CGFloat(W) - 215, y: 4, width: 52, height: 22)
    ctx.addPath(CGPath(roundedRect: statusRect, cornerWidth: 5, cornerHeight: 5, transform: nil))
    ctx.setFillColor(NSColor(calibratedWhite: 1, alpha: 0.22).cgColor)
    ctx.fillPath()
    drawText("🧹 INT", at: CGPoint(x: CGFloat(W) - 189, y: 15), font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold), color: .white, centered: true)

    drawText("Wi-Fi   100%   周日 23:56", at: CGPoint(x: CGFloat(W) - 152, y: 7), font: mbFont, color: NSColor(calibratedWhite: 1, alpha: 0.9))

    // Bottom macOS Dock
    let dockW: CGFloat = 310
    let dockRect = CGRect(x: (CGFloat(W) - dockW) * 0.5, y: CGFloat(H) - 58, width: dockW, height: 48)
    ctx.addPath(CGPath(roundedRect: dockRect, cornerWidth: 16, cornerHeight: 16, transform: nil))
    ctx.setFillColor(NSColor(calibratedWhite: 1, alpha: 0.16).cgColor)
    ctx.fillPath()
    ctx.addPath(CGPath(roundedRect: dockRect, cornerWidth: 16, cornerHeight: 16, transform: nil))
    ctx.setStrokeColor(NSColor(calibratedWhite: 1, alpha: 0.28).cgColor)
    ctx.setLineWidth(1.0)
    ctx.strokePath()

    let dockColors: [NSColor] = [
        NSColor(calibratedRed: 0.22, green: 0.65, blue: 0.98, alpha: 1),
        NSColor(calibratedRed: 0.92, green: 0.94, blue: 0.96, alpha: 1),
        NSColor(calibratedRed: 0.24, green: 0.80, blue: 0.44, alpha: 1),
        NSColor(calibratedRed: 0.98, green: 0.68, blue: 0.18, alpha: 1),
        NSColor(calibratedRed: 0.16, green: 0.18, blue: 0.24, alpha: 1),
        NSColor(calibratedRed: 0.72, green: 0.76, blue: 0.82, alpha: 1)
    ]
    for (idx, col) in dockColors.enumerated() {
        let ix = dockRect.minX + 18 + CGFloat(idx) * 46
        let ir = CGRect(x: ix, y: dockRect.minY + 7, width: 34, height: 34)
        ctx.addPath(CGPath(roundedRect: ir, cornerWidth: 9, cornerHeight: 9, transform: nil))
        ctx.setFillColor(col.cgColor)
        ctx.fillPath()
    }
}

func drawPopover(ctx: CGContext, alpha: CGFloat, clickedWash: Bool, dirtCount: Int) {
    guard alpha > 0.01 else { return }
    ctx.saveGState()
    ctx.setAlpha(alpha)

    let pw: CGFloat = 296
    let ph: CGFloat = 225
    let px: CGFloat = CGFloat(W) - pw - 22
    let py: CGFloat = 38
    let rect = CGRect(x: px, y: py, width: pw, height: ph)
    let path = CGPath(roundedRect: rect, cornerWidth: 16, cornerHeight: 16, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 16), blur: 32, color: NSColor(calibratedWhite: 0, alpha: 0.55).cgColor)
    ctx.addPath(path)
    ctx.setFillColor(NSColor(calibratedRed: 0.12, green: 0.13, blue: 0.16, alpha: 0.90).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.addPath(path)
    ctx.setStrokeColor(NSColor(calibratedWhite: 1, alpha: 0.18).cgColor)
    ctx.setLineWidth(1.0)
    ctx.strokePath()

    // Header
    drawText("DeskWiper", at: CGPoint(x: px + 16, y: py + 14), font: NSFont.systemFont(ofSize: 14, weight: .semibold), color: .white)
    drawText("已识别 14 个图标 · \(dirtCount) 处污垢", at: CGPoint(x: px + 16, y: py + 34), font: NSFont.systemFont(ofSize: 11), color: NSColor(calibratedWhite: 1, alpha: 0.65))

    // Action buttons
    let btn1 = CGRect(x: px + 14, y: py + 62, width: 128, height: 36)
    let btn2 = CGRect(x: px + 154, y: py + 62, width: 128, height: 36)
    ctx.addPath(CGPath(roundedRect: btn1, cornerWidth: 9, cornerHeight: 9, transform: nil))
    ctx.setFillColor(NSColor(calibratedRed: 0.08, green: 0.60, blue: 0.95, alpha: 1).cgColor)
    ctx.fillPath()
    drawText("🧹 刮一下", at: CGPoint(x: btn1.midX, y: btn1.midY), font: NSFont.systemFont(ofSize: 12.5, weight: .semibold), color: .white, centered: true)

    ctx.addPath(CGPath(roundedRect: btn2, cornerWidth: 9, cornerHeight: 9, transform: nil))
    ctx.setFillColor(clickedWash
        ? NSColor(calibratedRed: 0.52, green: 0.48, blue: 0.98, alpha: 1).cgColor
        : NSColor(calibratedRed: 0.36, green: 0.34, blue: 0.90, alpha: 1).cgColor)
    ctx.fillPath()
    drawText("💦 喷水连刮", at: CGPoint(x: btn2.midX, y: btn2.midY), font: NSFont.systemFont(ofSize: 12.5, weight: .semibold), color: .white, centered: true)

    // Gear bar
    drawText("自动雨刷档位", at: CGPoint(x: px + 16, y: py + 114), font: NSFont.systemFont(ofSize: 11.5), color: NSColor(calibratedWhite: 1, alpha: 0.7))
    drawText("间歇 · 每 30 分钟", at: CGPoint(x: px + 188, y: py + 114), font: NSFont.systemFont(ofSize: 11.5, weight: .medium), color: NSColor(calibratedRed: 0.35, green: 0.78, blue: 1, alpha: 1))

    let gears = ["OFF", "INT", "LO", "HI"]
    for (i, g) in gears.enumerated() {
        let gr = CGRect(x: px + 14 + CGFloat(i) * 68, y: py + 136, width: 64, height: 26)
        ctx.addPath(CGPath(roundedRect: gr, cornerWidth: 7, cornerHeight: 7, transform: nil))
        ctx.setFillColor(i == 1 ? NSColor(calibratedRed: 0.08, green: 0.60, blue: 0.95, alpha: 1).cgColor : NSColor(calibratedWhite: 1, alpha: 0.08).cgColor)
        ctx.fillPath()
        drawText(g, at: CGPoint(x: gr.midX, y: gr.midY), font: NSFont.systemFont(ofSize: 11, weight: .semibold), color: .white, centered: true)
    }

    drawText("模式: 真实整理  |  样式: 同向双刷  |  ⌘⇧W", at: CGPoint(x: px + 148, y: py + 194), font: NSFont.systemFont(ofSize: 11), color: NSColor(calibratedWhite: 1, alpha: 0.6), centered: true)

    ctx.restoreGState()
}

func drawCursor(ctx: CGContext, pos: CGPoint, clickRipple: CGFloat) {
    ctx.saveGState()
    if clickRipple > 0.01 {
        let rr = 10 + (1.0 - clickRipple) * 26
        ctx.setStrokeColor(NSColor(calibratedRed: 0.55, green: 0.85, blue: 1, alpha: clickRipple * 0.85).cgColor)
        ctx.setLineWidth(2.5)
        ctx.strokeEllipse(in: CGRect(x: pos.x - rr, y: pos.y - rr, width: rr * 2, height: rr * 2))
    }
    ctx.translateBy(x: pos.x, y: pos.y)
    let p = CGMutablePath()
    p.move(to: .zero)
    p.addLine(to: CGPoint(x: 0, y: 18))
    p.addLine(to: CGPoint(x: 4.5, y: 14))
    p.addLine(to: CGPoint(x: 8.5, y: 21))
    p.addLine(to: CGPoint(x: 11.5, y: 19.5))
    p.addLine(to: CGPoint(x: 7.5, y: 12.5))
    p.addLine(to: CGPoint(x: 13.5, y: 12.5))
    p.closeSubpath()
    ctx.addPath(p)
    ctx.setFillColor(NSColor.black.cgColor)
    ctx.fillPath()
    ctx.addPath(p)
    ctx.setStrokeColor(NSColor.white.cgColor)
    ctx.setLineWidth(1.5)
    ctx.strokePath()
    ctx.restoreGState()
}

// Allocate single reusable RGBA pixel buffer for ultra-fast streaming
let bytesPerRow = W * 4
var pixelData = Data(count: bytesPerRow * H)
let stdoutHandle = FileHandle.standardOutput

for frame in 0..<TOTAL_FRAMES {
    let t = Double(frame) / Double(FPS)

    // --- Choreographed Timeline ---
    // 0.0 - 1.8s: Dirt drops onto messy desktop
    // 1.8 - 2.9s: Popover opens, cursor clicks "喷水连刮" at t = 2.55s
    // 2.65s: Spray jets fire + droplets appear
    // 2.9 - 3.25s: Wipers emerge from bottom
    // 3.25 - 6.75s: 2 full wipe cycles (each 1.75s)
    // 6.75 - 7.35s: Wipers retract + icons align crisply
    // 7.35 - 9.0s: Clean sparkling desktop + tagline

    if t >= 2.60 && !spraySpawned {
        spraySpawned = true
        for nx in [CGFloat(W) * 0.34, CGFloat(W) * 0.66] {
            for _ in 0..<36 {
                sprays.append(DemoSpray(
                    x: nx + (randUnit() - 0.5) * 14,
                    y: CGFloat(H) - 42,
                    vx: (randUnit() - 0.5) * 6.5,
                    vy: -(11.0 + randUnit() * 11.0),
                    life: 1.0,
                    size: 2.5 + randUnit() * 4.5
                ))
            }
        }
        for _ in 0..<52 {
            drops.append(DemoDrop(
                x: CGFloat(W) * 0.12 + randUnit() * CGFloat(W) * 0.78,
                y: 75 + randUnit() * CGFloat(H - 180),
                r: 3.0 + randUnit() * 5.5,
                alpha: 0.65 + randUnit() * 0.25
            ))
        }
    }

    // Update spray particles
    for i in stride(from: sprays.count - 1, through: 0, by: -1) {
        sprays[i].x += sprays[i].vx
        sprays[i].y += sprays[i].vy
        sprays[i].vy += 0.26
        sprays[i].life -= 0.022
        if sprays[i].life <= 0 { sprays.remove(at: i) }
    }

    // Compute wiper emerge & sweep
    var emerge: CGFloat = 0
    var sweepT: CGFloat = 0
    var isSweepingOut = false
    var isWiping = false
    var arcAlpha: CGFloat = 0

    if t >= 2.90 && t < 3.25 {
        emerge = CGFloat((t - 2.90) / 0.35)
    } else if t >= 3.25 && t < 6.75 {
        emerge = 1.0
        isWiping = true
        let cycleDur = 1.75
        let local = (t - 3.25).truncatingRemainder(dividingBy: cycleDur) / cycleDur // 0..1
        if local < 0.5 {
            sweepT = CGFloat(local * 2.0)
            isSweepingOut = true
        } else {
            sweepT = CGFloat((1.0 - local) * 2.0)
            isSweepingOut = false
        }
        arcAlpha = 0.50
    } else if t >= 6.75 && t < 7.25 {
        emerge = max(0, CGFloat(1.0 - (t - 6.75) / 0.50))
        arcAlpha = max(0, CGFloat(0.50 * (1.0 - (t - 6.75) / 0.50)))
        if !alignedTriggered {
            alignedTriggered = true
            let maxRows = 5
            let rowStep: CGFloat = 114
            let colStep: CGFloat = 118
            for i in 0..<icons.count {
                let col = i / maxRows
                let row = i % maxRows
                icons[i].tx = 82 + CGFloat(col) * colStep
                icons[i].ty = 112 + CGFloat(row) * rowStep
            }
            // Clear any remaining droplets/dirt after final wipe
            for i in 0..<dirts.count { dirts[i].wiped = true }
            drops.removeAll()
        }
    }

    let arms = computeArms(sweepT: sweepT, emerge: emerge)

    // Physics during wiping
    if isWiping {
        for arm in arms {
            let nx = -sin(arm.angle) * arm.pushDir
            let ny = cos(arm.angle) * arm.pushDir

            // Wipe dirt spots
            for i in 0..<dirts.count where !dirts[i].wiped {
                let cp = closestPointOnBlade(px: dirts[i].x, py: dirts[i].y, arm: arm)
                if hypot(dirts[i].x - cp.x, dirts[i].y - cp.y) < dirts[i].r + 18 {
                    dirts[i].wiped = true
                }
            }

            // Wipe water droplets
            for i in stride(from: drops.count - 1, through: 0, by: -1) {
                let cp = closestPointOnBlade(px: drops[i].x, py: drops[i].y, arm: arm)
                if hypot(drops[i].x - cp.x, drops[i].y - cp.y) < 22 {
                    drops.remove(at: i)
                }
            }

            // Push icons on outward sweep
            if isSweepingOut {
                for i in 0..<icons.count {
                    let cp = closestPointOnBlade(px: icons[i].x, py: icons[i].y, arm: arm)
                    let dx = icons[i].x - cp.x
                    let dy = icons[i].y - cp.y
                    let dist = hypot(dx, dy)
                    let minDist = icons[i].radius + 18
                    if dist < minDist {
                        let push = (minDist - dist) + 4.5
                        icons[i].x += nx * push * 0.88 + (dist > 0.1 ? (dx / dist) * push * 0.25 : 0)
                        icons[i].y += ny * push * 0.88 + (dist > 0.1 ? (dy / dist) * push * 0.25 : 0)
                    }
                }
            }
        }

        // Soft icon separation
        if isSweepingOut {
            for i in 0..<icons.count {
                for j in (i + 1)..<icons.count {
                    let dx = icons[j].x - icons[i].x
                    let dy = icons[j].y - icons[i].y
                    let d = hypot(dx, dy)
                    if d > 0.01 && d < 66 {
                        let ov = (66 - d) * 0.22
                        icons[i].x -= (dx / d) * ov
                        icons[i].y -= (dy / d) * ov
                        icons[j].x += (dx / d) * ov
                        icons[j].y += (dy / d) * ov
                    }
                }
            }
        }
    }

    // Clamp & glide to aligned grid
    for i in 0..<icons.count {
        if let tx = icons[i].tx, let ty = icons[i].ty {
            icons[i].x += (tx - icons[i].x) * 0.22
            icons[i].y += (ty - icons[i].y) * 0.22
        }
        icons[i].x = max(56, min(CGFloat(W) - 56, icons[i].x))
        icons[i].y = max(72, min(CGFloat(H) - 96, icons[i].y))
    }

    // --- Render Frame ---
    pixelData.withUnsafeMutableBytes { rawBuf in
        let ctx = CGContext(
            data: rawBuf.baseAddress,
            width: W,
            height: H,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.translateBy(x: 0, y: CGFloat(H))
        ctx.scaleBy(x: 1, y: -1)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)

        // 1. Wallpaper
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(H))
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(wallpaperCG, in: CGRect(x: 0, y: 0, width: W, height: H))
        ctx.restoreGState()

        // 2. Squeegee glass sheen arcs
        if arcAlpha > 0.01 {
            let startArms = computeArms(sweepT: 0, emerge: 1.0)
            for (idx, arm) in arms.enumerated() {
                let a1 = min(startArms[idx].angle, arm.angle)
                let a2 = max(startArms[idx].angle, arm.angle)
                if a2 - a1 > 0.02 {
                    let rIn = arm.len * arm.bStartRatio
                    let rOut = arm.len * arm.bEndRatio
                    ctx.setStrokeColor(NSColor(calibratedRed: 0.88, green: 0.95, blue: 1, alpha: arcAlpha * 0.12).cgColor)
                    ctx.setLineWidth(rOut - rIn)
                    ctx.addArc(center: arm.pivot, radius: (rIn + rOut) * 0.5, startAngle: a1, endAngle: a2, clockwise: false)
                    ctx.strokePath()

                    ctx.setStrokeColor(NSColor(calibratedRed: 0.88, green: 0.95, blue: 1, alpha: arcAlpha * 0.42).cgColor)
                    ctx.setLineWidth(1.6)
                    ctx.addArc(center: arm.pivot, radius: rOut, startAngle: a1, endAngle: a2, clockwise: false)
                    ctx.strokePath()
                }
            }
        }

        // 3. Desktop icons
        for ic in icons { drawDesktopIcon(ctx: ctx, ic: ic) }

        // 4. Dirt spots
        for d in dirts { drawDirt(ctx: ctx, d: d, t: t) }

        // 5. Water droplets
        for d in drops {
            let r = CGRect(x: d.x - d.r, y: d.y - d.r, width: d.r * 2, height: d.r * 2)
            ctx.setFillColor(NSColor(calibratedRed: 0.75, green: 0.91, blue: 1, alpha: d.alpha * 0.38).cgColor)
            ctx.fillEllipse(in: r)
            ctx.setStrokeColor(NSColor(calibratedWhite: 1, alpha: d.alpha * 0.62).cgColor)
            ctx.setLineWidth(1.0)
            ctx.strokeEllipse(in: r)
        }

        // 6. Spray particles
        for p in sprays {
            let pr = p.size * max(0.3, p.life)
            ctx.setFillColor(NSColor(calibratedRed: 0.78, green: 0.93, blue: 1, alpha: p.life * 0.85).cgColor)
            ctx.fillEllipse(in: CGRect(x: p.x - pr, y: p.y - pr, width: pr * 2, height: pr * 2))
        }

        // 7. Concealed realistic wipers
        if emerge > 0.01 {
            let wAlpha = min(1.0, emerge * 1.35)
            for arm in arms { drawRealisticWiper(ctx: ctx, arm: arm, alpha: wAlpha) }
        }

        // 8. macOS Menu bar & Dock
        let activeDirt = dirts.filter { !$0.wiped && t >= $0.appearTime }.count
        drawMenuBarAndDock(ctx: ctx, dirtCount: activeDirt)

        // 9. Popover & animated cursor click
        if t >= 1.75 && t <= 3.15 {
            let popAlpha: CGFloat
            if t < 1.95 { popAlpha = CGFloat((t - 1.75) / 0.20) }
            else if t > 2.85 { popAlpha = max(0, CGFloat(1.0 - (t - 2.85) / 0.30)) }
            else { popAlpha = 1.0 }
            drawPopover(ctx: ctx, alpha: popAlpha, clickedWash: t >= 2.50, dirtCount: activeDirt)

            // Cursor moves from (960, 260) -> button center (1180, 118)
            let moveP = min(1.0, max(0.0, CGFloat((t - 1.90) / 0.55)))
            let easeM = 1.0 - pow(1.0 - moveP, 3.0)
            let cx = 940 + (1180 - 940) * easeM
            let cy = 260 + (118 - 260) * easeM
            let ripple: CGFloat = (t >= 2.50 && t < 2.85) ? CGFloat(1.0 - (t - 2.50) / 0.35) : 0
            if t < 2.90 {
                drawCursor(ctx: ctx, pos: CGPoint(x: cx, y: cy), clickRipple: ripple)
            }
        }

        // 10. Top-center minimal title badge (never overlaps left-aligned icon columns)
        let badgeRect = CGRect(x: CGFloat(W) * 0.5 - 122, y: 42, width: 244, height: 34)
        ctx.addPath(CGPath(roundedRect: badgeRect, cornerWidth: 10, cornerHeight: 10, transform: nil))
        ctx.setFillColor(NSColor(calibratedWhite: 0, alpha: 0.42).cgColor)
        ctx.fillPath()
        drawText("🚗 DeskWiper · macOS 桌面雨刷", at: CGPoint(x: badgeRect.midX, y: badgeRect.midY), font: NSFont.systemFont(ofSize: 12.5, weight: .semibold), color: .white, centered: true)

        // 11. Closing tagline pill (7.3s - 9.0s)
        if t >= 7.25 {
            let tagAlpha = min(1.0, CGFloat((t - 7.25) / 0.45))
            ctx.saveGState()
            ctx.setAlpha(tagAlpha)
            let tr = CGRect(x: CGFloat(W) * 0.5 - 245, y: CGFloat(H) - 122, width: 490, height: 40)
            ctx.addPath(CGPath(roundedRect: tr, cornerWidth: 14, cornerHeight: 14, transform: nil))
            ctx.setFillColor(NSColor(calibratedRed: 0.08, green: 0.11, blue: 0.18, alpha: 0.78).cgColor)
            ctx.fillPath()
            ctx.addPath(CGPath(roundedRect: tr, cornerWidth: 14, cornerHeight: 14, transform: nil))
            ctx.setStrokeColor(NSColor(calibratedWhite: 1, alpha: 0.22).cgColor)
            ctx.setLineWidth(1.0)
            ctx.strokePath()
            drawText("✨ 一键刮净桌面污垢 · 物理推挤自动整理 · 支持纯娱乐模式", at: CGPoint(x: tr.midX, y: tr.midY), font: NSFont.systemFont(ofSize: 13.5, weight: .semibold), color: .white, centered: true)
            ctx.restoreGState()
        }

        NSGraphicsContext.restoreGraphicsState()
    }

    stdoutHandle.write(pixelData)
}
