import AppKit
import CoreGraphics
import QuartzCore

struct WiperArmGeometry {
    let pivot: CGPoint
    let angle: CGFloat
    let length: CGFloat
    let bladeStartRatio: CGFloat
    let bladeEndRatio: CGFloat
    let pushDir: CGFloat   // -1 for counter-clockwise, +1 for clockwise
    let bendSign: CGFloat  // flips arm offset for mirrored right wiper
}

struct SprayParticle {
    var x: CGFloat
    var y: CGFloat
    var vx: CGFloat
    var vy: CGFloat
    var life: CGFloat
    var size: CGFloat
}

struct WaterDroplet {
    var x: CGFloat
    var y: CGFloat
    var radius: CGFloat
    var alpha: CGFloat
}

struct SqueegeeArcState {
    var pivot: CGPoint
    var rIn: CGFloat
    var rOut: CGFloat
    var aStart: CGFloat
    var aEnd: CGFloat
    var alpha: CGFloat
}

struct FunIconState {
    let id: String
    let displayName: String
    let filePath: String?
    let originX: CGFloat
    let originY: CGFloat
    var x: CGFloat
    var y: CGFloat
    var vx: CGFloat = 0
    var vy: CGFloat = 0
    var angle: CGFloat = 0
    var angularVelocity: CGFloat = 0
    var opacity: CGFloat = 1.0
    var radius: CGFloat = 34
    var hasBeenHit: Bool = false
}

enum DirtKind: CaseIterable {
    case mud
    case dust
    case leaf
    case birdDrop
    case bug
}

struct DirtSpotState {
    let id: String
    let kind: DirtKind
    let x: CGFloat
    let y: CGFloat
    let radius: CGFloat
    let rotation: CGFloat
    let seed: UInt64
    var opacity: CGFloat = 1.0
}

struct WiperRenderState {
    var arms: [WiperArmGeometry] = []
    var emerge: CGFloat = 0
    var isWiping: Bool = false
    var isSweepingOut: Bool = false
    var sprayParticles: [SprayParticle] = []
    var waterDrops: [WaterDroplet] = []
    var squeegeeArcs: [SqueegeeArcState] = []
    var funIcons: [FunIconState] = []
    var dirtSpots: [DirtSpotState] = []
    var wallpaperMaskOpacity: CGFloat = 0
}

