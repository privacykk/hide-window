import AppKit
import Combine
import Foundation
import SwiftUI

/// 设置窗口的内容视图（由 `SettingsWindowController` 用 `NSHostingController` 承载）。
///
/// 设计约定：
/// - 设置项一律用 `@AppStorage` 直连 `UserDefaults`，键名与 `DockPreferences.Key`
///   （见 `docs/05-preferences-schema.md`）逐字一致。写入后 AppDelegate 观察
///   `UserDefaults.didChangeNotification` 重新加载快照，所以改完立即生效、无需重启。
/// - 唯一例外是辅助功能权限：TCC 按 bundle id + 代码签名记账，授权变更后需重启应用。
/// - 修饰键存 `Int` 位掩码，与 Domain 的 `ModifierMask` 约定一致：
///   shift = 1、control = 2、option = 4、command = 8；0 表示「无」。
/// - 本文件不依赖 Domain 层，键名与位掩码直接写死，方便独立类型检查。
///
/// 视觉约定（改样式时请沿用，不要逐处重写）：
/// - 页头 = 应用图标 + 名称 + 一句话说明 + 启用状态胶囊。
/// - 每个分组 = 小节标题（SF Symbol + 12pt 半粗次要色）+ 一张圆角卡片。
/// - 每行 = 标题（可带说明）+ 右侧控件；行与行之间用 0.5pt 分隔线，左右内边距一致。
/// - 所有说明文字统一 `.caption` + `.secondary`，所有数值统一等宽数字。
@MainActor
struct SettingsView: View {

    @Environment(\.colorScheme) private var colorScheme

    // MARK: - 瞬时状态（不写 UserDefaults）

    /// 辅助功能权限状态。进入窗口与 App 重新激活时刷新。
    @State private var isGranted: Bool = AccessibilityPermission.shared.isGranted
    /// 「恢复默认设置」后的提示文案，不弹窗阻塞（3 秒后自动消失）。
    @State private var resetHint: String = ""

    // MARK: - 通用

    @AppStorage("hw.enabled") private var enabled: Bool = true
    @AppStorage("hw.showNotifications") private var showNotifications: Bool = true
    @AppStorage("hw.respectSpaces") private var respectSpaces: Bool = true

    // MARK: - 几何

    @AppStorage("hw.exposed.left") private var exposedLeft: Double = 15
    @AppStorage("hw.exposed.right") private var exposedRight: Double = 15
    @AppStorage("hw.exposed.top") private var exposedTop: Double = 8
    @AppStorage("hw.exposed.bottom") private var exposedBottom: Double = 8
    @AppStorage("hw.trigger.extend") private var triggerExtend: Double = 3
    @AppStorage("hw.topOverlapsMenuBar") private var topOverlapsMenuBar: Bool = false
    @AppStorage("hw.autoScaleOversized") private var autoScalesOversized: Bool = false

    // MARK: - 行为

    @AppStorage("hw.animation.duration") private var animationDuration: Double = 180
    @AppStorage("hw.maxExpandedPerScreen") private var maxExpandedPerScreen: Int = 1
    @AppStorage("hw.modifier.expand") private var expandModifier: Int = 0
    @AppStorage("hw.modifier.collapse") private var collapseModifier: Int = 0
    @AppStorage("hw.polling.fps") private var pollingFPS: Int = 60
    /// 展开时如何保证窗口在最上层（0 = 只 AXRaise，1 = 被遮挡时激活，2 = 总是激活）。
    @AppStorage("hw.reveal.zOrder") private var revealZOrder: Int = 1
    /// 展开时为置顶激活了目标应用后，收起时是否把键盘焦点还回去。
    @AppStorage("hw.reveal.restoreFocus") private var restoreFocus: Bool = true
    /// 收起条浮层（0 = 关闭，1 = 仅当条带被盖住时，2 = 总是显示）。
    @AppStorage("hw.strip.overlay") private var stripOverlay: Int = 1

    // MARK: - 界面

