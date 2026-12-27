import Foundation
import CoreGraphics
import SwiftUI

enum WiperGear: String, CaseIterable, Identifiable {
    case off = "OFF"
    case intermittent = "INT"
    case low = "LO"
    case high = "HI"

    var id: String { rawValue }

    var shortLabel: String { rawValue }

    func description(intermittentMinutes: Int) -> String {
        switch self {
        case .off: return "关闭 · 仅手动触发"
        case .intermittent: return "间歇 · 每 \(intermittentMinutes) 分钟"
        case .low: return "低速 · 每 5 分钟"
        case .high: return "高速 · 每 30 秒"
        }
    }

    func intervalSeconds(intermittentMinutes: Int) -> TimeInterval? {
        switch self {
        case .off: return nil
        case .intermittent: return TimeInterval(max(1, intermittentMinutes) * 60)
        case .low: return 5 * 60
        case .high: return 30
        }
    }
}

enum WiperStyle: String, CaseIterable, Identifiable {
    case butterfly = "butterfly"
    case tandem = "tandem"
    case single = "single"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .butterfly: return "对开双刷"
        case .tandem: return "同向双刷"
        case .single: return "单臂大弧"
        }
    }
}

enum OrganizeMode: String, CaseIterable, Identifiable {
    case align = "align"
    case arc = "arc"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .align: return "边缘对齐"
        case .arc: return "纯物理弧形"
        }
    }
}

enum WiperRunMode: String, CaseIterable, Identifiable {
    case real = "real"
    case fun = "fun"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .real: return "真实整理"
        case .fun: return "纯娱乐"
        }
    }
}

enum DirtFrequency: String, CaseIterable, Identifiable {
    case frequent = "frequent"
    case normal = "normal"
    case rare = "rare"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .frequent: return "频繁（6–15 秒）"
        case .normal: return "适中（15–40 秒）"
        case .rare: return "偶尔（1–3 分钟）"
        }
    }

    var delayRange: ClosedRange<TimeInterval> {
        switch self {
        case .frequent: return 6...15
        case .normal: return 15...40
        case .rare: return 60...180
        }
    }
}

enum WiperLayerMode: String, CaseIterable, Identifiable {
    case desktop = "desktop"
    case floating = "floating"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .desktop: return "桌面层（不遮挡窗口）"
        case .floating: return "置顶演示层（覆盖窗口）"
        }
    }
}

struct DesktopIconItem: Identifiable, Equatable {
    let id: String // Finder item name
    var x: CGFloat
    var y: CGFloat
    var lastSyncedX: CGFloat
    var lastSyncedY: CGFloat
    var targetX: CGFloat?
    var targetY: CGFloat?
    var radius: CGFloat = 34

    var position: CGPoint {
        CGPoint(x: x, y: y)
    }

    var needsFinderSync: Bool {
        hypot(x - lastSyncedX, y - lastSyncedY) >= 4.0
    }
}

struct IconSnapshot {
    let timestamp: Date
    let positions: [String: CGPoint]
}

final class AppSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var gear: WiperGear {
        didSet { defaults.set(gear.rawValue, forKey: "gear") }
    }
    @Published var intermittentMinutes: Int {
        didSet { defaults.set(intermittentMinutes, forKey: "intermittentMinutes") }
    }
    @Published var wiperStyle: WiperStyle {
        didSet { defaults.set(wiperStyle.rawValue, forKey: "wiperStyle") }
    }
    @Published var organizeMode: OrganizeMode {
        didSet { defaults.set(organizeMode.rawValue, forKey: "organizeMode") }
    }
    @Published var runMode: WiperRunMode {
        didSet { defaults.set(runMode.rawValue, forKey: "runMode") }
    }
    @Published var layerMode: WiperLayerMode {
        didSet { defaults.set(layerMode.rawValue, forKey: "layerMode") }
    }
    @Published var waterEffectEnabled: Bool {
        didSet { defaults.set(waterEffectEnabled, forKey: "waterEffectEnabled") }
    }
    @Published var dirtEnabled: Bool {
        didSet { defaults.set(dirtEnabled, forKey: "dirtEnabled") }
    }
    @Published var dirtFrequency: DirtFrequency {
        didSet { defaults.set(dirtFrequency.rawValue, forKey: "dirtFrequency") }
    }
    @Published var soundEnabled: Bool {
        didSet { defaults.set(soundEnabled, forKey: "soundEnabled") }
    }
    @Published var soundVolume: Double {
        didSet { defaults.set(soundVolume, forKey: "soundVolume") }
    }
    @Published var onlyWhenIdle: Bool {
        didSet { defaults.set(onlyWhenIdle, forKey: "onlyWhenIdle") }
    }
    @Published var idleThresholdSeconds: Int {
        didSet { defaults.set(idleThresholdSeconds, forKey: "idleThresholdSeconds") }
    }
    @Published var sweepDuration: Double {
        didSet { defaults.set(sweepDuration, forKey: "sweepDuration") }
    }
    @Published var gridSpacing: Double {
        didSet { defaults.set(gridSpacing, forKey: "gridSpacing") }
    }

    init() {
        self.gear = WiperGear(rawValue: defaults.string(forKey: "gear") ?? "") ?? .off
        let savedMin = defaults.integer(forKey: "intermittentMinutes")
        self.intermittentMinutes = savedMin > 0 ? savedMin : 30
        self.wiperStyle = WiperStyle(rawValue: defaults.string(forKey: "wiperStyle") ?? "") ?? .tandem
        self.organizeMode = OrganizeMode(rawValue: defaults.string(forKey: "organizeMode") ?? "") ?? .align
        self.runMode = WiperRunMode(rawValue: defaults.string(forKey: "runMode") ?? "") ?? .real
        self.layerMode = WiperLayerMode(rawValue: defaults.string(forKey: "layerMode") ?? "") ?? .desktop
        self.waterEffectEnabled = defaults.object(forKey: "waterEffectEnabled") as? Bool ?? true
        self.dirtEnabled = defaults.object(forKey: "dirtEnabled") as? Bool ?? true
        self.dirtFrequency = DirtFrequency(rawValue: defaults.string(forKey: "dirtFrequency") ?? "") ?? .normal
        self.soundEnabled = defaults.object(forKey: "soundEnabled") as? Bool ?? true
        self.soundVolume = defaults.object(forKey: "soundVolume") as? Double ?? 0.7
        self.onlyWhenIdle = defaults.object(forKey: "onlyWhenIdle") as? Bool ?? true
        let savedIdle = defaults.integer(forKey: "idleThresholdSeconds")
        self.idleThresholdSeconds = savedIdle > 0 ? savedIdle : 120
        let savedDur = defaults.double(forKey: "sweepDuration")
        self.sweepDuration = savedDur > 0.4 ? savedDur : 1.35
        let savedGrid = defaults.double(forKey: "gridSpacing")
        self.gridSpacing = savedGrid >= 84 ? savedGrid : 112
    }
}