/// Flipped root CALayer view hosting GPU-composited wiper arm layers, squeegee arc layers,
/// and lightweight water/spray shape layers — locked 60fps with near-zero CPU per frame.
final class WiperCanvasView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    private let rootLayer = CALayer()
    private let wallpaperLayer = CALayer()
    private var funIconLayers: [String: CALayer] = [:]
    private var dirtLayers: [String: CALayer] = [:]
    private var trailFillLayers: [CAShapeLayer] = []
    private var trailRimLayers: [CAShapeLayer] = []
    private let dropletsLayer = CAShapeLayer()
    private let sprayLayer = CAShapeLayer()
    private var armLayers: [CALayer] = []

    // Cache key so we only pre-render the photorealistic arm sprite when geometry changes
    private var cachedArmSignature: String = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayers()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupLayers()
    }

    private func setupLayers() {
        wantsLayer = true
        rootLayer.isGeometryFlipped = true
        rootLayer.backgroundColor = NSColor.clear.cgColor
        self.layer = rootLayer

        // Wallpaper backdrop layer (covers real Finder desktop icons during Fun Mode)
        wallpaperLayer.contentsGravity = .resizeAspectFill
        wallpaperLayer.masksToBounds = true
        wallpaperLayer.zPosition = 0
        wallpaperLayer.isHidden = true
        rootLayer.addSublayer(wallpaperLayer)

        // Droplets layer (single batched CGPath)
        dropletsLayer.fillColor = NSColor(calibratedRed: 0.75, green: 0.91, blue: 1.0, alpha: 0.34).cgColor
        dropletsLayer.strokeColor = NSColor(calibratedWhite: 1.0, alpha: 0.58).cgColor
        dropletsLayer.lineWidth = 1.0
        dropletsLayer.zPosition = 15
        rootLayer.addSublayer(dropletsLayer)

        // Spray particles layer (single batched CGPath)
        sprayLayer.fillColor = NSColor(calibratedRed: 0.78, green: 0.93, blue: 1.0, alpha: 0.80).cgColor
        sprayLayer.strokeColor = nil
        sprayLayer.zPosition = 18
        rootLayer.addSublayer(sprayLayer)
    }

    func update(state: WiperRenderState) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // 0. Exact live wallpaper mask layer (only shown when we have a real captured wallpaper image)
        if state.wallpaperMaskOpacity > 0.01 && wallpaperLayer.contents != nil {
            wallpaperLayer.frame = rootLayer.bounds
            wallpaperLayer.isHidden = false
            wallpaperLayer.opacity = Float(min(1.0, state.wallpaperMaskOpacity))
        } else {
            wallpaperLayer.isHidden = true
            wallpaperLayer.opacity = 0
        }

        // 1. Ensure pre-rendered GPU arm sprites match current arm count / dimensions
        let sig = state.arms.map { "\(Int($0.length))_\(Int($0.bladeStartRatio * 100))_\(Int($0.bendSign))" }.joined(separator: "|")
        if sig != cachedArmSignature {
            rebuildArmLayers(for: state.arms)
            cachedArmSignature = sig
        }

        // 1.5. Update GPU virtual desktop icons (Fun Mode) & virtual desktop dirt spots
        updateFunIconLayers(state.funIcons)
        updateDirtLayers(state.dirtSpots)

        // 2. Update GPU transforms on each wiper arm layer (< 0.05ms per frame!)
        let armOpacity = Float(min(1.0, state.emerge * 1.35))
        for (idx, arm) in state.arms.enumerated() where idx < armLayers.count {
            let layer = armLayers[idx]
            layer.isHidden = (state.emerge <= 0.01)
            layer.opacity = armOpacity
            layer.position = arm.pivot
            layer.transform = CATransform3DMakeRotation(arm.angle, 0, 0, 1)
        }

        // 3. Update single-arc squeegee glass sheen layers (zero overdraw!)
        ensureTrailLayerCount(state.squeegeeArcs.count)
        for (idx, arc) in state.squeegeeArcs.enumerated() {
            let fillLayer = trailFillLayers[idx]
            let rimLayer = trailRimLayers[idx]
            if arc.alpha <= 0.01 || abs(arc.aEnd - arc.aStart) < 0.01 {
                fillLayer.isHidden = true
                rimLayer.isHidden = true
                continue
            }
            fillLayer.isHidden = false
            rimLayer.isHidden = false
            let a1 = min(arc.aStart, arc.aEnd)
            let a2 = max(arc.aStart, arc.aEnd)

            let bandPath = CGMutablePath()
            bandPath.addArc(center: arc.pivot, radius: (arc.rIn + arc.rOut) * 0.5, startAngle: a1, endAngle: a2, clockwise: false)
            fillLayer.path = bandPath
            fillLayer.lineWidth = arc.rOut - arc.rIn
            fillLayer.strokeColor = NSColor(calibratedRed: 0.88, green: 0.95, blue: 1.0, alpha: arc.alpha * 0.10).cgColor

            let rimPath = CGMutablePath()
            rimPath.addArc(center: arc.pivot, radius: arc.rOut, startAngle: a1, endAngle: a2, clockwise: false)
            rimLayer.path = rimPath
            rimLayer.lineWidth = 1.6
            rimLayer.strokeColor = NSColor(calibratedRed: 0.88, green: 0.95, blue: 1.0, alpha: arc.alpha * 0.42).cgColor
        }

        // 4. Update water droplets (single batched path)
        if state.waterDrops.isEmpty {
            dropletsLayer.path = nil
        } else {
            let path = CGMutablePath()
            for d in state.waterDrops {
                path.addEllipse(in: CGRect(x: d.x - d.radius, y: d.y - d.radius, width: d.radius * 2, height: d.radius * 2))
            }
            dropletsLayer.path = path
        }

        // 5. Update spray particles (single batched path)
        if state.sprayParticles.isEmpty {
            sprayLayer.path = nil
        } else {
            let path = CGMutablePath()
            for p in state.sprayParticles {
                let r = p.size * max(0.3, p.life)
                path.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            }
            sprayLayer.path = path
        }

        CATransaction.commit()
    }

    func setCapturedWallpaper(_ cgImage: CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wallpaperLayer.contents = cgImage
        wallpaperLayer.frame = rootLayer.bounds
        CATransaction.commit()
    }

    private func updateFunIconLayers(_ icons: [FunIconState]) {
        if icons.isEmpty {
            if !funIconLayers.isEmpty {
                for (_, layer) in funIconLayers { layer.removeFromSuperlayer() }
                funIconLayers.removeAll()
            }
            return
        }

        let activeIDs = Set(icons.map { $0.id })
        for (id, layer) in funIconLayers where !activeIDs.contains(id) {
            layer.removeFromSuperlayer()
            funIconLayers.removeValue(forKey: id)
        }

        let scale = NSScreen.screens.first?.backingScaleFactor ?? 2.0
        for ic in icons {
            let layer: CALayer
            if let existing = funIconLayers[ic.id] {
                layer = existing
            } else {
                // 112x112 sprite with 64x64 icon centered at (56, 40) from top -> matches Finder desktop position 1:1!
                let spriteSize = CGSize(width: 112, height: 112)
                let newLayer = CALayer()
                newLayer.contents = renderFunIconSprite(icon: ic, size: spriteSize, scale: scale)
                newLayer.contentsScale = scale
                newLayer.bounds = CGRect(origin: .zero, size: spriteSize)
                newLayer.anchorPoint = CGPoint(x: 0.5, y: 40.0 / 112.0)
                newLayer.zPosition = 6
                rootLayer.addSublayer(newLayer)
                funIconLayers[ic.id] = newLayer
                layer = newLayer
            }
            layer.position = CGPoint(x: ic.x, y: ic.y)
            layer.transform = CATransform3DMakeRotation(ic.angle, 0, 0, 1)
            layer.opacity = Float(max(0, min(1, ic.opacity)))
        }
    }

    private func renderFunIconSprite(icon: FunIconState, size: CGSize, scale: CGFloat) -> CGImage? {
        let pxW = Int(size.width * scale)
        let pxH = Int(size.height * scale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxW,
            pixelsHigh: pxH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

        // Draw exact 64x64 macOS file icon centered at y_from_top = 40 (y_bottom_up = 40...104)
        let nsIcon: NSImage
        if let path = icon.filePath {
            nsIcon = NSWorkspace.shared.icon(forFile: path)
        } else {
            nsIcon = NSWorkspace.shared.icon(for: .folder)
        }
        nsIcon.draw(in: NSRect(x: 24, y: 40, width: 64, height: 64))

        // Crisp macOS desktop label directly below icon (y_bottom_up = 16...34)
        let title = icon.displayName.count > 14 ? String(icon.displayName.prefix(13)) + "…" : icon.displayName
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.85)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 2.5

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
            .shadow: shadow
        ]
        let str = NSAttributedString(string: title, attributes: attrs)
        let strSize = str.size()
        let drawW = min(size.width - 8, strSize.width)
        let textRect = NSRect(
            x: (size.width - drawW) * 0.5,
            y: 18,
            width: drawW,
            height: 16
        )
        str.draw(in: textRect)

        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }

    private func updateDirtLayers(_ spots: [DirtSpotState]) {
        if spots.isEmpty {
            if !dirtLayers.isEmpty {
                for (_, layer) in dirtLayers { layer.removeFromSuperlayer() }
                dirtLayers.removeAll()
            }
            return
        }

        let activeIDs = Set(spots.map { $0.id })
        for (id, layer) in dirtLayers where !activeIDs.contains(id) {
            layer.removeFromSuperlayer()
            dirtLayers.removeValue(forKey: id)
        }

        let scale = NSScreen.screens.first?.backingScaleFactor ?? 2.0
        for spot in spots {
            let layer: CALayer
            if let existing = dirtLayers[spot.id] {
                layer = existing
            } else {
                let side = ceil(spot.radius * 2.6)
                let spriteSize = CGSize(width: side, height: side)
                let newLayer = CALayer()
                newLayer.contents = renderDirtSprite(spot: spot, size: spriteSize, scale: scale)
                newLayer.contentsScale = scale
                newLayer.bounds = CGRect(origin: .zero, size: spriteSize)
                newLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                newLayer.position = CGPoint(x: spot.x, y: spot.y)
                newLayer.transform = CATransform3DMakeRotation(spot.rotation, 0, 0, 1)
                newLayer.zPosition = 12
                rootLayer.addSublayer(newLayer)
                dirtLayers[spot.id] = newLayer
                layer = newLayer
            }
            layer.opacity = Float(max(0, min(1, spot.opacity)))
        }
    }

    private func renderDirtSprite(spot: DirtSpotState, size: CGSize, scale: CGFloat) -> CGImage? {
        let pxW = Int(size.width * scale)
        let pxH = Int(size.height * scale)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.translateBy(x: 0, y: CGFloat(pxH))
        ctx.scaleBy(x: scale, y: -scale)
        let cx = size.width * 0.5
        let cy = size.height * 0.5
        let r = spot.radius

        // Deterministic pseudo-random helper from seed
        var state = spot.seed &+ 0x9E3779B97F4A7C15
        func nextUnit() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((state >> 33) & 0xFFFF) / 65535.0
        }

        switch spot.kind {
        case .mud:
            // Realistic brown mud splatter cluster + tiny satellite droplets
            ctx.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 2, color: NSColor(calibratedWhite: 0, alpha: 0.35).cgColor)
            let blobCount = 5
            for i in 0..<blobCount {
                let ang = nextUnit() * .pi * 2
                let dist = i == 0 ? 0 : (0.25 + nextUnit() * 0.65) * r
                let br = (i == 0 ? 0.42 : (0.12 + nextUnit() * 0.24)) * r
                let bx = cx + cos(ang) * dist
                let by = cy + sin(ang) * dist
                ctx.setFillColor(NSColor(calibratedRed: 0.32 + nextUnit() * 0.08, green: 0.22 + nextUnit() * 0.06, blue: 0.13, alpha: 0.86).cgColor)
                ctx.fillEllipse(in: CGRect(x: bx - br, y: by - br * (0.75 + nextUnit() * 0.4), width: br * 2, height: br * (1.5 + nextUnit() * 0.5)))
            }
            // Tiny splatter specks
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            for _ in 0..<7 {
                let ang = nextUnit() * .pi * 2
                let dist = (0.55 + nextUnit() * 0.55) * r
                let sr = 1.5 + nextUnit() * 3.0
                ctx.setFillColor(NSColor(calibratedRed: 0.28, green: 0.19, blue: 0.11, alpha: 0.78).cgColor)
                ctx.fillEllipse(in: CGRect(x: cx + cos(ang) * dist - sr, y: cy + sin(ang) * dist - sr, width: sr * 2, height: sr * 2))
            }

        case .dust:
            // Soft dusty haze / dried water-spot smudge
            for _ in 0..<4 {
                let ox = (nextUnit() - 0.5) * r * 0.6
                let oy = (nextUnit() - 0.5) * r * 0.6
                let dr = r * (0.45 + nextUnit() * 0.45)
                if let grad = CGGradient(colorsSpace: cs, colors: [
                    NSColor(calibratedRed: 0.76, green: 0.73, blue: 0.66, alpha: 0.36).cgColor,
                    NSColor(calibratedRed: 0.72, green: 0.69, blue: 0.62, alpha: 0.0).cgColor
                ] as CFArray, locations: [0, 1]) {
                    ctx.drawRadialGradient(grad, startCenter: CGPoint(x: cx + ox, y: cy + oy), startRadius: 1,
                                           endCenter: CGPoint(x: cx + ox, y: cy + oy), endRadius: dr, options: [])
                }
            }
            // Faint dried mineral water-spot rim
            ctx.setStrokeColor(NSColor(calibratedRed: 0.85, green: 0.84, blue: 0.80, alpha: 0.32).cgColor)
            ctx.setLineWidth(1.3)
            ctx.strokeEllipse(in: CGRect(x: cx - r * 0.58, y: cy - r * 0.52, width: r * 1.16, height: r * 1.04))

        case .leaf:
            // Cute realistic autumn leaf stuck on the glass
            ctx.saveGState()
            ctx.translateBy(x: cx, y: cy)
            ctx.setShadow(offset: CGSize(width: 1, height: 3), blur: 4, color: NSColor(calibratedWhite: 0, alpha: 0.38).cgColor)
            let leafPath = CGMutablePath()
            leafPath.move(to: CGPoint(x: -r * 0.85, y: 0))
            leafPath.addQuadCurve(to: CGPoint(x: r * 0.85, y: 0), control: CGPoint(x: 0, y: -r * 0.82))
            leafPath.addQuadCurve(to: CGPoint(x: -r * 0.85, y: 0), control: CGPoint(x: 0, y: r * 0.82))
            leafPath.closeSubpath()

            ctx.addPath(leafPath)
            ctx.setFillColor(NSColor(calibratedRed: 0.82, green: 0.44, blue: 0.14, alpha: 0.92).cgColor)
            ctx.fillPath()

            // Center vein + stem
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.setStrokeColor(NSColor(calibratedRed: 0.48, green: 0.24, blue: 0.07, alpha: 0.85).cgColor)
            ctx.setLineWidth(1.5)
            ctx.move(to: CGPoint(x: -r * 1.05, y: 0))
            ctx.addLine(to: CGPoint(x: r * 0.72, y: 0))
            ctx.strokePath()
            for vx in [-0.35, 0.0, 0.32] as [CGFloat] {
                ctx.setLineWidth(0.9)
                ctx.move(to: CGPoint(x: r * vx, y: 0))
                ctx.addLine(to: CGPoint(x: r * (vx + 0.22), y: -r * 0.26))
                ctx.move(to: CGPoint(x: r * vx, y: 0))
                ctx.addLine(to: CGPoint(x: r * (vx + 0.22), y: r * 0.26))
                ctx.strokePath()
            }
            ctx.restoreGState()

        case .birdDrop:
            // Classic comical windshield splatter (white outer + grey-green center + drip tail)
            ctx.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 2.5, color: NSColor(calibratedWhite: 0, alpha: 0.30).cgColor)
            ctx.setFillColor(NSColor(calibratedRed: 0.94, green: 0.95, blue: 0.92, alpha: 0.90).cgColor)
            ctx.fillEllipse(in: CGRect(x: cx - r * 0.55, y: cy - r * 0.48, width: r * 1.1, height: r * 0.96))
            // Drip tail downward
            ctx.fillEllipse(in: CGRect(x: cx - r * 0.20, y: cy + r * 0.15, width: r * 0.40, height: r * 0.78))
            // Tiny side splashes
            for _ in 0..<4 {
                let ang = nextUnit() * .pi * 2
                let d = (0.55 + nextUnit() * 0.4) * r
                let sr = 2.0 + nextUnit() * 3.0
                ctx.fillEllipse(in: CGRect(x: cx + cos(ang) * d - sr, y: cy + sin(ang) * d - sr, width: sr * 2, height: sr * 2))
            }
            // Darker center core
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.setFillColor(NSColor(calibratedRed: 0.36, green: 0.38, blue: 0.33, alpha: 0.85).cgColor)
            ctx.fillEllipse(in: CGRect(x: cx - r * 0.24, y: cy - r * 0.20, width: r * 0.48, height: r * 0.40))

        case .bug:
            // Tiny highway bug splat (pale yellow-green smear + tiny dark dot)
            ctx.setFillColor(NSColor(calibratedRed: 0.72, green: 0.78, blue: 0.35, alpha: 0.58).cgColor)
            ctx.fillEllipse(in: CGRect(x: cx - r * 0.52, y: cy - r * 0.38, width: r * 1.04, height: r * 0.76))
            ctx.setFillColor(NSColor(calibratedRed: 0.18, green: 0.17, blue: 0.14, alpha: 0.85).cgColor)
            ctx.fillEllipse(in: CGRect(x: cx - r * 0.18, y: cy - r * 0.18, width: r * 0.36, height: r * 0.36))
        }

        return ctx.makeImage()
    }

    private func ensureTrailLayerCount(_ count: Int) {
        while trailFillLayers.count < count {
            let fill = CAShapeLayer()
            fill.fillColor = nil
            fill.lineCap = .butt
            fill.zPosition = 2
            let rim = CAShapeLayer()
            rim.fillColor = nil
            rim.lineCap = .round
            rim.zPosition = 3
            rootLayer.addSublayer(fill)
            rootLayer.addSublayer(rim)
            trailFillLayers.append(fill)
            trailRimLayers.append(rim)
        }
        for i in count..<trailFillLayers.count {
            trailFillLayers[i].isHidden = true
            trailRimLayers[i].isHidden = true
        }
    }

    private func rebuildArmLayers(for arms: [WiperArmGeometry]) {
        for layer in armLayers { layer.removeFromSuperlayer() }
        armLayers.removeAll()

        let scale = NSScreen.screens.first?.backingScaleFactor ?? 2.0

        for arm in arms {
            let padLeft: CGFloat = 28
            let padRight: CGFloat = 24
            let halfHeight: CGFloat = 40
            let spriteW = ceil(arm.length + padLeft + padRight)
            let spriteH = halfHeight * 2

            let cgImage = renderArmSprite(
                arm: arm,
                size: CGSize(width: spriteW, height: spriteH),
                pivotInSprite: CGPoint(x: padLeft, y: halfHeight),
                scale: scale
            )

            let layer = CALayer()
            layer.contents = cgImage
            layer.contentsScale = scale
            layer.bounds = CGRect(x: 0, y: 0, width: spriteW, height: spriteH)
            // Anchor point exactly at the pivot hub!
            layer.anchorPoint = CGPoint(x: padLeft / spriteW, y: halfHeight / spriteH)
            layer.position = arm.pivot
            layer.zPosition = 25
            layer.isHidden = true

            rootLayer.addSublayer(layer)
            armLayers.append(layer)
        }
    }

    /// Pre-renders the detailed multi-part car wiper arm ONCE into a Retina CGImage.
    private func renderArmSprite(arm: WiperArmGeometry, size: CGSize, pivotInSprite: CGPoint, scale: CGFloat) -> CGImage? {
        let pxW = Int(size.width * scale)
        let pxH = Int(size.height * scale)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        // Flip to top-left origin and apply Retina scale
        ctx.translateBy(x: 0, y: CGFloat(pxH))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: pivotInSprite.x, y: pivotInSprite.y)

        let L = arm.length
        let bStart = L * arm.bladeStartRatio
        let bEnd = L * arm.bladeEndRatio
        let bMid = (bStart + bEnd) * 0.5
        let bLen = bEnd - bStart
        let s = arm.bendSign

        // 1. Soft cast shadow baked ONCE into sprite (zero per-frame blur cost!)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 7 * s), blur: 10, color: NSColor(calibratedWhite: 0, alpha: 0.45).cgColor)
        ctx.setStrokeColor(NSColor(calibratedWhite: 0.05, alpha: 0.85).cgColor)
        ctx.setLineWidth(9)
        ctx.setLineCap(.round)
        ctx.move(to: .zero)
        ctx.addLine(to: CGPoint(x: bMid, y: -9 * s))
        ctx.strokePath()
        ctx.setLineWidth(8)
        ctx.move(to: CGPoint(x: bStart, y: 0))
        ctx.addQuadCurve(to: CGPoint(x: bEnd, y: 0), control: CGPoint(x: bMid, y: -3.5 * s))
        ctx.strokePath()
        ctx.restoreGState()

        // 2. Graphite rubber squeegee lip
        ctx.saveGState()
        ctx.setStrokeColor(NSColor(calibratedRed: 0.035, green: 0.05, blue: 0.08, alpha: 1.0).cgColor)
        ctx.setLineWidth(4.8)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: bStart + 2, y: 2.5 * s))
        ctx.addQuadCurve(to: CGPoint(x: bEnd - 2, y: 2.5 * s), control: CGPoint(x: bMid, y: -0.6 * s))
        ctx.strokePath()

        ctx.setStrokeColor(NSColor(calibratedRed: 0.73, green: 0.90, blue: 0.99, alpha: 0.28).cgColor)
        ctx.setLineWidth(1.0)
        ctx.move(to: CGPoint(x: bStart + 8, y: 3.8 * s))
        ctx.addQuadCurve(to: CGPoint(x: bEnd - 8, y: 3.8 * s), control: CGPoint(x: bMid, y: 0.9 * s))
        ctx.strokePath()
        ctx.restoreGState()

        // 3. Curved aerodynamic blade spine + end caps + articulated pressure claws
        ctx.saveGState()
        ctx.setStrokeColor(NSColor(calibratedRed: 0.11, green: 0.14, blue: 0.19, alpha: 1.0).cgColor)
        ctx.setLineWidth(8.0)
        ctx.setLineCap(.butt)
        ctx.move(to: CGPoint(x: bStart + 5, y: 0))
        ctx.addQuadCurve(to: CGPoint(x: bEnd - 5, y: 0), control: CGPoint(x: bMid, y: -3.8 * s))
        ctx.strokePath()

        // Aero wind-spoiler ridge highlight
        ctx.setStrokeColor(NSColor(calibratedRed: 0.80, green: 0.84, blue: 0.90, alpha: 0.30).cgColor)
        ctx.setLineWidth(1.3)
        ctx.move(to: CGPoint(x: bStart + 12, y: -2.4 * s))
        ctx.addQuadCurve(to: CGPoint(x: bEnd - 12, y: -2.4 * s), control: CGPoint(x: bMid, y: -5.8 * s))
        ctx.strokePath()

        // Molded aerodynamic end caps
        for ex in [bStart + 2, bEnd - 2] {
            let capRect = CGRect(x: ex - 5.5, y: -4.4, width: 11, height: 8.8)
            let capPath = CGPath(roundedRect: capRect, cornerWidth: 3, cornerHeight: 3, transform: nil)
            ctx.addPath(capPath)
            ctx.setFillColor(NSColor(calibratedRed: 0.09, green: 0.11, blue: 0.15, alpha: 1.0).cgColor)
            ctx.fillPath()
            ctx.addPath(capPath)
            ctx.setStrokeColor(NSColor(calibratedRed: 0.58, green: 0.64, blue: 0.72, alpha: 0.34).cgColor)
            ctx.setLineWidth(0.9)
            ctx.strokePath()
        }

        // Articulated pressure claws + rivets
        for f: CGFloat in [0.16, 0.34, 0.66, 0.84] {
            let cx = bStart + bLen * f
            let archY = -sin(f * .pi) * 3.5 * s
            let clawRect = CGRect(x: cx - 6, y: archY - 4.2, width: 12, height: 7.4)
            let clawPath = CGPath(roundedRect: clawRect, cornerWidth: 2, cornerHeight: 2, transform: nil)
            ctx.addPath(clawPath)
            ctx.setFillColor(NSColor(calibratedRed: 0.15, green: 0.18, blue: 0.24, alpha: 1.0).cgColor)
            ctx.fillPath()

            let rivet = CGRect(x: cx - 1.3, y: archY - 0.8 * s - 1.3, width: 2.6, height: 2.6)
            ctx.setFillColor(NSColor(calibratedRed: 0.62, green: 0.68, blue: 0.76, alpha: 1.0).cgColor)
            ctx.fillEllipse(in: rivet)
        }

        // Secondary arched bridge arms
        ctx.setStrokeColor(NSColor(calibratedRed: 0.11, green: 0.13, blue: 0.17, alpha: 1.0).cgColor)
        ctx.setLineWidth(3.0)
        ctx.move(to: CGPoint(x: bStart + bLen * 0.16, y: -2.8 * s))
        ctx.addQuadCurve(to: CGPoint(x: bMid - 12, y: -6.8 * s), control: CGPoint(x: bStart + bLen * 0.33, y: -8.6 * s))
        ctx.move(to: CGPoint(x: bEnd - bLen * 0.16, y: -2.8 * s))
        ctx.addQuadCurve(to: CGPoint(x: bMid + 12, y: -6.8 * s), control: CGPoint(x: bEnd - bLen * 0.33, y: -8.6 * s))
        ctx.strokePath()
        ctx.restoreGState()

        // 4. Articulated Stamped-Steel Wiper Arm
        let hingeX = L * 0.19
        let bendX = L * 0.44
        let armOffset = -13 * s

        ctx.saveGState()
        ctx.setStrokeColor(NSColor(calibratedRed: 0.08, green: 0.10, blue: 0.13, alpha: 1.0).cgColor)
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

        // Tapered cast-metal lower arm
        let lowerPath = CGMutablePath()
        lowerPath.move(to: CGPoint(x: -5, y: -8.8))
        lowerPath.addLine(to: CGPoint(x: hingeX + 5, y: -5.4))
        lowerPath.addLine(to: CGPoint(x: hingeX + 5, y: 5.4))
        lowerPath.addLine(to: CGPoint(x: -5, y: 8.8))
        lowerPath.closeSubpath()

        ctx.saveGState()
        ctx.addPath(lowerPath)
        ctx.clip()
        if let grad = CGGradient(colorsSpace: cs, colors: [
            NSColor(calibratedRed: 0.24, green: 0.28, blue: 0.34, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.11, green: 0.13, blue: 0.17, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.05, green: 0.07, blue: 0.09, alpha: 1).cgColor
        ] as CFArray, locations: [0, 0.5, 1]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: -9), end: CGPoint(x: 0, y: 9), options: [])
        }
        ctx.restoreGState()

        ctx.addPath(lowerPath)
        ctx.setStrokeColor(NSColor(calibratedRed: 0.58, green: 0.64, blue: 0.72, alpha: 0.26).cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokePath()

        // Spring hinge knuckle + silver pivot pin
        let hingeRect = CGRect(x: hingeX - 6, y: -6.2, width: 13, height: 12.4)
        ctx.addPath(CGPath(roundedRect: hingeRect, cornerWidth: 3, cornerHeight: 3, transform: nil))
        ctx.setFillColor(NSColor(calibratedRed: 0.16, green: 0.19, blue: 0.25, alpha: 1.0).cgColor)
        ctx.fillPath()
        ctx.setFillColor(NSColor(calibratedRed: 0.80, green: 0.84, blue: 0.90, alpha: 1.0).cgColor)
        ctx.fillEllipse(in: CGRect(x: hingeX - 1.5, y: -2.0, width: 4.0, height: 4.0))
        ctx.restoreGState()

        // 5. Central J-Hook Adapter Clip
        ctx.saveGState()
        let clipY = -7.2 * s - (s > 0 ? 1.8 : 5.2)
        let clipRect = CGRect(x: bMid - 16, y: clipY, width: 32, height: 11)
        let clipPath = CGPath(roundedRect: clipRect, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil)
        ctx.addPath(clipPath)
        ctx.setFillColor(NSColor(calibratedRed: 0.12, green: 0.15, blue: 0.20, alpha: 1.0).cgColor)
        ctx.fillPath()
        ctx.addPath(clipPath)
        ctx.setStrokeColor(NSColor(calibratedRed: 0.58, green: 0.64, blue: 0.72, alpha: 0.36).cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokePath()
        let tabRect = CGRect(x: bMid - 6, y: clipY + 3, width: 12, height: 4.5)
        ctx.addPath(CGPath(roundedRect: tabRect, cornerWidth: 1.2, cornerHeight: 1.2, transform: nil))
        ctx.setFillColor(NSColor(calibratedRed: 0.22, green: 0.26, blue: 0.34, alpha: 1.0).cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        // 6. Cowl Pivot Hub & Bolt Cap
        ctx.saveGState()
        ctx.setFillColor(NSColor(calibratedRed: 0.04, green: 0.05, blue: 0.08, alpha: 1.0).cgColor)
        ctx.fillEllipse(in: CGRect(x: -15.5, y: -15.5, width: 31, height: 31))

        if let radGrad = CGGradient(colorsSpace: cs, colors: [
            NSColor(calibratedRed: 0.30, green: 0.36, blue: 0.44, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.12, green: 0.15, blue: 0.20, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.05, green: 0.06, blue: 0.09, alpha: 1).cgColor
        ] as CFArray, locations: [0, 0.55, 1]) {
            ctx.saveGState()
            ctx.addEllipse(in: CGRect(x: -12, y: -12, width: 24, height: 24))
            ctx.clip()
            ctx.drawRadialGradient(radGrad, startCenter: CGPoint(x: -3, y: -3), startRadius: 1,
                                   endCenter: .zero, endRadius: 12.5, options: [])
            ctx.restoreGState()
        }
        ctx.setStrokeColor(NSColor(calibratedRed: 0.78, green: 0.82, blue: 0.88, alpha: 0.35).cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokeEllipse(in: CGRect(x: -12, y: -12, width: 24, height: 24))

        ctx.setFillColor(NSColor(calibratedRed: 0.06, green: 0.08, blue: 0.11, alpha: 1.0).cgColor)
        ctx.fillEllipse(in: CGRect(x: -5.5, y: -5.5, width: 11, height: 11))
        ctx.setStrokeColor(NSColor(calibratedRed: 0.58, green: 0.64, blue: 0.72, alpha: 0.36).cgColor)
        ctx.setLineWidth(0.9)
        ctx.strokeEllipse(in: CGRect(x: -5.5, y: -5.5, width: 11, height: 11))
        ctx.restoreGState()

        return ctx.makeImage()
    }
}

final class WiperOverlayWindowController {
    let window: NSWindow
    let canvasView: WiperCanvasView

    init() {
        let screenFrame = NSScreen.screens.first?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        canvasView = WiperCanvasView(frame: NSRect(origin: .zero, size: screenFrame.size))

        window = NSWindow(
            contentRect: screenFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = canvasView
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        applyLayerMode(.desktop)
    }

    func applyLayerMode(_ mode: WiperLayerMode) {
        switch mode {
        case .desktop:
            let desktopIconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
            window.level = NSWindow.Level(rawValue: desktopIconLevel + 1)
        case .floating:
            window.level = .floating
        }
    }

    func showOnPrimaryScreen(layerMode: WiperLayerMode) {
        if let screen = NSScreen.screens.first {
            window.setFrame(screen.frame, display: false)
            canvasView.frame = NSRect(origin: .zero, size: screen.frame.size)
        }
        applyLayerMode(layerMode)
        window.orderFrontRegardless()
    }

    func hide() {
        window.orderOut(nil)
    }

    func updateAndRedraw(_ state: WiperRenderState) {
        canvasView.update(state: state)
    }
}