    /// 是否套 `ScrollView`。默认 true；快照 / 预览工具传 false，让整页一次性铺开，
    /// 便于离屏渲染出完整页面（套滚动视图时离屏渲染只会得到可见区域）。
    private let usesScrollView: Bool

    init(usesScrollView: Bool = true) {
        self.usesScrollView = usesScrollView
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.6)

            if usesScrollView {
                ScrollView(.vertical) {
                    sections
                }
            } else {
                sections
            }

            footer
        }
        .background(pageBackground)
        .frame(
            minWidth: Layout.windowWidth,
            idealWidth: Layout.windowWidth,
            minHeight: Layout.windowHeight,
            idealHeight: Layout.windowHeight,
            maxHeight: .infinity
        )
        .onAppear {
            refreshPermission()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // 用户去系统设置授权后回到本应用时，让状态行立即跟上。
            refreshPermission()
        }
        // 提示文案 3 秒后自动淡出，避免一直挂在窗口底部。
        .task(id: resetHint) {
            guard !resetHint.isEmpty else { return }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            resetHint = ""
        }
    }

    // MARK: - 分组内容

    /// 页头与页脚之间的全部设置项。窗口里它放在 `ScrollView` 中，快照时直接铺开。
    private var sections: some View {
        VStack(alignment: .leading, spacing: Layout.sectionSpacing) {
            generalSection
            geometrySection
            behaviorSection
            shortcutSection
        }
        .padding(.horizontal, Layout.horizontalPadding)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 页头

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text("hide-window")
                    .font(.system(size: 15, weight: .semibold))
                Text("窗口贴边工具 · 修改立即生效，无需重启")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)
            statusPill
        }
        .padding(.horizontal, Layout.horizontalPadding)
        .padding(.top, 16)
        .padding(.bottom, 14)
    }

    /// 页头右侧的启用状态胶囊（跟随「启用停靠」开关）。
    private var statusPill: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(enabled ? Color.green : Color.secondary.opacity(0.45))
                .frame(width: 6, height: 6)
            Text(enabled ? "已启用" : "已停用")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(enabled ? "当前状态：已启用" : "当前状态：已停用"))
        .animation(.easeOut(duration: 0.15), value: enabled)
    }

    // MARK: - 通用

    private var generalSection: some View {
        section(title: "通用", icon: "gearshape") {
            settingRow("启用停靠") {
                Toggle("启用停靠", isOn: $enabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            rowDivider()
            settingRow("显示通知", subtitle: "停靠、取消停靠时在菜单栏附近显示轻提示。") {
                Toggle("显示通知", isOn: $showNotifications)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            rowDivider()
            settingRow("尊重 Space", subtitle: "当前仅在切 Space 时收起展开态。") {
                Toggle("尊重 Space", isOn: $respectSpaces)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            rowDivider()
            permissionRow
        }
    }

    /// 辅助功能权限状态行：未授权时给「打开系统设置」，已授权时提示重启。
    private var permissionRow: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: isGranted ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isGranted ? Color.green : Color.orange)

                Text(isGranted ? "辅助功能权限：已授权" : "辅助功能权限：未授权")
                    .font(.body)

                Spacer(minLength: 12)

                if !isGranted {
                    Button("打开系统设置…") {
                        openAccessibilitySettings()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }

            Text(
                isGranted
                    ? "修改授权后需重启应用才会生效。"
                    : "停靠与展开依赖辅助功能权限；在系统设置中勾选本应用后请重启应用。"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Layout.cardHorizontalPadding)
        .padding(.vertical, Layout.cardVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 几何

    private var geometrySection: some View {
        section(title: "几何", icon: "arrow.up.left.and.arrow.down.right") {
            sliderRow("左边缘暴露宽度", value: $exposedLeft, range: 0...200, step: 1, unit: "pt")
            rowDivider()
            sliderRow("右边缘暴露宽度", value: $exposedRight, range: 0...200, step: 1, unit: "pt")
            rowDivider()
            sliderRow("上边缘暴露宽度", value: $exposedTop, range: 0...200, step: 1, unit: "pt")
            rowDivider()
            sliderRow("下边缘暴露宽度", value: $exposedBottom, range: 0...200, step: 1, unit: "pt")
            rowDivider()
            sliderRow("触发区向屏幕内侧延伸", value: $triggerExtend, range: 1...20, step: 1, unit: "pt")
            rowDivider()
            settingRow("上边缘覆盖菜单栏", subtitle: "开启后以屏幕全高为基准，停靠窗口可以盖住菜单栏。") {
                Toggle("上边缘覆盖菜单栏", isOn: $topOverlapsMenuBar)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            rowDivider()
            settingRow("超大窗口自动缩放", subtitle: "开启后超出可见区的窗口先缩到可见区 95% 再停靠。") {
                Toggle("超大窗口自动缩放", isOn: $autoScalesOversized)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        }
    }

    // MARK: - 行为

    private var behaviorSection: some View {
        section(title: "行为", icon: "slider.horizontal.3") {
            sliderRow(
                "动画时长",
                value: $animationDuration,
                range: 0...600,
                step: 10,
                unit: "ms",
                subtitle: "0 ms 表示瞬时完成，不做过渡动画。"
            )
            rowDivider()
            settingRow("每屏同时展开上限") {
                Picker("每屏同时展开上限", selection: $maxExpandedPerScreen) {
                    ForEach(1...3, id: \.self) { value in
                        Text("\(value) 个").tag(value)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: Layout.accessoryWidth, alignment: .trailing)
            }
            rowDivider()
            settingRow("展开修饰键", subtitle: "设为「无」时鼠标进入触发区直接展开；选了组合键则需按住对应修饰键。") {
                modifierPicker(selection: $expandModifier, title: "展开修饰键")
            }
            rowDivider()
            settingRow("收起修饰键", subtitle: "设为「无」时鼠标离开触发区即收起。") {
                modifierPicker(selection: $collapseModifier, title: "收起修饰键")
            }
            rowDivider()
            settingRow(
                "展开时的置顶方式",
                subtitle: "公开 API 下跨应用置顶只有「激活目标应用」可靠；选「被遮挡时」只在窗口被别的应用压住时才切前台，避免平时抢走键盘焦点。"
            ) {
                Picker("展开时的置顶方式", selection: $revealZOrder) {
                    Text("只置顶，不切前台").tag(0)
                    Text("被遮挡时切到前台").tag(1)
                    Text("总是切到前台").tag(2)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: Layout.accessoryWidth, alignment: .trailing)
            }
            rowDivider()
            settingRow(
                "收起时归还键盘焦点",
                subtitle: "展开时为置顶把目标应用切到了前台，鼠标离开、窗口收起后把焦点还给原来的应用。"
            ) {
                Toggle("收起时归还键盘焦点", isOn: $restoreFocus)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            rowDivider()
            settingRow(
                "收起条浮层",
                subtitle: "前台应用铺满屏幕时，停靠窗口露出的那条边会被盖住。开启后用本应用自己的浮层兜底（最上层、显示应用图标）。"
            ) {
                Picker("收起条浮层", selection: $stripOverlay) {
                    Text("关闭").tag(0)
                    Text("仅被遮挡时（推荐）").tag(1)
                    Text("总是显示").tag(2)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: Layout.accessoryWidth, alignment: .trailing)
            }
            rowDivider()
            settingRow("指针轮询帧率", subtitle: "没有停靠窗口时不会轮询；帧率越高悬停响应越快，CPU 占用也越高。") {
                Picker("指针轮询帧率", selection: $pollingFPS) {
                    ForEach([15, 30, 60], id: \.self) { fps in
                        Text("\(fps) fps").tag(fps)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: Layout.accessoryWidth, alignment: .trailing)
            }
        }
    }

    // MARK: - 快捷键说明（只读）

    private var shortcutSection: some View {
        section(title: "快捷键", icon: "command") {
            settingRow("停靠到左边缘") { KeyCap("⌘⇧←") }
            rowDivider()
            settingRow("停靠到右边缘") { KeyCap("⌘⇧→") }
            rowDivider()
            settingRow("停靠到上边缘") { KeyCap("⌘⇧↑") }
            rowDivider()
            settingRow("停靠到下边缘") { KeyCap("⌘⇧↓") }
            rowDivider()
            settingRow("取消当前窗口的停靠") { KeyCap("⌘⇧H") }
            rowDivider()
            noteRow("取消全部停靠请在菜单栏中操作，当前没有全局快捷键。")
        }
    }

    // MARK: - 页脚

    private var footer: some View {
        VStack(spacing: 0) {
            Divider().opacity(0.6)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("hide-window \(appVersion)（构建 \(buildNumber)）")
                    Text("Bundle ID：\(bundleIdentifier)")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)

                Spacer(minLength: 8)

                if !resetHint.isEmpty {
                    Text(resetHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .transition(.opacity)
                }

                Button("恢复默认设置") {
                    restoreDefaults()
                }
                .controlSize(.small)
                .help("只重写本面板里的设置项，快捷键与辅助功能权限不受影响")
            }
            .padding(.horizontal, Layout.horizontalPadding)
            .padding(.vertical, 10)
            .animation(.easeOut(duration: 0.18), value: resetHint)
        }
    }

    // MARK: - 配色

    /// 页面底色。系统 `windowBackgroundColor` 与 `controlBackgroundColor` 都是纯白 /
    /// 纯深灰，直接叠在一起卡片会"消失"，所以这里显式做两级明度：
    /// 浅色 = 浅灰页 + 白卡片，深色 = 深灰页 + 稍亮卡片。
    private var pageBackground: Color {
        colorScheme == .dark ? Color(white: 0.11) : Color(white: 0.93)
    }

    private var cardBackground: Color {
        colorScheme == .dark ? Color(white: 0.16) : Color.white
    }

    private var cardBorder: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.08)
    }

    // MARK: - 布局构件

    /// 设计常量集中在这里，改风格只改这一处。
    private enum Layout {
        static let windowWidth: CGFloat = 600
        static let windowHeight: CGFloat = 700
        static let horizontalPadding: CGFloat = 20
        static let cardCornerRadius: CGFloat = 10
        static let cardHorizontalPadding: CGFloat = 14
        static let cardVerticalPadding: CGFloat = 9
        static let sectionSpacing: CGFloat = 18
        static let accessoryWidth: CGFloat = 156
    }

    /// 一个分组：小节标题 + 圆角卡片。所有分组共用同一套间距与描边。
    private func section<Content: View>(
        title: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 13)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, 2)

            VStack(spacing: 0) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Layout.cardCornerRadius, style: .continuous)
                    .fill(cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Layout.cardCornerRadius, style: .continuous)
                    .strokeBorder(cardBorder, lineWidth: 0.5)
            )
            .clipShape(RoundedRectangle(cornerRadius: Layout.cardCornerRadius, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 统一行：标题在左、控件在右，说明文字整行放在标题下方。
    private func settingRow<Accessory: View>(
        _ title: String,
        subtitle: String? = nil,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                Text(title)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                accessory()
            }
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, Layout.cardHorizontalPadding)
        .padding(.vertical, Layout.cardVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 滑块行：标题 + 数值一行，滑块独占下一行（同组里所有滑块对齐）。
    private func sliderRow(
        _ title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        unit: String,
        subtitle: String? = nil
    ) -> some View {
        // 显示值也夹取一次：手改 plist 写入越界值时，数字不会显示到范围外。
        let displayValue = min(max(value.wrappedValue, range.lowerBound), range.upperBound)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text(title)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Text("\(Int(displayValue.rounded())) \(unit)")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Slider(value: stepped(value, step: step, range: range), in: range)
                .accessibilityLabel(Text(title))

            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, Layout.cardHorizontalPadding)
        .padding(.vertical, Layout.cardVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 把连续拖动吸附到步进值后写回。
    ///
    /// 不直接用 `Slider(value:in:step:)`：带 `step` 的 SwiftUI 滑块会在轨道正下方
    /// 画一排刻度点，看起来像"每个滑块下面多了一条横线"。改成无 step + 取整写回，
    /// 交互与存储值都和原来一致。
    private func stepped(
        _ value: Binding<Double>,
        step: Double,
        range: ClosedRange<Double>
    ) -> Binding<Double> {
        Binding(
            get: { value.wrappedValue },
            set: { raw in
                let clamped = min(max(raw, range.lowerBound), range.upperBound)
                value.wrappedValue = (clamped / step).rounded() * step
            }
        )
    }

    /// 行分隔线：左侧从卡片内边距处开始，与文字左缘对齐。
    private func rowDivider() -> some View {
        Rectangle()
            .fill(Color.primary.opacity(0.07))
            .frame(height: 0.5)
            .padding(.leading, Layout.cardHorizontalPadding)
    }

    /// 卡片底部的小字说明行（次要信息，非设置项）。
    private func noteRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "info.circle")
                .font(.caption)
            Text(text)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, Layout.cardHorizontalPadding)
        .padding(.vertical, Layout.cardVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func modifierPicker(selection: Binding<Int>, title: String) -> some View {
        Picker(title, selection: selection) {
            ForEach(Self.modifierOptions, id: \.mask) { option in
                Text(option.label).tag(option.mask)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(width: Layout.accessoryWidth, alignment: .trailing)
    }

    // MARK: - 权限

    private func refreshPermission() {
        isGranted = AccessibilityPermission.shared.isGranted
    }

    private func openAccessibilitySettings() {
        AccessibilityPermission.shared.openSystemSettings()
        Log.permission.info("从设置窗口打开「辅助功能」系统设置")
    }

    // MARK: - 恢复默认值

    /// 把本面板所有键写回默认值（即删除用户自定义值后的等价状态）。
    private func restoreDefaults() {
        enabled = true
        showNotifications = true
        respectSpaces = true

        exposedLeft = 15
        exposedRight = 15
        exposedTop = 8
        exposedBottom = 8
        triggerExtend = 3
        topOverlapsMenuBar = false
        autoScalesOversized = false

        animationDuration = 180
        maxExpandedPerScreen = 1
        expandModifier = 0
        collapseModifier = 0
        pollingFPS = 60
        revealZOrder = 1
        restoreFocus = true
        stripOverlay = 1

        resetHint = "已恢复默认设置"
        Log.settings.info("设置面板「恢复默认设置」：全部设置项已写回默认值")
    }

    // MARK: - 常量

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    private var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }

    private var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "—"
    }

    /// 修饰键位掩码（与 `ModifierMask` 一致：shift 1、control 2、option 4、command 8）。
    private struct ModifierOption {
        let mask: Int
        let label: String
    }

    /// 0…15 的全部组合，保证手改 plist 写入的合法掩码也能在下拉框里显示。
    private static let modifierOptions: [ModifierOption] = (0...15).map { raw in
        ModifierOption(mask: raw, label: modifierLabel(for: raw))
    }

    /// 按 Apple 习惯顺序（⌃⌥⇧⌘）拼接符号，0 显示「无」。
    private static func modifierLabel(for raw: Int) -> String {
        var text = ""
        if raw & 2 != 0 { text += "⌃" }
        if raw & 4 != 0 { text += "⌥" }
        if raw & 1 != 0 { text += "⇧" }
        if raw & 8 != 0 { text += "⌘" }
        return text.isEmpty ? "无" : text
    }
}

// MARK: - 键帽

/// 只读快捷键键帽：等宽圆角底 + 细描边，与卡片风格一致。
private struct KeyCap: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
            )
            .accessibilityLabel(Text(text))
    }
}