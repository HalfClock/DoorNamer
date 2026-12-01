import AppKit
import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers
import ImageIO

extension TileColor {
    var ink: Color { Color(nsColor: nsColor) }
    var nsColor: NSColor {
        switch self {
        case .jade: return .systemTeal
        case .indigo: return .systemIndigo
        case .rust: return .systemOrange
        case .ocean: return .systemBlue
        case .plum: return .systemPurple
        case .olive: return .systemGreen
        case .rose: return .systemPink
        case .amber: return .systemYellow
        case .slate: return .systemGray
        case .cyan: return .systemCyan
        case .clear: return .clear
        }
    }
}

struct SpaceMark: View {
    let style: Style
    let number: Int?
    var size: CGFloat = 30
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.25).fill(style.color.ink.opacity(0.18))
            if let data = style.icon.image, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFit().padding(2)
            } else if !style.icon.emoji.isEmpty { Text(style.icon.emoji).font(.system(size: size * 0.56)) }
            else if !style.icon.symbol.isEmpty {
                Image(systemName: style.icon.symbol).font(.system(size: size * 0.5, weight: .medium))
            } else {
                Text(number.map(String.init) ?? "↗").font(.system(size: size * 0.48, weight: .semibold, design: .monospaced))
            }
        }
        .foregroundStyle(style.color == .clear ? Color.primary : style.color.ink)
        .frame(width: size, height: size)
    }
}

struct AppIcons: View {
    let apps: [AppEntry]
    var select: (AppEntry) -> Void
    var body: some View {
        HStack(spacing: 4) {
            ForEach(apps) { app in
                Button {
                    select(app)
                } label: {
                    ZStack(alignment: .topTrailing) {
                        if let icon = NSRunningApplication(processIdentifier: app.id)?.icon {
                            Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                        }
                        if app.badge > 0 {
                            Text("\(app.badge)").font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.white).padding(.horizontal, 2).background(.red, in: Capsule())
                        }
                    }
                }.buttonStyle(.plain).help(app.name)
            }
        }
    }
}

struct DeskList: View {
    @ObservedObject var model: DeskModel
    let go: (Space, AppEntry?) -> Void
    let edit: (Space) -> Void
    let move: (Space) -> Void
    let search: () -> Void
    let settings: () -> Void
    private var displays: [String] {
        var seen = Set<String>()
        return model.spaces.map(\.display).filter { seen.insert($0).inserted }
    }
    private var height: CGFloat {
        let rows = model.spaces.reduce(0) { total, space in
            total + 42 + ((model.apps[space.id] ?? []).isEmpty ? 0 : 24)
        }
        return min(500, CGFloat(94 + (model.access ? 0 : 24) + displays.count * 28 + rows))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("桌面").font(.title2.bold()); Spacer()
                Button(action: search) { Image(systemName: "magnifyingglass") }.help("搜索桌面")
                Button(action: settings) { Image(systemName: "gearshape") }.help("设置")
            }.buttonStyle(.borderless).padding(14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(displays.enumerated()), id: \.element) { index, display in
                        let group = model.spaces.filter { $0.display == display }
                        Text(group.first.flatMap { NSScreen.forSpace($0)?.localizedName } ?? "显示器 \(index + 1)")
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.vertical, 6)
                        ForEach(group) { space in
                            let style = model.style(space)
                            HStack(spacing: 8) {
                                Button { go(space, nil) } label: {
                                    HStack {
                                        SpaceMark(style: style, number: space.number)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(style.name).lineLimit(1)
                                            if space.current || style.name != space.systemName {
                                                Text(space.current ? "当前桌面" : space.systemName).font(.caption2).foregroundStyle(.secondary)
                                            }
                                        }
                                        Spacer(minLength: 0)
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                .contextMenu {
                                    Button("切换到此桌面") { go(space, nil) }
                                    if space.number != nil {
                                        Button("编辑名称与外观…") { edit(space) }
                                        Button("将前台窗口移至此桌面") { move(space) }
                                    }
                                }
                                if let key = model.library.shortcuts["space/" + space.key] {
                                    Text(key.label).font(.caption2.monospaced()).foregroundStyle(.secondary)
                                }
                                if model.prefs.tracking { Text(duration(model.seconds(space))).font(.caption2).foregroundStyle(.secondary) }
                                if space.number != nil {
                                    Button { edit(space) } label: { Image(systemName: "pencil") }.buttonStyle(.borderless).help("编辑桌面")
                                }
                            }
                            if let apps = model.apps[space.id], !apps.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    AppIcons(apps: apps) { go(space, $0) }
                                }.padding(.leading, 38)
                            }
                            Divider().padding(.vertical, 5)
                        }
                    }
                }.padding(.horizontal, 14)
            }
            if model.spaces.isEmpty { Text("尚未读取到 macOS 桌面").padding() }
            if !model.access {
                Button("辅助功能未授权 · 打开设置", action: settings)
                    .buttonStyle(.borderless).font(.caption).padding(.horizontal, 14).padding(.bottom, 6)
            }
            Divider()
            HStack {
                Menu("移动前台窗口") {
                    ForEach(model.spaces.filter { $0.number != nil }) { s in Button(model.style(s).name) { move(s) } }
                }.fixedSize()
                Spacer()
                Button("退出") { NSApp.terminate(nil) }.buttonStyle(.borderless)
            }.padding(12)
        }.frame(width: 365, height: height)
    }
}

