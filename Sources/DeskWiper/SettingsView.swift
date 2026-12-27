import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var engine: WiperEngine
    @State private var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)

    var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("常规与触发", systemImage: "slider.horizontal.3")
                }

            physicsTab
                .tabItem {
                    Label("雨刷与物理", systemImage: "car.front.waves.up")
                }

            diagnosticsTab
                .tabItem {
                    Label("权限与诊断", systemImage: "checkmark.shield")
                }
        }
        .padding(18)
        .frame(width: 500, height: 340)
    }

    private var generalTab: some View {
        Form {
            Section("启动与快捷键") {
                Toggle("登录 macOS 时自动启动 DeskWiper", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { newValue in
                        do {
                            if newValue {
                                try SMAppService.mainApp.register()
                            } else {
                                try SMAppService.mainApp.unregister()
                            }
                        } catch {
                            launchAtLogin = (SMAppService.mainApp.status == .enabled)
                        }
                    }

                HStack {
                    Text("全局手动触发快捷键")
                    Spacer()
                    Text("⌘ ⇧ W")
                        .font(.system(size: 12, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }

                Picker("雨刷渲染图层", selection: $settings.layerMode) {
                    ForEach(WiperLayerMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
            }

            Section("自动空闲检测") {
                Toggle("仅电脑空闲无操作时自动触发", isOn: $settings.onlyWhenIdle)
                Picker("空闲判定时长", selection: $settings.idleThresholdSeconds) {
                    Text("30 秒").tag(30)
                    Text("2 分钟").tag(120)
                    Text("5 分钟").tag(300)
                    Text("10 分钟").tag(600)
                }
                .disabled(!settings.onlyWhenIdle)
            }
        }
        .formStyle(.grouped)
    }

    private var physicsTab: some View {
        Form {
            Section("雨刷运动与推挤手感") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("单次往返耗时")
                        Spacer()
                        Text(String(format: "%.2f 秒", settings.sweepDuration))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $settings.sweepDuration, in: 0.7...2.5, step: 0.05)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("图标边缘对齐网格间距")
                        Spacer()
                        Text("\(Int(settings.gridSpacing)) pt")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $settings.gridSpacing, in: 84...160, step: 4)
                }
            }

            Section("桌面随机污垢") {
                Toggle("运行过程中定时生成虚拟污垢", isOn: $settings.dirtEnabled)
                Picker("污垢出现频率", selection: $settings.dirtFrequency) {
                    ForEach(DirtFrequency.allCases) { freq in
                        Text(freq.title).tag(freq)
                    }
                }
                .disabled(!settings.dirtEnabled)
            }

            Section("音效") {
                Toggle("启用雨刷与喷水音效", isOn: $settings.soundEnabled)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("音效音量")
                        Spacer()
                        Text("\(Int(settings.soundVolume * 100))%")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $settings.soundVolume, in: 0.1...1.0, step: 0.05)
                        .disabled(!settings.soundEnabled)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var diagnosticsTab: some View {
        Form {
            Section("macOS 系统状态自检") {
                HStack(spacing: 10) {
                    Circle()
                        .fill(permissionColor)
                        .frame(width: 9, height: 9)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Finder 自动化控制权限")
                            .font(.system(size: 13, weight: .medium))
                        Text(permissionSubtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("重新检测") {
                        engine.refreshDesktopState()
                    }
                    Button("系统设置") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }

                HStack(spacing: 10) {
                    Circle()
                        .fill(engine.desktopSortWarning == nil ? Color.green : Color.orange)
                        .frame(width: 9, height: 9)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("桌面排序与叠放状态")
                            .font(.system(size: 13, weight: .medium))
                        Text(engine.desktopSortWarning ?? "当前设置正常，桌面图标支持自由推挤与定位。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }

            Section("小贴士") {
                Text("1. 右键点击菜单栏的 DeskWiper 图标可以直接触发「刮一下」，无需打开面板。\n2. 平时雨刷和底座会完全隐藏，不占用桌面空间。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var permissionColor: Color {
        switch engine.permissionStatus {
        case .authorized: return .green
        case .denied: return .red
        case .unknown: return .gray
        }
    }

    private var permissionSubtitle: String {
        switch engine.permissionStatus {
        case .authorized: return "已授权（当前检测到 \(engine.iconCount) 个桌面图标）"
        case .denied(let msg): return "未授权：\(msg)"
        case .unknown: return "尚未检测"
        }
    }
}
