import Foundation
import AppKit
import Combine
import Carbon

enum WiperAnimationPhase {
    case idle
    case emerging
    case wiping
    case retracting
}

final class WiperEngine: ObservableObject {
    let settings: AppSettings
    let finderService = FinderDesktopService()
    let soundEngine = SoundEngine()
    let overlayController = WiperOverlayWindowController()

    @Published var isActive: Bool = false
    @Published var iconCount: Int = 0
    @Published var dirtCount: Int = 0
    @Published var permissionStatus: FinderPermissionStatus = .unknown
    @Published var desktopSortWarning: String? = nil
    @Published var canUndo: Bool = false
    @Published var lastStatusMessage: String = "就绪"

    private var icons: [DesktopIconItem] = []
    private var undoStack: [IconSnapshot] = []

    private var phase: WiperAnimationPhase = .idle
    private var emergeProgress: CGFloat = 0
    private var sweepPhase: CGFloat = 0
    private var cyclesLeft: Int = 0
    private var alignAnimationRemaining: TimeInterval = 0

    private var renderState = WiperRenderState()
    private var frameTimer: Timer?
    private var scheduleTimer: Timer?
    private var dirtTimer: DispatchSourceTimer?
    private var appNapActivity: NSObjectProtocol?
    private var lastFrameTime: CFTimeInterval = 0
    private var lastFinderSyncTime: CFTimeInterval = 0
    private var lastPopSoundTime: CFTimeInterval = 0

