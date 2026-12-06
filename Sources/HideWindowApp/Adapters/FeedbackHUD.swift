import AppKit

/// 轻提示浮层（自绘，不申请通知权限）。
///
/// 用 `UNUserNotificationCenter` 会引入一次性授权弹窗，docs/03 §1 第 19 项给出的替代方案
/// 就是"自绘浮层"。这里做成一个不抢焦点、不接收鼠标的圆角胶囊：
///
/// - 毛玻璃（`NSVisualEffectView` / `.hudWindow`）+ 1px 高光描边 + 圆角 16 + 系统投影；
/// - 左侧图标按语义着色（成功 / 失败 / 信息），右侧一行 13pt 半粗文本；
/// - 出现时从上方 10pt 处淡入（0.2s 缓出），停留 1.9s 后上浮淡出；
/// - 出现在**鼠标所在那块屏**的顶部居中（多屏下不会跑到主屏去），并避开菜单栏。
@MainActor
final class FeedbackHUD {

    enum Style {
        case success
        case error
        case info

        var symbolName: String {
            switch self {
            case .success: return "checkmark.circle.fill"
            case .error: return "exclamationmark.triangle.fill"
            case .info: return "info.circle.fill"
            }
        }

        var tintColor: NSColor {
            switch self {
            case .success: return .systemGreen
            case .error: return .systemOrange
            case .info: return .controlAccentColor
            }
        }
    }

    private var panel: NSPanel?
    private var iconView: NSImageView?
    private var label: NSTextField?
    private var hideWorkItem: DispatchWorkItem?

    private static let height: CGFloat = 46
    private static let minWidth: CGFloat = 180
    private static let maxWidth: CGFloat = 460
    private static let horizontalPadding: CGFloat = 18
    private static let iconSize: CGFloat = 18
    private static let iconSpacing: CGFloat = 10
    private static let visibleDuration: TimeInterval = 1.9
    private static let appearDuration: TimeInterval = 0.2
    private static let disappearDuration: TimeInterval = 0.18

    // MARK: - 对外

    func show(_ text: String, style: Style = .success) {
        guard let screen = targetScreen() else { return }
        let panel = panel ?? makePanel()
        self.panel = panel

        iconView?.image = symbol(for: style)
        iconView?.contentTintColor = style.tintColor
        label?.stringValue = text

        let size = CGSize(width: width(for: text), height: Self.height)
        let finalOrigin = origin(for: size, on: screen)
        // 出现时从上方 10pt 处滑入。
        let startOrigin = CGPoint(x: finalOrigin.x, y: finalOrigin.y + 10)

        panel.setFrame(CGRect(origin: startOrigin, size: size), display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.appearDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(CGRect(origin: finalOrigin, size: size), display: true)
        }

        scheduleHide()
    }

    /// 立刻收起（例如退出应用前）。
    func dismiss() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        guard let panel, panel.isVisible else { return }
        fadeOut()
    }

    // MARK: - 私有

    private func scheduleHide() {
        hideWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.fadeOut()
        }
        hideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.visibleDuration, execute: workItem)
    }

    private func fadeOut() {
        guard let panel, panel.isVisible else { return }
        let frame = panel.frame.offsetBy(dx: 0, dy: 8)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.disappearDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
            panel.animator().setFrame(frame, display: true)
        } completionHandler: { [weak panel] in
            panel?.orderOut(nil)
        }
    }

    /// 鼠标所在那块屏；拿不到就用主屏。
    private func targetScreen() -> NSScreen? {
        let pointer = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private func origin(for size: CGSize, on screen: NSScreen) -> CGPoint {
        let visible = screen.visibleFrame
        let topInset: CGFloat = 24
        return CGPoint(
            x: (visible.midX - size.width / 2).rounded(),
            y: (visible.maxY - size.height - topInset).rounded()
        )
    }

    private func width(for text: String) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: Self.labelFont,
        ]
        let textWidth = (text as NSString).size(withAttributes: attributes).width
        let contentWidth = Self.horizontalPadding * 2 + Self.iconSize + Self.iconSpacing + textWidth
        return min(max(contentWidth.rounded(.up), Self.minWidth), Self.maxWidth)
    }

    private static let labelFont = NSFont.systemFont(ofSize: 13, weight: .semibold)

    private func symbol(for style: Style) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        return NSImage(systemSymbolName: style.symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: CGRect(origin: .zero, size: CGSize(width: Self.minWidth, height: Self.height)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.appearance = NSAppearance(named: .vibrantDark)

        let container = NSView()
        container.wantsLayer = true
        container.translatesAutoresizingMaskIntoConstraints = false

        let blur = NSVisualEffectView()
        // `.hudWindow` 是深色毛玻璃；配 vibrantDark 外观才能让 .labelColor 解析成浅色文字。
        blur.appearance = NSAppearance(named: .vibrantDark)
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 16
        blur.layer?.cornerCurve = .continuous
        blur.layer?.masksToBounds = true
        blur.layer?.borderWidth = 1
        blur.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        blur.translatesAutoresizingMaskIntoConstraints = false

        let icon = NSImageView()
        icon.contentTintColor = .systemGreen
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false

        let label = NSTextField(labelWithString: "")
        label.font = Self.labelFont
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.translatesAutoresizingMaskIntoConstraints = false

        blur.addSubview(icon)
        blur.addSubview(label)
        container.addSubview(blur)

        NSLayoutConstraint.activate([
            blur.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            blur.topAnchor.constraint(equalTo: container.topAnchor),
            blur.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            icon.leadingAnchor.constraint(equalTo: blur.leadingAnchor, constant: Self.horizontalPadding),
            icon.centerYAnchor.constraint(equalTo: blur.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: Self.iconSize),
            icon.heightAnchor.constraint(equalToConstant: Self.iconSize),

            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: Self.iconSpacing),
            label.trailingAnchor.constraint(equalTo: blur.trailingAnchor, constant: -Self.horizontalPadding),
            label.centerYAnchor.constraint(equalTo: blur.centerYAnchor),
        ])

        panel.contentView = container
        iconView = icon
        self.label = label
        return panel
    }
}