# doornamer

为 macOS 的虚拟桌面（Spaces）起名字。点击菜单栏里的桌面名即可查看各显示器的桌面、应用和今日使用时长。点击铅笔可以设置名称、颜色、图标和快捷键。项目以 Doorplate 1.6.6 为交互参考，采用独立的 Swift、AppKit 和 SwiftUI 实现。

## 下载安装

在 [GitHub Releases](https://github.com/HalfClock/DoorNamer/releases/latest) 下载名称以 `macOS-universal.zip` 结尾的安装包，适用于 macOS 14 及以上版本的 Apple Silicon 和 Intel Mac。解压后将 `doornamer.app` 拖入「应用程序」并打开，点击菜单栏的桌面名即可开始。发布包采用临时签名，未经 Apple 公证，首次打开时 macOS 可能提示无法验证开发者。

## 界面预览

### 调度中心的桌面标签

按 **Control + ↑** 打开调度中心，将指针移到屏幕顶部展开桌面缩略图。每个桌面的自定义图标和名称显示在缩略图下方，点击缩略图即可切换。蓝框标出当前桌面「开发」。

![调度中心展开的五个桌面缩略图，下方依次显示开发、阅读、设计、收件箱、计划，开发桌面带蓝色选中框](docs/screenshots/mission-control.png)

图中使用示例窗口，标签由 doornamer 实际渲染。

### 打开桌面列表和搜索

点击 macOS 菜单栏中的当前桌面名（图中是「开发」），再点列表右上角蓝框中的放大镜。也可以直接按默认快捷键 **Control + Option + 空格** 打开「搜索桌面」。

| 从菜单栏打开 | 搜索桌面 |
| :--- | :--- |
| <img src="docs/screenshots/desktop-list.png" width="425" alt="菜单栏中的「开发」下方展开桌面列表，蓝框标出右上角的放大镜"> | <img src="docs/screenshots/desktop-search.png" width="470" alt="搜索桌面窗口含搜索框与示例桌面列表，开发为当前选中的搜索结果"> |

输入桌面名、编号或应用名，用 ↑、↓ 选择，按 Return 跳转。图中桌面和使用时长均为示例。

### 改名与顶部桌面条

| 点击桌面列表中某一行右侧的铅笔 | 将指针停在屏幕顶部中央 |
| :--- | :--- |
| <img src="docs/screenshots/rename.png" width="420" alt="桌面名称与外观编辑器，可修改名称、图标、颜色与直达快捷键"> | <img src="docs/screenshots/desktop-strip.png" width="460" alt="顶部桌面条并排显示桌面和应用，点击名称切换桌面，点击图标切到应用"> |

## 构建和运行

需要 macOS 14 或更新版本、Xcode 15 或兼容的 Swift 工具链。项目没有第三方包依赖。可用 Xcode 打开 Package.swift，或在仓库根目录执行以下命令。

```sh
./scripts/build.sh
open dist/doornamer.app
```

构建脚本只打包。第二条命令才启动应用，入口在菜单栏。首次试用可以先起名字。使用调度中心标签、自动切换、移动窗口或读取 Dock 角标时，在 doornamer 的「设置 → 通用」中授予辅助功能权限。个人长期使用时，可先将应用放到固定位置，再授权。默认使用本机临时签名，重新构建后 macOS 可能要求重新授权。已有签名身份可通过 `SIGN_IDENTITY` 指定。

## 日常操作

| 操作 | 入口和行为 |
| --- | --- |
| 命名 | 菜单栏列表中的铅笔、菜单栏右键，或自定义「重命名当前桌面」快捷键。输入后按 Return 保存。桌面重排后名称跟随桌面标识。 |
| 识别桌面 | 菜单栏、调度中心、顶部悬停条、搜索器和切换提示共用名称、配色和图标。可选择编号、SF Symbol、Emoji 或本机图片。全屏空间使用应用名称。 |
| 切换 | 点击桌面，或按 ⌃⌥空格打开搜索器。输入桌面名、编号或应用名，方向键选择，Return 跳转。选中应用时会尝试将它在目标桌面的窗口置前。 |
| 快捷键 | 在「设置 → 快捷键」中录制返回、前后切换、重命名、移动窗口等操作。可选 ⌃⌥ 加数字 1–0 直达前十个桌面，也能为每个桌面单独录制。冲突时设置中会提示。 |
| 移动窗口 | 菜单栏列表底部选择目标桌面，或通过「移动前台窗口」快捷键搜索目标。调度中心打开后，应用拖动原前台窗口的缩略图，并核对窗口所属桌面。可选择是否跟随。重名且无法区分的窗口会取消移动。 |
| 调度中心与屏幕边缘 | 可调整标签的字号、编号、偏移和内外位置。将指针停在任一屏幕的顶部中央即可展开桌面条，向下移入条内可选择桌面或应用，移开后收起。悬停延迟可在「通用 → 屏幕边缘」调整。点击菜单栏的桌面名称打开列表，点击列表外关闭。带刘海的屏幕可在摄像头左、右侧显示名称，在菜单栏拥挤时作为入口。 |
| 专注与演示 | 切换提示可放在顶部、中央或底部。⌃⌥P 开启演示模式，桌面名称恢复成通用编号。Dock 数字角标可在通用设置中关闭。 |
| 使用时长 | 按实际使用的显示器和桌面统计，睡眠、锁屏或超过空闲阈值时暂停。支持按天回看、导出 CSV。 |
| 启动 | 右击菜单栏可打开设置或退出。登录时启动为可选项。 |

切换优先使用系统中已启用的桌面快捷键。没有直达键时依次尝试系统的左右切换键和调度中心。超过第十个的桌面也可到达。程序不会为此改写系统快捷键或重启 Dock。

## 自动化入口

使用自己的 URL scheme，注册后可从 Apple「快捷指令」、Raycast、Alfred 或终端打开。桌面名称作为路径段时按 URL 编码，重名时可改用编号。

```text
doornamer://go/3
doornamer://go/Research
doornamer://back
doornamer://next
doornamer://previous
doornamer://search
doornamer://menu
doornamer://strip
doornamer://rename
doornamer://presentation
doornamer://settings/shortcuts
```

设置页面参数支持 general、desktops、mission、shortcuts、time。桌面名称、时长和偏好保存在 `~/Library/Application Support/doornamer/library.json`。应用不会读取 Doorplate 的私人配置。此个人构建没有商业授权服务或在线更新端点。

## 在后台验证

```sh
swift test -j 3
./dist/doornamer.app/Contents/MacOS/doornamer --diagnose
```

大部分测试使用虚构的桌面拓扑和临时配置文件。有两个或更多桌面时，另有一项测试用隐藏的标签窗口验证实际空间归属。测试覆盖桌面重排与重启、全屏和多显示器编号、上下排列屏幕的坐标、按应用搜索、切换回退、演示模式、菜单栏名称与应用角标、跨午夜与夏令时统计、配置迁移、CSV 和离屏界面布局。测试窗口不会显示。设置 `DOORNAMER_MENU_PREVIEW=/绝对路径/menu.png` 可在测试时保存模拟数据的菜单预览。

只读诊断输出显示器、桌面、全屏空间和已匹配到应用的空间数量，随即退出。本机 macOS 15.6（Apple Silicon）已完成构建、离屏测试和双屏只读检查。

### 手动验证

- 打开调度中心，确认收起、展开、重排时的标签位置和动画。标签依赖系统通过辅助功能提供的布局，不同 macOS 版本可能有差异。
- 在测试桌面之间实际跳转，检验快捷键冲突、系统动画及应用置前。用一个有标题的临时窗口分别检验移动后留在原桌面与跟随至目标。
- 在有刘海的显示器检查菜单栏空间不足时的显示与点击；用带未读数字的应用检查实际 Dock 角标。

## 从哪里开始修改

| 文件 | 职责 |
| --- | --- |
| Sources/Doornamer/Desktop.swift、Library.swift | 桌面标识、名称与外观、偏好和本地记录 |
| Sources/Doornamer/DeskModel.swift | 状态同步、切换历史、时长统计 |
| Sources/Doornamer/MacSpaces.swift | 读取桌面拓扑和窗口归属、将标签窗口加入对应显示器的空间、辅助功能查询 |
| Sources/Doornamer/MissionControl.swift、SwitchRoute.swift | 调度中心布局、桌面切换、窗口移动 |
| Sources/Doornamer/Views.swift、Settings.swift、Overlays.swift | 菜单、搜索、编辑器、设置和标签 |
| Sources/Doornamer/AppController.swift、Hotkeys.swift | 应用生命周期、菜单栏、全局快捷键和 URL 命令 |

参考资料见 [Doorplate 功能说明](https://doorplate.app/faq)、[版本记录](https://doorplate.app/changelog)、[调度中心标签说明](https://doorplate.app/mission-control-names) 和 [Hammerspoon Spaces 接口](https://www.hammerspoon.org/docs/hs.spaces.html)。

## 许可证

[MIT License](LICENSE)
