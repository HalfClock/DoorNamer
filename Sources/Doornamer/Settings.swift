import AppKit
import SwiftUI
import ServiceManagement

enum SettingsPage: String, CaseIterable {
    case general, desktops, mission, shortcuts, time
    var title: String {
        switch self { case .general: return "通用"; case .desktops: return "桌面"; case .mission: return "调度中心"
        case .shortcuts: return "快捷键"; case .time: return "使用时长" }
    }
    var icon: String {
        switch self { case .general: return "switch.2"; case .desktops: return "rectangle.on.rectangle"
        case .mission: return "rectangle.3.group"; case .shortcuts: return "keyboard"; case .time: return "clock" }
    }
}
struct SettingsView: View {
    @ObservedObject var model: DeskModel
    @State var page: SettingsPage
    let edit: (Space) -> Void
    let previewStrip: () -> Void
    @State private var login = SMAppService.mainApp.status == .enabled
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(SettingsPage.allCases, id: \.self) { item in
                    Button { page = item } label: {
                        Label(item.title, systemImage: item.icon).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8).background(item == page ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    }.buttonStyle(.plain)
                }
                Spacer()
            }.padding(10).frame(width: 126).background(.quaternary.opacity(0.45))
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(page.title).font(.title2.bold()).padding([.top, .horizontal], 20)
                Form {
                    switch page {
                    case .general: general
                    case .mission: mission
                    case .desktops:
                        ForEach(model.spaces) { space in
                            HStack {
                                SpaceMark(style: model.style(space), number: space.number)
                                Text(model.style(space).name); Spacer()
                                if space.number != nil { Button("编辑") { edit(space) } }
                            }
                        }
                    case .shortcuts: shortcuts
                    case .time: usage
                    }
                    if !model.message.isEmpty { Text(model.message).font(.caption).textSelection(.enabled) }
                }.formStyle(.grouped)
            }
        }.frame(width: 640, height: 480)
    }
    @ViewBuilder private var general: some View {
        Section {
            LabeledContent("辅助功能", value: model.access ? "已授权" : "未授权")
            if !model.access {
                Button("授权桌面标签与窗口操作…") {
                    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                    _ = AXIsProcessTrustedWithOptions(options)
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            Toggle("登录时启动", isOn: Binding(get: { login }, set: { desired in
                do {
                    if desired { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    login = SMAppService.mainApp.status == .enabled
                    if desired && !login { model.message = "请在系统设置的登录项中允许 doornamer。" }
                } catch { model.message = error.localizedDescription }
            }))
            Toggle("演示模式", isOn: model.pref(\.presentation))
            Toggle("显示 Dock 未读角标", isOn: model.pref(\.dockBadges))
            Toggle("移动窗口后跟随到目标桌面", isOn: model.pref(\.followMove))
        }
        Section("屏幕边缘") {
            Toggle("指针停在屏幕顶部中央时显示桌面条", isOn: model.pref(\.hover))
            Stepper("悬停延迟 \(model.prefs.hoverDelay) 毫秒", value: model.pref(\.hoverDelay), in: 0...1500, step: 50)
            Button("显示桌面条", action: previewStrip)
            Picker("摄像头旁的标签", selection: model.pref(\.notch)) { ForEach(["关闭","左侧","右侧"], id: \.self) { Text($0) } }
            Toggle("菜单栏放不下时在摄像头旁显示", isOn: model.pref(\.notchFallback))
            if model.prefs.notch != "关闭" {
                Picker("标签内容", selection: model.pref(\.notchContent)) { ForEach(["图标和名称","仅图标","仅名称"], id: \.self) { Text($0) } }
                Toggle("标签可用时隐藏菜单栏项目", isOn: model.pref(\.hideMenuWithNotch))
            }
        }
        Section("切换提示") {
            Toggle("切换后短暂显示桌面名", isOn: model.pref(\.switchTag))
            Picker("位置", selection: model.pref(\.tagPosition)) { ForEach(["顶部","中央","底部"], id: \.self) { Text($0) } }
            Stepper("显示 \(model.prefs.tagMillis) 毫秒", value: model.pref(\.tagMillis), in: 400...3000, step: 100)
        }
    }
    @ViewBuilder private var mission: some View {
        Toggle("在调度中心显示名称", isOn: model.pref(\.missionLabels))
        Toggle("显示未命名桌面", isOn: model.pref(\.labelUnnamed))
        Toggle("在自定义名称前显示编号", isOn: model.pref(\.labelNumbers))
        Toggle("放在缩略图底部内侧", isOn: model.pref(\.labelInside))
        Stepper("字号 \(model.prefs.labelSize)", value: model.pref(\.labelSize), in: 9...20)
        Stepper("垂直偏移 \(model.prefs.labelOffset) pt", value: model.pref(\.labelOffset), in: -24...24)
    }
    @ViewBuilder private var shortcuts: some View {
        Toggle("⌃⌥ 加数字键直达桌面 1–10", isOn: model.pref(\.numericShortcuts))
        Section("录制时按 Esc 取消，按 Delete 清除") {
            ForEach(["search","rename","back","next","previous","strip","presentation","move"], id: \.self) { action in
                let titles = ["search":"搜索桌面","rename":"重命名当前桌面","back":"返回上一个桌面","next":"下一个桌面",
                              "previous":"前一个桌面","strip":"显示桌面条","presentation":"切换演示模式","move":"移动前台窗口"]
                HStack {
                    Text(titles[action] ?? action); Spacer()
                    ShortcutRecorder(binding: model.library.shortcuts[action]) { model.bind(action, to: $0) }.frame(width: 138)
                }
            }
            Text("单个桌面的跳转键可在「桌面 → 编辑」中设置。").font(.caption).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private var usage: some View {
        Toggle("记录当前使用的桌面", isOn: model.pref(\.tracking))
        Stepper("离开 \(model.prefs.idleMinutes) 分钟后暂停", value: model.pref(\.idleMinutes), in: 1...60)
        Section("今天") {
            ForEach(model.spaces) { s in
                LabeledContent(model.style(s).name, value: duration(model.seconds(s)))
            }
        }
        Section("历史") {
            ForEach(model.library.usage.keys.sorted(by: >), id: \.self) { date in
                DisclosureGroup(date) {
                    ForEach((model.library.usage[date] ?? [:]).keys.sorted(), id: \.self) { key in
                        let name = model.spaces.first { $0.key == key }.map { model.style($0) }?.name
                            ?? (model.prefs.presentation ? "已关闭的桌面" : model.library.profiles[key]?.name ?? "已关闭的桌面")
                        LabeledContent(name, value: duration(model.library.usage[date]?[key] ?? 0))
                    }
                }
            }
            Button("导出全部记录为 CSV…") { model.exportCSV() }
        }
    }
}