struct SearchPanel: View {
    @ObservedObject var model: DeskModel
    var choose: (Match) -> Void
    var cancel: () -> Void
    @State private var query = ""
    @State private var index = 0
    @FocusState private var focused: Bool
    var body: some View {
        let rows = model.candidates(query)
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("桌面名称、编号或应用", text: $query)
                    .textFieldStyle(.plain).font(.title3).focused($focused)
                    .onSubmit { if rows.indices.contains(index) { choose(rows[index]) } }
            }.padding(18)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                            Button { choose(row) } label: {
                                HStack {
                                    SpaceMark(style: model.style(row.space), number: row.space.number)
                                    Text(model.style(row.space).name); Spacer()
                                    Text(row.app.map { "打开 " + $0.name } ?? row.space.systemName).font(.caption).foregroundStyle(.secondary)
                                }.padding(6).background(i == index ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
                            }.buttonStyle(.plain).id(i)
                        }
                        if rows.isEmpty { Text("没有匹配的桌面").foregroundStyle(.secondary).padding() }
                    }.padding(8)
                }.onChange(of: index) { _, i in proxy.scrollTo(i) }
            }
        }
        .onChange(of: query) { _, _ in index = 0 }
        .onKeyPress(.upArrow) { index = max(0, index - 1); return .handled }
        .onKeyPress(.downArrow) { index = min(max(0, rows.count - 1), index + 1); return .handled }
        .onKeyPress(.escape) { cancel(); return .handled }
        .onAppear { DispatchQueue.main.async { focused = true } }
        .padding(2).frame(width: 470, height: 324)
    }
}

struct EditPanel: View {
    @ObservedObject var model: DeskModel
    let space: Space
    let done: () -> Void
    @State var draft: Profile
    @FocusState private var focused: Bool
    @State private var issue = ""
    private let symbols = ["", "hammer", "terminal", "book", "pencil", "briefcase", "tray", "music.note", "globe",
                           "camera", "paintbrush", "gamecontroller", "chart.bar", "bubble.left", "leaf", "folder"]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("编辑\(space.systemName)").font(.headline)
            HStack {
                SpaceMark(style: Style(space, draft, presentation: false), number: space.number, size: 42)
                TextField("桌面名称", text: $draft.name).focused($focused).onSubmit(commit)
            }
            HStack {
                Text("颜色")
                Button { draft.color = nil } label: { Image(systemName: "arrow.uturn.backward.circle") }.help("自动配色")
                ForEach(TileColor.allCases, id: \.self) { c in
                    Button { draft.color = c } label: {
                        Circle().fill(c.ink).overlay(Circle().stroke(c == draft.color ? Color.primary : Color.secondary.opacity(0.4),
                                                                   lineWidth: c == draft.color ? 2 : 1)).frame(width: 17, height: 17)
                    }.help(c.rawValue)
                }
            }.buttonStyle(.plain)
            HStack {
                Picker("图标", selection: Binding(get: { draft.symbol }, set: { draft.symbol = $0; draft.emoji = ""; draft.image = nil })) {
                    ForEach(symbols, id: \.self) { name in
                        if name.isEmpty { Text("编号").tag(name) } else { Image(systemName: name).tag(name) }
                    }
                }.frame(width: 110)
                TextField("Emoji", text: Binding(get: { draft.emoji }, set: { draft.emoji = String($0.prefix(1)); draft.image = nil }))
                    .frame(width: 70)
                Button("选取图片…", action: pickImage)
                if draft.image != nil { Button("移除") { draft.image = nil } }
            }
            HStack {
                Text("跳到此桌面"); Spacer()
                ShortcutRecorder(binding: model.library.shortcuts["space/" + space.key]) { model.bind("space/" + space.key, to: $0) }
                    .frame(width: 135)
            }
            if !issue.isEmpty { Text(issue).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer(); Button("取消", action: done).keyboardShortcut(.cancelAction)
                Button("保存", action: commit).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 420)
        .onAppear { DispatchQueue.main.async { focused = true; NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) } }
    }
    private func commit() {
        draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        model.edit(space, profile: draft); done()
    }
    private func pickImage() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.image]; picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, let url = picker.url else { return }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let icon = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 96,
                kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary),
              let data = NSBitmapImageRep(cgImage: icon).representation(using: .png, properties: [:]) else {
            issue = "无法读取这张图片。"; return
        }
        draft.image = data; issue = ""
    }
}
