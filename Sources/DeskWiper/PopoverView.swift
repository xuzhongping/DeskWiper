import SwiftUI

struct PopoverView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var engine: WiperEngine
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            headerSection
            if let warning = activeBannerWarning {
                warningBanner(warning)
            }
            Divider()
            actionButtons
            Divider()
            gearSection
            Divider()
            styleSection
            Divider()
            optionsSection
            Divider()
            footerSection
        }
        .padding(14)
        .frame(width: 312)
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LinearGradient(colors: [.cyan, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 30, height: 30)
                WiperLogoShape()
                    .stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .frame(width: 18, height: 18)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("DeskWiper")
                        .font(.system(size: 13, weight: .semibold))
                    statusPill
                }
                Text(engine.lastStatusMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                settings.soundEnabled.toggle()
            } label: {
                Image(systemName: settings.soundEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.system(size: 12))
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.borderless)
            .help(settings.soundEnabled ? "关闭音效" : "开启音效")

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 12))
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.borderless)
            .help("偏好设置")
        }
    }

    private var statusPill: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(engine.isActive ? Color.cyan : Color.green)
                .frame(width: 6, height: 6)
            Text(engine.isActive ? "刮扫中" : "就绪")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(engine.isActive ? Color.cyan : Color.green)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background((engine.isActive ? Color.cyan : Color.green).opacity(0.16))
        .clipShape(Capsule())
    }

    private var activeBannerWarning: (text: String, isPermission: Bool)? {
        guard settings.runMode == .real else { return nil }
        if case .denied = engine.permissionStatus {
            return ("需要授予 Finder 自动化权限才能推动真实图标", true)
        }
        if let sortWarn = engine.desktopSortWarning {
            return (sortWarn, false)
        }
        return nil
    }

    private func warningBanner(_ info: (text: String, isPermission: Bool)) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 12))
            Text(info.text)
                .font(.system(size: 11))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if info.isPermission {
                Button("授权") {
                    engine.refreshDesktopState()
                }
                .controlSize(.mini)
            }
        }
        .padding(8)
        .background(Color.orange.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - Primary Actions

    private var actionButtons: some View {
        HStack(spacing: 8) {
            Button {
                engine.triggerManualWipe(cycles: 1, withSpray: false)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "windshield.front.and.wiper")
                    Text("刮一下")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Color.accentColor)
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                engine.triggerManualWipe(cycles: 2, withSpray: true)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "windshield.front.and.fluid.and.wiper")
                    Text("喷水连刮")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Color.indigo)
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Gear Selector

    private var gearSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("自动雨刷档位")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(settings.gear.description(intermittentMinutes: settings.intermittentMinutes))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }

            HStack(spacing: 4) {
                ForEach(WiperGear.allCases) { gear in
                    let isSelected = settings.gear == gear
                    Button {
                        settings.gear = gear
                    } label: {
                        Text(gear.shortLabel)
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(isSelected ? Color.accentColor : Color.primary.opacity(0.06))
                            .foregroundStyle(isSelected ? .white : .primary)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            if settings.gear == .intermittent {
                HStack(spacing: 8) {
                    Text("间隔")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Slider(
                        value: Binding(
                            get: { Double(settings.intermittentMinutes) },
                            set: { settings.intermittentMinutes = Int($0.rounded()) }
                        ),
                        in: 1...60,
                        step: 1
                    )
                    Text("\(settings.intermittentMinutes) min")
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
                }
            }
        }
    }

    // MARK: - Wiper Style Picker

    private var styleSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("雨刷样式")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                ForEach(WiperStyle.allCases) { style in
                    let selected = settings.wiperStyle == style
                    Button {
                        settings.wiperStyle = style
                    } label: {
                        VStack(spacing: 5) {
                            WiperStyleGlyph(style: style)
                                .stroke(selected ? Color.accentColor : Color.primary.opacity(0.75),
                                        style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                .frame(width: 34, height: 18)
                            Text(style.title)
                                .font(.system(size: 11, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(selected ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Organize & Effects

    private var optionsSection: some View {
        VStack(spacing: 8) {
            HStack {
                Text("运行模式")
                    .font(.system(size: 12))
                Spacer()
                Picker("", selection: $settings.runMode) {
                    ForEach(WiperRunMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
            }

            if settings.runMode == .real {
                HStack {
                    Text("刮后整理方式")
                        .font(.system(size: 12))
                    Spacer()
                    Picker("", selection: $settings.organizeMode) {
                        ForEach(OrganizeMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 150)
                }
            }

            Toggle(isOn: $settings.waterEffectEnabled) {
                Text("玻璃水与水痕特效")
                    .font(.system(size: 12))
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            HStack(spacing: 6) {
                Toggle(isOn: $settings.dirtEnabled) {
                    HStack(spacing: 4) {
                        Text("随机桌面污垢")
                            .font(.system(size: 12))
                        if engine.dirtCount > 0 {
                            Text("\(engine.dirtCount) 处")
                                .font(.system(size: 10, weight: .medium))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.orange.opacity(0.18))
                                .foregroundStyle(.orange)
                                .clipShape(Capsule())
                        }
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                if settings.dirtEnabled {
                    Button("+洒点灰") {
                        engine.spawnDirtSpots(count: 3)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("立即在桌面随机生成 3 处污垢")
                }
            }

            Toggle(isOn: $settings.onlyWhenIdle) {
                Text("仅电脑空闲时自动刮")
                    .font(.system(size: 12))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
        }
    }

    // MARK: - Footer

    private var footerSection: some View {
        HStack {
            Button {
                engine.undoLastWipe()
            } label: {
                Label("撤销上次刮动", systemImage: "arrow.uturn.backward")
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!engine.canUndo)

            Spacer()

            Text("⌘⇧W")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)

            Button("退出", action: onQuit)
                .buttonStyle(.borderless)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Custom Vector Shapes

struct WiperLogoShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let cx = rect.midX
        let by = rect.maxY - 2
        p.addArc(center: CGPoint(x: cx, y: by), radius: rect.width * 0.44, startAngle: .degrees(200), endAngle: .degrees(340), clockwise: false)
        p.move(to: CGPoint(x: cx, y: by))
        p.addLine(to: CGPoint(x: rect.maxX - 3, y: rect.minY + 3))
        return p
    }
}

struct WiperStyleGlyph: Shape {
    let style: WiperStyle

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width
        let h = rect.height
        switch style {
        case .butterfly:
            p.move(to: CGPoint(x: w * 0.14, y: h - 2))
            p.addLine(to: CGPoint(x: w * 0.40, y: 3))
            p.move(to: CGPoint(x: w * 0.86, y: h - 2))
            p.addLine(to: CGPoint(x: w * 0.60, y: 3))
        case .tandem:
            p.move(to: CGPoint(x: w * 0.28, y: h - 2))
            p.addLine(to: CGPoint(x: w * 0.12, y: 3))
            p.move(to: CGPoint(x: w * 0.72, y: h - 2))
            p.addLine(to: CGPoint(x: w * 0.56, y: 3))
        case .single:
            p.move(to: CGPoint(x: w * 0.50, y: h - 2))
            p.addLine(to: CGPoint(x: w * 0.82, y: 3))
            p.addArc(center: CGPoint(x: w * 0.50, y: h - 2), radius: h * 0.72, startAngle: .degrees(205), endAngle: .degrees(335), clockwise: false)
        }
        return p
    }
}