    private var cancellables = Set<AnyCancellable>()
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    init(settings: AppSettings) {
        self.settings = settings
        // Prevent macOS App Nap from suspending our menu-bar background timers (while still allowing Mac sleep)
        self.appNapActivity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "DeskWiper background wiper & dirt timers"
        )
        bindSettings()
        refreshDesktopState()
        configureScheduleTimer()
        configureDirtTimer(initialDelay: true)
        registerGlobalHotKey()
    }

    deinit {
        frameTimer?.invalidate()
        scheduleTimer?.invalidate()
        dirtTimer?.cancel()
        if let act = appNapActivity {
            ProcessInfo.processInfo.endActivity(act)
        }
        if let hk = hotKeyRef { UnregisterEventHotKey(hk) }
        if let eh = eventHandlerRef { RemoveEventHandler(eh) }
    }

    private func bindSettings() {
        soundEngine.isEnabled = settings.soundEnabled
        soundEngine.volume = Float(settings.soundVolume)

        settings.$soundEnabled.sink { [weak self] val in
            self?.soundEngine.isEnabled = val
        }.store(in: &cancellables)

        settings.$soundVolume.sink { [weak self] val in
            self?.soundEngine.volume = Float(val)
        }.store(in: &cancellables)

        settings.$gear.sink { [weak self] _ in
            self?.configureScheduleTimer()
        }.store(in: &cancellables)

        settings.$intermittentMinutes.sink { [weak self] _ in
            self?.configureScheduleTimer()
        }.store(in: &cancellables)

        settings.$layerMode.sink { [weak self] mode in
            self?.overlayController.applyLayerMode(mode)
        }.store(in: &cancellables)

        settings.$runMode.sink { [weak self] mode in
            guard let self = self, !self.isActive else { return }
            if mode == .fun {
                self.lastStatusMessage = "纯娱乐模式 · 不改动真实桌面"
            } else {
                self.refreshDesktopState()
            }
        }.store(in: &cancellables)

        settings.$dirtEnabled.dropFirst().sink { [weak self] enabled in
            guard let self = self else { return }
            if enabled {
                self.configureDirtTimer(initialDelay: true)
            } else {
                self.clearAllDirt()
            }
        }.store(in: &cancellables)

        settings.$dirtFrequency.dropFirst().sink { [weak self] _ in
            self?.configureDirtTimer(initialDelay: false)
        }.store(in: &cancellables)
    }

    // MARK: - Public Actions

    func refreshDesktopState() {
        desktopSortWarning = finderService.checkDesktopAutoSortWarning()
        finderService.fetchDesktopIcons { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let items):
                self.iconCount = items.count
                self.permissionStatus = .authorized
                if !self.isActive {
                    self.icons = items
                    self.lastStatusMessage = "已识别 \(items.count) 个桌面图标"
                }
            case .failure(let error):
                self.permissionStatus = .denied(error.localizedDescription)
                self.lastStatusMessage = "需要授予 Finder 自动化权限"
            }
        }
    }

    func triggerManualWipe(cycles: Int = 1, withSpray: Bool = false) {
        startWipeSequence(cycles: cycles, withSpray: withSpray)
    }

    func spawnDirtSpots(count: Int = 1) {
        let maxDirt = 18
        guard renderState.dirtSpots.count < maxDirt else { return }

        let screen = NSScreen.screens.first
        let size = screen?.frame.size ?? CGSize(width: 1440, height: 900)
        let safeRect = computeSafeDesktopRect(screen: screen)
        let startArms = computeWiperArms(t: 0, emerge: 1.0, size: size)
        let endArms = computeWiperArms(t: 1, emerge: 1.0, size: size)
        guard !startArms.isEmpty else { return }

        let toAdd = min(count, maxDirt - renderState.dirtSpots.count)
        for _ in 0..<toAdd {
            let armIdx = Int.random(in: 0..<startArms.count)
            let a0 = startArms[armIdx]
            let a1 = endArms[armIdx]

            // Pick a random point guaranteed to lie inside the wiper blade's swept arc
            let minA = min(a0.angle, a1.angle) + 0.06
            let maxA = max(a0.angle, a1.angle) - 0.06
            let angle = CGFloat.random(in: minA...max(minA, maxA))
            let ratio = CGFloat.random(in: (a0.bladeStartRatio + 0.08)...(a0.bladeEndRatio - 0.04))
            let dist = a0.length * ratio

            let rawX = a0.pivot.x + cos(angle) * dist
            let rawY = a0.pivot.y + sin(angle) * dist
            let x = max(safeRect.minX, min(safeRect.maxX, rawX))
            let y = max(safeRect.minY, min(safeRect.maxY, rawY))

            let kind = randomDirtKind()
            let radius: CGFloat
            switch kind {
            case .dust: radius = CGFloat.random(in: 24...42)
            case .mud: radius = CGFloat.random(in: 16...28)
            case .leaf: radius = CGFloat.random(in: 18...26)
            case .birdDrop: radius = CGFloat.random(in: 18...25)
            case .bug: radius = CGFloat.random(in: 9...14)
            }

            let spot = DirtSpotState(
                id: "dirt_\(UUID().uuidString)",
                kind: kind,
                x: x,
                y: y,
                radius: radius,
                rotation: kind == .birdDrop ? CGFloat.random(in: -0.18...0.18) : CGFloat.random(in: 0...(.pi * 2)),
                seed: UInt64.random(in: 1...UInt64.max),
                opacity: 1.0
            )
            renderState.dirtSpots.append(spot)
        }

        dirtCount = renderState.dirtSpots.count
        overlayController.showOnPrimaryScreen(layerMode: settings.layerMode)
        overlayController.updateAndRedraw(renderState)
    }

    func clearAllDirt() {
        dirtTimer?.cancel()
        dirtTimer = nil
        renderState.dirtSpots.removeAll()
        dirtCount = 0
        overlayController.updateAndRedraw(renderState)
        if phase == .idle {
            overlayController.hide()
        }
    }

    private func configureDirtTimer(initialDelay: Bool = false) {
        dirtTimer?.cancel()
        dirtTimer = nil
        guard settings.dirtEnabled else { return }
        scheduleNextDirtTick(initialDelay: initialDelay)
    }

    private func scheduleNextDirtTick(initialDelay: Bool = false) {
        dirtTimer?.cancel()
        dirtTimer = nil
        guard settings.dirtEnabled else { return }

        let delay: TimeInterval
        if initialDelay {
            delay = TimeInterval.random(in: 5...10)
        } else {
            delay = TimeInterval.random(in: settings.dirtFrequency.delayRange)
        }

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + delay, leeway: .milliseconds(250))
        timer.setEventHandler { [weak self] in
            guard let self = self, self.settings.dirtEnabled else { return }
            if self.phase == .idle {
                self.spawnDirtSpots(count: Int.random(in: 1...2))
            }
            self.scheduleNextDirtTick(initialDelay: false)
        }
        timer.resume()
        dirtTimer = timer
    }

    private func randomDirtKind() -> DirtKind {
        let roll = Double.random(in: 0..<1)
        if roll < 0.30 { return .dust }
        if roll < 0.58 { return .mud }
        if roll < 0.80 { return .leaf }
        if roll < 0.92 { return .bug }
        return .birdDrop
    }

    func undoLastWipe() {
        guard let snapshot = undoStack.popLast() else { return }
        canUndo = !undoStack.isEmpty
        let updates = snapshot.positions.map { (name: $0.key, point: $0.value) }
        lastStatusMessage = "正在恢复原位..."
        finderService.updateIconPositions(updates, force: true) { [weak self] in
            self?.refreshDesktopState()
        }
    }

    // MARK: - Auto Schedule & Idle Detection

    private func configureScheduleTimer() {
        scheduleTimer?.invalidate()
        scheduleTimer = nil

        guard let interval = settings.gear.intervalSeconds(intermittentMinutes: settings.intermittentMinutes) else {
            return
        }

        scheduleTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.handleScheduledTick()
        }
        RunLoop.main.add(scheduleTimer!, forMode: .common)
    }

    private func handleScheduledTick() {
        guard !isActive else { return }
        if settings.onlyWhenIdle {
            let idleSeconds = currentSystemIdleSeconds()
            guard idleSeconds >= Double(settings.idleThresholdSeconds) else {
                return
            }
        }
        startWipeSequence(cycles: 1, withSpray: false)
    }

    private func currentSystemIdleSeconds() -> Double {
        let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]
        let minIdle = types.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
        return minIdle
    }

    // MARK: - Global Hotkey (Cmd + Shift + W)

    private func registerGlobalHotKey() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData -> OSStatus in
            guard let userData = userData else { return noErr }
            let engine = Unmanaged<WiperEngine>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async {
                engine.triggerManualWipe(cycles: 1, withSpray: false)
            }
            return noErr
        }, 1, &eventType, selfPtr, &eventHandlerRef)

        let hotKeyID = EventHotKeyID(signature: OSType(0x44575052), id: 1) // 'DWPR'
        // Virtual key code 13 = 'W' on macOS US keyboard
        RegisterEventHotKey(UInt32(kVK_ANSI_W), UInt32(cmdKey | shiftKey), hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    // MARK: - Wipe Lifecycle

    private func startWipeSequence(cycles: Int, withSpray: Bool) {
        if phase != .idle {
            cyclesLeft = max(cyclesLeft, cycles)
            if withSpray { spawnSpray() }
            if phase == .retracting { phase = .emerging }
            return
        }

        // Pure Fun Mode: overlay GPU virtual icons directly on top of existing desktop icons
        // with transparent background (zero Screen Recording permission, never alters wallpaper!).
        if settings.runMode == .fun {
            lastStatusMessage = "纯娱乐刮扫中..."
            finderService.fetchDesktopIcons { [weak self] result in
                guard let self = self else { return }
                let safeRect = self.computeSafeDesktopRect(screen: NSScreen.screens.first)
                let desktopDir = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first

                let virtualIcons: [FunIconState]
                if case .success(let fetchedIcons) = result, !fetchedIcons.isEmpty {
                    self.permissionStatus = .authorized
                    self.iconCount = fetchedIcons.count
                    virtualIcons = fetchedIcons.map { item in
                        let path = desktopDir?.appendingPathComponent(item.id).path
                        return FunIconState(
                            id: "fun_\(item.id)",
                            displayName: item.id,
                            filePath: path,
                            originX: item.x,
                            originY: item.y,
                            x: item.x,
                            y: item.y,
                            opacity: 1.0,
                            hasBeenHit: false
                        )
                    }
                } else {
                    virtualIcons = self.spawnFallbackFunIcons(in: safeRect)
                }

                self.icons = []
                self.renderState.funIcons = virtualIcons
                self.renderState.wallpaperMaskOpacity = 0
                self.isActive = true
                self.phase = .emerging
                self.emergeProgress = 0
                self.sweepPhase = 0
                self.cyclesLeft = max(1, cycles)
                self.alignAnimationRemaining = 0.65

                self.overlayController.showOnPrimaryScreen(layerMode: self.settings.layerMode)
                if withSpray || (self.settings.waterEffectEnabled && Double.random(in: 0...1) < 0.4) {
                    self.spawnSpray()
                }
                self.startFrameLoop()
            }
            return
        }

        desktopSortWarning = finderService.checkDesktopAutoSortWarning()
        lastStatusMessage = "读取桌面图标..."

        finderService.fetchDesktopIcons { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let fetched):
                self.permissionStatus = .authorized
                self.icons = fetched
                self.iconCount = fetched.count
                self.saveUndoSnapshot(from: fetched)
            case .failure(let err):
                self.permissionStatus = .denied(err.localizedDescription)
                self.icons = []
            }

            self.renderState.funIcons = []
            self.renderState.wallpaperMaskOpacity = 0
            self.isActive = true
            self.lastStatusMessage = "正在刮扫..."
            self.phase = .emerging
            self.emergeProgress = 0
            self.sweepPhase = 0
            self.cyclesLeft = max(1, cycles)
            self.alignAnimationRemaining = 0

            self.overlayController.showOnPrimaryScreen(layerMode: self.settings.layerMode)
            if withSpray || (self.settings.waterEffectEnabled && Double.random(in: 0...1) < 0.35) {
                self.spawnSpray()
            }
            self.startFrameLoop()
        }
    }

    private func spawnFallbackFunIcons(in safeRect: CGRect) -> [FunIconState] {
        let fm = FileManager.default
        var entries: [(name: String, path: String?)] = []
        if let desktopURL = fm.urls(for: .desktopDirectory, in: .userDomainMask).first,
           let urls = try? fm.contentsOfDirectory(at: desktopURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            entries = urls.prefix(24).map { ($0.lastPathComponent, $0.path) }
        }
        if entries.isEmpty {
            let fallback = ["设计稿.fig", "项目文档", "截屏.png", "复盘.key", "发票.pdf", "灵感素材", "备忘录.md", "音乐.mp3", "视频.mov", "代码.swift"]
            entries = fallback.map { ($0, nil) }
        }

        let rowStep: CGFloat = 112
        let colStep: CGFloat = 122
        let maxRows = max(2, Int(floor(safeRect.height / rowStep)) + 1)

        return entries.enumerated().map { idx, entry in
            let col = idx / maxRows
            let row = idx % maxRows
            let x = safeRect.maxX - CGFloat(col) * colStep
            let y = safeRect.minY + CGFloat(row) * rowStep
            return FunIconState(
                id: "fun_\(idx)_\(entry.name)",
                displayName: entry.name,
                filePath: entry.path,
                originX: x,
                originY: y,
                x: x,
                y: y,
                opacity: 1.0
            )
        }
    }

    private func saveUndoSnapshot(from items: [DesktopIconItem]) {
        guard !items.isEmpty else { return }
        var map: [String: CGPoint] = [:]
        for item in items {
            map[item.id] = item.position
        }
        undoStack.append(IconSnapshot(timestamp: Date(), positions: map))
        if undoStack.count > 10 {
            undoStack.removeFirst()
        }
        canUndo = true
    }

    private func startFrameLoop() {
        frameTimer?.invalidate()
        lastFrameTime = CACurrentMediaTime()
        lastFinderSyncTime = lastFrameTime

        frameTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tickFrame()
        }
        RunLoop.main.add(frameTimer!, forMode: .common)
    }

    private func stopFrameLoop() {
        frameTimer?.invalidate()
        frameTimer = nil
        renderState.funIcons.removeAll()
        renderState.wallpaperMaskOpacity = 0
        renderState.emerge = 0
        renderState.isWiping = false
        overlayController.updateAndRedraw(renderState)
        if renderState.dirtSpots.isEmpty {
            overlayController.hide()
        }
        isActive = false
        if settings.runMode == .fun {
            lastStatusMessage = "纯娱乐模式 · 不改动真实桌面"
        } else {
            lastStatusMessage = "已识别 \(iconCount) 个桌面图标"
        }
    }

    // MARK: - 60fps Frame Tick & Physics

    private func tickFrame() {
        let now = CACurrentMediaTime()
        let dt = CGFloat(min(0.05, max(0.001, now - lastFrameTime)))
        lastFrameTime = now

        let screen = NSScreen.screens.first
        let screenSize = screen?.frame.size ?? CGSize(width: 1440, height: 900)
        let safeRect = computeSafeDesktopRect(screen: screen)

        // Update spray particles
        for i in stride(from: renderState.sprayParticles.count - 1, through: 0, by: -1) {
            renderState.sprayParticles[i].x += renderState.sprayParticles[i].vx * (dt * 60)
            renderState.sprayParticles[i].y += renderState.sprayParticles[i].vy * (dt * 60)
            renderState.sprayParticles[i].vy += 0.24 * (dt * 60)
            renderState.sprayParticles[i].life -= 0.024 * (dt * 60)
            if renderState.sprayParticles[i].life <= 0 {
                renderState.sprayParticles.remove(at: i)
            }
        }

        // Fade squeegee arcs smoothly
        for i in 0..<renderState.squeegeeArcs.count {
            if phase != .wiping {
                renderState.squeegeeArcs[i].alpha = max(0, renderState.squeegeeArcs[i].alpha - 0.025 * (dt * 60))
            }
        }
        if phase == .retracting && renderState.squeegeeArcs.allSatisfy({ $0.alpha <= 0.01 }) {
            renderState.squeegeeArcs.removeAll()
        }

        // State machine
        var sweepT: CGFloat = 0
        var isSweepingOut = false

        switch phase {
        case .idle:
            break
        case .emerging:
            emergeProgress = min(1.0, emergeProgress + dt * 3.8)
            if emergeProgress >= 1.0 {
                phase = .wiping
                sweepPhase = 0.001
                soundEngine.playWiperWhoosh()
            }
        case .wiping:
            let speed = CGFloat(2.0 / max(0.5, settings.sweepDuration))
            sweepPhase += dt * speed
            if sweepPhase <= 1.0 {
                sweepT = sweepPhase
                isSweepingOut = true
            } else if sweepPhase <= 2.0 {
                sweepT = 2.0 - sweepPhase
                isSweepingOut = false
            } else {
                cyclesLeft -= 1
                if cyclesLeft > 0 {
                    sweepPhase = 0.001
                    soundEngine.playWiperWhoosh()
                } else {
                    sweepPhase = 0
                    phase = .retracting
                    if settings.runMode == .fun {
                        alignAnimationRemaining = 0.65
                    } else if settings.organizeMode == .align {
                        computeEdgeAlignmentTargets(in: safeRect)
                        alignAnimationRemaining = 0.45
                    }
                    if settings.runMode == .real {
                        flushFinderPositions(force: true)
                    }
                }
            }
        case .retracting:
            emergeProgress = max(0.0, emergeProgress - dt * 3.4)
            if alignAnimationRemaining > 0 {
                alignAnimationRemaining -= TimeInterval(dt)
            }
            if emergeProgress <= 0.0 && alignAnimationRemaining <= 0 && renderState.squeegeeArcs.isEmpty && renderState.sprayParticles.isEmpty {
                // Snap every icon to its exact final aligned grid coordinate before the final Finder flush
                for i in 0..<icons.count {
                    if let tx = icons[i].targetX, let ty = icons[i].targetY {
                        icons[i].x = tx
                        icons[i].y = ty
                        icons[i].targetX = nil
                        icons[i].targetY = nil
                    }
                }
                renderState.waterDrops.removeAll()
                phase = .idle
                flushFinderPositions(force: true)
                stopFrameLoop()
                return
            }
        }

        let arms = computeWiperArms(t: sweepT, emerge: emergeProgress, size: screenSize)

        // Update single GPU squeegee arc per arm (zero overdraw!)
        if phase == .wiping && settings.waterEffectEnabled {
            let startArms = computeWiperArms(t: 0, emerge: 1.0, size: screenSize)
            if renderState.squeegeeArcs.count != arms.count {
                renderState.squeegeeArcs = arms.enumerated().map { idx, arm in
                    SqueegeeArcState(
                        pivot: arm.pivot,
                        rIn: arm.length * arm.bladeStartRatio,
                        rOut: arm.length * arm.bladeEndRatio,
                        aStart: startArms[idx].angle,
                        aEnd: arm.angle,
                        alpha: 0.48
                    )
                }
            } else {
                for (idx, arm) in arms.enumerated() {
                    renderState.squeegeeArcs[idx].pivot = arm.pivot
                    renderState.squeegeeArcs[idx].aStart = startArms[idx].angle
                    renderState.squeegeeArcs[idx].aEnd = arm.angle
                    renderState.squeegeeArcs[idx].alpha = 0.48
                }
            }
        }

        // Wipe away any virtual desktop dirt spots touched by the rubber wiper blade
        if phase == .wiping && !renderState.dirtSpots.isEmpty {
            var removedAny = false
            for arm in arms {
                for i in stride(from: renderState.dirtSpots.count - 1, through: 0, by: -1) {
                    let spot = renderState.dirtSpots[i]
                    let cp = closestPointOnBlade(px: spot.x, py: spot.y, arm: arm)
                    if hypot(spot.x - cp.x, spot.y - cp.y) < (spot.radius + 18) {
                        renderState.dirtSpots.remove(at: i)
                        removedAny = true
                    }
                }
            }
            if removedAny {
                dirtCount = renderState.dirtSpots.count
            }
        }

        // Step icon physics & water wiping
        if settings.runMode == .fun {
            stepFunIconPhysics(arms: arms, isSweepingOut: phase == .wiping && isSweepingOut, isRetracting: phase == .retracting, safeRect: safeRect, dt: dt, now: now)
        } else {
            stepPhysics(arms: arms, isSweepingOut: phase == .wiping && isSweepingOut, safeRect: safeRect, now: now)

            // Throttled Finder sync (~11 Hz so Finder stays responsive while wiper runs at 60fps on GPU)
            if now - lastFinderSyncTime >= 0.09 {
                lastFinderSyncTime = now
                flushFinderPositions(force: false)
            }
        }

        // Update canvas & draw
        renderState.arms = arms
        renderState.emerge = emergeProgress
        renderState.isWiping = (phase == .wiping)
        renderState.isSweepingOut = isSweepingOut
        overlayController.updateAndRedraw(renderState)
    }

    private func spawnSpray() {
        soundEngine.playSpray()
        let size = NSScreen.screens.first?.frame.size ?? CGSize(width: 1440, height: 900)
        let nozzles: [CGFloat] = [size.width * 0.34, size.width * 0.66]
        for nx in nozzles {
            for _ in 0..<32 {
                renderState.sprayParticles.append(SprayParticle(
                    x: nx + CGFloat.random(in: -10...10),
                    y: size.height - 48,
                    vx: CGFloat.random(in: -4.8...4.8),
                    vy: -CGFloat.random(in: 10...19),
                    life: 1.0,
                    size: CGFloat.random(in: 2.5...5.5)
                ))
            }
        }
        for _ in 0..<48 {
            renderState.waterDrops.append(WaterDroplet(
                x: CGFloat.random(in: size.width * 0.10...size.width * 0.90),
                y: CGFloat.random(in: 80...(size.height - 160)),
                radius: CGFloat.random(in: 3.0...7.0),
                alpha: CGFloat.random(in: 0.55...0.85)
            ))
        }
    }

    private func computeSafeDesktopRect(screen: NSScreen?) -> CGRect {
        guard let screen = screen else {
            return CGRect(x: 60, y: 60, width: 1320, height: 780)
        }
        let frame = screen.frame
        let visible = screen.visibleFrame
        let topInset = frame.maxY - visible.maxY
        let bottomInset = visible.minY - frame.minY
        let leftInset = visible.minX - frame.minX
        let rightInset = frame.maxX - visible.maxX

        let padX: CGFloat = 68
        let padY: CGFloat = 66
        let minX = leftInset + padX
        let maxX = max(minX + 100, frame.width - rightInset - padX)
        let minY = topInset + padY
        let maxY = max(minY + 100, frame.height - bottomInset - padY)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func computeWiperArms(t: CGFloat, emerge: CGFloat, size: CGSize) -> [WiperArmGeometry] {
        let W = size.width
        let H = size.height
        let s = 0.5 - 0.5 * cos(t * .pi)
        let ease = s * s * (3.0 - 2.0 * s) * 0.35 + s * 0.65
        let emergeEase = 1.0 - pow(1.0 - emerge, 3.0)
        let baseY = (H + 54) - emergeEase * 66 // slides smoothly from H+54 (hidden) up to H-12

        switch settings.wiperStyle {
        case .butterfly:
            let armLen = min(W * 0.48, H * 0.90)
            let leftStart: CGFloat = -0.05
            let leftEnd: CGFloat = -.pi * 0.56
            let rightStart: CGFloat = -.pi + 0.05
            let rightEnd: CGFloat = -.pi * 0.44
            return [
                WiperArmGeometry(
                    pivot: CGPoint(x: W * 0.09, y: baseY),
                    angle: leftStart + ease * (leftEnd - leftStart),
                    length: armLen,
                    bladeStartRatio: 0.22,
                    bladeEndRatio: 1.0,
                    pushDir: -1,
                    bendSign: 1
                ),
                WiperArmGeometry(
                    pivot: CGPoint(x: W * 0.91, y: baseY),
                    angle: rightStart + ease * (rightEnd - rightStart),
                    length: armLen,
                    bladeStartRatio: 0.22,
                    bladeEndRatio: 1.0,
                    pushDir: 1,
                    bendSign: -1
                )
            ]
        case .tandem:
            let armLen = min(W * 0.50, H * 0.90)
            let startA: CGFloat = -0.04
            let endA: CGFloat = -.pi * 0.86
            let a = startA + ease * (endA - startA)
            return [
                WiperArmGeometry(
                    pivot: CGPoint(x: W * 0.22, y: baseY),
                    angle: a,
                    length: armLen * 0.96,
                    bladeStartRatio: 0.22,
                    bladeEndRatio: 1.0,
                    pushDir: -1,
                    bendSign: 1
                ),
                WiperArmGeometry(
                    pivot: CGPoint(x: W * 0.56, y: baseY),
                    angle: a,
                    length: armLen * 0.96,
                    bladeStartRatio: 0.22,
                    bladeEndRatio: 1.0,
                    pushDir: -1,
                    bendSign: 1
                )
            ]
        case .single:
            let armLen = min(W * 0.52, H * 0.92)
            let startA: CGFloat = -0.05
            let endA: CGFloat = -.pi + 0.05
            let a = startA + ease * (endA - startA)
            return [
                WiperArmGeometry(
                    pivot: CGPoint(x: W * 0.50, y: baseY),
                    angle: a,
                    length: armLen,
                    bladeStartRatio: 0.22,
                    bladeEndRatio: 1.0,
                    pushDir: -1,
                    bendSign: 1
                )
            ]
        }
    }

    private func closestPointOnBlade(px: CGFloat, py: CGFloat, arm: WiperArmGeometry) -> CGPoint {
        let x1 = arm.pivot.x + cos(arm.angle) * (arm.length * arm.bladeStartRatio)
        let y1 = arm.pivot.y + sin(arm.angle) * (arm.length * arm.bladeStartRatio)
        let x2 = arm.pivot.x + cos(arm.angle) * (arm.length * arm.bladeEndRatio)
        let y2 = arm.pivot.y + sin(arm.angle) * (arm.length * arm.bladeEndRatio)
        let dx = x2 - x1
        let dy = y2 - y1
        let lenSq = dx * dx + dy * dy
        guard lenSq > 0.001 else { return CGPoint(x: x1, y: y1) }
        let t = max(0, min(1, ((px - x1) * dx + (py - y1) * dy) / lenSq))
        return CGPoint(x: x1 + t * dx, y: y1 + t * dy)
    }

    private func stepFunIconPhysics(arms: [WiperArmGeometry], isSweepingOut: Bool, isRetracting: Bool, safeRect: CGRect, dt: CGFloat, now: CFTimeInterval) {
        let step = dt * 60.0

        // Wipe away water droplets touched by blade
        if isSweepingOut {
            for arm in arms {
                let nx = -sin(arm.angle) * arm.pushDir
                let ny = cos(arm.angle) * arm.pushDir

                for i in stride(from: renderState.waterDrops.count - 1, through: 0, by: -1) {
                    let d = renderState.waterDrops[i]
                    let cp = closestPointOnBlade(px: d.x, py: d.y, arm: arm)
                    if hypot(d.x - cp.x, d.y - cp.y) < 22 {
                        renderState.waterDrops.remove(at: i)
                    }
                }

                // Launch & spin virtual icons with lively impulse!
                for i in 0..<renderState.funIcons.count {
                    let ic = renderState.funIcons[i]
                    let cp = closestPointOnBlade(px: ic.x, py: ic.y, arm: arm)
                    let dx = ic.x - cp.x
                    let dy = ic.y - cp.y
                    let dist = hypot(dx, dy)
                    let minDist = ic.radius + 16
                    if dist < minDist {
                        let push = (minDist - dist) + 4.0
                        renderState.funIcons[i].hasBeenHit = true
                        renderState.funIcons[i].x += nx * push * 0.9
                        renderState.funIcons[i].y += ny * push * 0.9
                        renderState.funIcons[i].vx += nx * 11.5 + CGFloat.random(in: -2.0...2.0)
                        renderState.funIcons[i].vy += ny * 11.5 + CGFloat.random(in: -2.0...2.0)
                        renderState.funIcons[i].angularVelocity += arm.pushDir * CGFloat.random(in: 0.08...0.22)
                        if now - lastPopSoundTime > 0.08 {
                            soundEngine.playIconPop()
                            lastPopSoundTime = now
                        }
                    }
                }
            }
        }

        // Integrate velocities, spin, bounce off screen edges, or spring back home on retract
        if isRetracting {
            // Smoothly boomerang every virtual icon back to its exact original real desktop position
            for i in 0..<renderState.funIcons.count {
                renderState.funIcons[i].vx *= 0.72
                renderState.funIcons[i].vy *= 0.72
                renderState.funIcons[i].angularVelocity = 0
                renderState.funIcons[i].x += (renderState.funIcons[i].originX - renderState.funIcons[i].x) * 0.22
                renderState.funIcons[i].y += (renderState.funIcons[i].originY - renderState.funIcons[i].y) * 0.22
                renderState.funIcons[i].angle *= 0.76
                if alignAnimationRemaining < 0.14 {
                    renderState.funIcons[i].x = renderState.funIcons[i].originX
                    renderState.funIcons[i].y = renderState.funIcons[i].originY
                    renderState.funIcons[i].angle = 0
                }
            }
            // Gently crossfade wallpaper mask off right at the end to reveal untouched real icons underneath
            if alignAnimationRemaining < 0.14 {
                renderState.wallpaperMaskOpacity = max(0, CGFloat(alignAnimationRemaining / 0.14))
            }
            return
        }

        renderState.wallpaperMaskOpacity = 1.0

        for i in 0..<renderState.funIcons.count {
            renderState.funIcons[i].opacity = 1.0
            // Keep untouched icons locked 1:1 on top of their exact real Finder positions until hit!
            guard renderState.funIcons[i].hasBeenHit else { continue }

            renderState.funIcons[i].x += renderState.funIcons[i].vx * step
            renderState.funIcons[i].y += renderState.funIcons[i].vy * step
            renderState.funIcons[i].angle += renderState.funIcons[i].angularVelocity * step

            // Gentle drag
            renderState.funIcons[i].vx *= pow(0.96, step)
            renderState.funIcons[i].vy *= pow(0.96, step)
            renderState.funIcons[i].angularVelocity *= pow(0.965, step)

            // Playful wall bounce (within visible screen bounds)
            let bounceMinX = max(36, safeRect.minX - 24)
            let bounceMaxX = min(safeRect.maxX + 24, (NSScreen.screens.first?.frame.width ?? 1920) - 36)
            let bounceMinY = max(48, safeRect.minY - 24)
            let bounceMaxY = safeRect.maxY

            if renderState.funIcons[i].x < bounceMinX {
                renderState.funIcons[i].x = bounceMinX
                renderState.funIcons[i].vx = abs(renderState.funIcons[i].vx) * 0.72
            } else if renderState.funIcons[i].x > bounceMaxX {
                renderState.funIcons[i].x = bounceMaxX
                renderState.funIcons[i].vx = -abs(renderState.funIcons[i].vx) * 0.72
            }
            if renderState.funIcons[i].y < bounceMinY {
                renderState.funIcons[i].y = bounceMinY
                renderState.funIcons[i].vy = abs(renderState.funIcons[i].vy) * 0.72
            } else if renderState.funIcons[i].y > bounceMaxY {
                renderState.funIcons[i].y = bounceMaxY
                renderState.funIcons[i].vy = -abs(renderState.funIcons[i].vy) * 0.72
            }
        }

        // Elastic icon-to-icon collisions (only when at least one icon is moving!)
        let minSep: CGFloat = 68
        for i in 0..<renderState.funIcons.count {
            for j in (i + 1)..<renderState.funIcons.count {
                guard renderState.funIcons[i].hasBeenHit || renderState.funIcons[j].hasBeenHit else { continue }
                let dx = renderState.funIcons[j].x - renderState.funIcons[i].x
                let dy = renderState.funIcons[j].y - renderState.funIcons[i].y
                let d = hypot(dx, dy)
                if d > 0.01 && d < minSep {
                    renderState.funIcons[i].hasBeenHit = true
                    renderState.funIcons[j].hasBeenHit = true
                    let nx = dx / d
                    let ny = dy / d
                    let overlap = (minSep - d) * 0.45
                    renderState.funIcons[i].x -= nx * overlap
                    renderState.funIcons[i].y -= ny * overlap
                    renderState.funIcons[j].x += nx * overlap
                    renderState.funIcons[j].y += ny * overlap
                    renderState.funIcons[i].vx -= nx * 0.8
                    renderState.funIcons[i].vy -= ny * 0.8
                    renderState.funIcons[j].vx += nx * 0.8
                    renderState.funIcons[j].vy += ny * 0.8
                }
            }
        }
    }

    private func stepPhysics(arms: [WiperArmGeometry], isSweepingOut: Bool, safeRect: CGRect, now: CFTimeInterval) {
        if isSweepingOut {
            for arm in arms {
                let nx = -sin(arm.angle) * arm.pushDir
                let ny = cos(arm.angle) * arm.pushDir

                // Wipe away water droplets touched by blade
                for i in stride(from: renderState.waterDrops.count - 1, through: 0, by: -1) {
                    let d = renderState.waterDrops[i]
                    let cp = closestPointOnBlade(px: d.x, py: d.y, arm: arm)
                    if hypot(d.x - cp.x, d.y - cp.y) < 22 {
                        renderState.waterDrops.remove(at: i)
                    }
                }

                // Push real desktop icons along blade normal
                for i in 0..<icons.count {
                    let cp = closestPointOnBlade(px: icons[i].x, py: icons[i].y, arm: arm)
                    let dx = icons[i].x - cp.x
                    let dy = icons[i].y - cp.y
                    let dist = hypot(dx, dy)
                    let minDist = icons[i].radius + 18
                    if dist < minDist {
                        let push = (minDist - dist) + 5.0
                        icons[i].x += nx * push * 0.88 + (dist > 0.1 ? (dx / dist) * push * 0.25 : 0)
                        icons[i].y += ny * push * 0.88 + (dist > 0.1 ? (dy / dist) * push * 0.25 : 0)
                        if now - lastPopSoundTime > 0.095 {
                            soundEngine.playIconPop()
                            lastPopSoundTime = now
                        }
                    }
                }
            }

            // Soft icon-to-icon repulsion so icons don't collapse onto one exact pixel
            let minSep = CGFloat(max(58, settings.gridSpacing * 0.78))
            for i in 0..<icons.count {
                for j in (i + 1)..<icons.count {
                    let dx = icons[j].x - icons[i].x
                    let dy = icons[j].y - icons[i].y
                    let d = hypot(dx, dy)
                    if d > 0.01 && d < minSep {
                        let overlap = (minSep - d) * 0.22
                        let ox = (dx / d) * overlap
                        let oy = (dy / d) * overlap
                        icons[i].x -= ox
                        icons[i].y -= oy
                        icons[j].x += ox
                        icons[j].y += oy
                    }
                }
            }
        }

        // Smooth edge-alignment glide & safe-area clamping
        for i in 0..<icons.count {
            if let tx = icons[i].targetX, let ty = icons[i].targetY {
                icons[i].x += (tx - icons[i].x) * 0.22
                icons[i].y += (ty - icons[i].y) * 0.22
                if hypot(tx - icons[i].x, ty - icons[i].y) < 1.0 {
                    icons[i].x = tx
                    icons[i].y = ty
                    icons[i].targetX = nil
                    icons[i].targetY = nil
                }
            }
            icons[i].x = max(safeRect.minX, min(safeRect.maxX, icons[i].x))
            icons[i].y = max(safeRect.minY, min(safeRect.maxY, icons[i].y))
        }
    }

    private func computeEdgeAlignmentTargets(in safeRect: CGRect) {
        let rowStep = CGFloat(max(96, settings.gridSpacing))
        let colStep = rowStep + 14 // Extra horizontal room so 2-line filenames never overlap
        let maxRows = max(2, Int(floor(safeRect.height / rowStep)) + 1)

        // Sort neatly by name (natural Finder order) so organized columns look clean and predictable
        let nameSorted = icons.indices.sorted {
            icons[$0].id.localizedStandardCompare(icons[$1].id) == .orderedAscending
        }

        if settings.wiperStyle == .butterfly {
            // Split cleanly into balanced left & right edge columns, leaving the center wallpaper clear
            let midX = safeRect.midX
            var leftIndices = nameSorted.filter { icons[$0].x < midX }
            var rightIndices = nameSorted.filter { icons[$0].x >= midX }

            // If nearly all icons started on one side, still split evenly across both sides for a crisp butterfly look
            if leftIndices.isEmpty || rightIndices.isEmpty {
                let half = (nameSorted.count + 1) / 2
                leftIndices = Array(nameSorted.prefix(half))
                rightIndices = Array(nameSorted.dropFirst(half))
            }

            for (pos, idx) in leftIndices.enumerated() {
                let col = pos / maxRows
                let row = pos % maxRows
                icons[idx].targetX = safeRect.minX + CGFloat(col) * colStep
                icons[idx].targetY = safeRect.minY + CGFloat(row) * rowStep
            }
            for (pos, idx) in rightIndices.enumerated() {
                let col = pos / maxRows
                let row = pos % maxRows
                icons[idx].targetX = safeRect.maxX - CGFloat(col) * colStep
                icons[idx].targetY = safeRect.minY + CGFloat(row) * rowStep
            }
        } else {
            // Tandem / Single: sweep into crisp top-to-bottom columns along the left edge
            for (pos, idx) in nameSorted.enumerated() {
                let col = pos / maxRows
                let row = pos % maxRows
                icons[idx].targetX = safeRect.minX + CGFloat(col) * colStep
                icons[idx].targetY = safeRect.minY + CGFloat(row) * rowStep
            }
        }
    }

    private func flushFinderPositions(force: Bool) {
        var batch: [(name: String, point: CGPoint)] = []
        for i in 0..<icons.count {
            if force || icons[i].needsFinderSync {
                batch.append((name: icons[i].id, point: icons[i].position))
                icons[i].lastSyncedX = icons[i].x
                icons[i].lastSyncedY = icons[i].y
            }
        }
        guard !batch.isEmpty else { return }
        finderService.updateIconPositions(batch, force: force)
    }
}
