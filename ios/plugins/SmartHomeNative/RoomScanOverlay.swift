import UIKit

/// 拍摄界面：相机画面铺满，「暂停」「完成」和状态文字贴在安全区顶部，底部留给 RoomPlan 的小模型。
final class RoomScanOverlay: UIView {
    let camera: UIView
    let primary = UIButton(type: .custom)
    let secondary = UIButton(type: .custom)
    let panel = UIView()
    let message = UILabel()
    var action: ((String) -> Void)?

    private static func color(_ hex: Int) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    }
    // 与 app/ui/capture/capture_style.gd 一致。
    private static let surface = color(0xf7efe0)
    private static let sunken = color(0xd9ccb6)
    private static let ink = color(0x3a281b)
    private static let line = color(0x5a3d27)
    private static let accent = color(0xa5621d)
    private static let onAccent = color(0xfff8ec)

    init(camera: UIView) {
        self.camera = camera
        super.init(frame: .zero)
        backgroundColor = .black
        addSubview(camera)
        Self.frame(panel, radius: 6)
        panel.backgroundColor = Self.surface
        panel.isUserInteractionEnabled = false
        addSubview(panel)
        message.textColor = Self.ink
        message.font = .systemFont(ofSize: 14)
        message.numberOfLines = 0
        message.textAlignment = .center
        message.adjustsFontSizeToFitWidth = true
        panel.addSubview(message)
        for button in [primary, secondary] {
            Self.frame(button, radius: 4)
            button.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
            button.addTarget(self, action: #selector(tapped(_:)), for: .touchUpInside)
            addSubview(button)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func frame(_ view: UIView, radius: CGFloat) {
        view.layer.borderColor = line.cgColor
        view.layer.borderWidth = 2
        view.layer.cornerRadius = radius
    }

    func update(title: String, text: String, primaryText: String, enabled: Bool, secondaryText: String) {
        message.text = title + " · " + text
        primary.setTitle(primaryText, for: .normal)
        primary.isEnabled = enabled
        primary.backgroundColor = enabled ? Self.accent : Self.sunken
        primary.setTitleColor(Self.onAccent, for: .normal)
        primary.setTitleColor(Self.ink.withAlphaComponent(0.45), for: .disabled)
        secondary.setTitle(secondaryText, for: .normal)
        secondary.setTitleColor(Self.ink, for: .normal)
        secondary.backgroundColor = Self.surface
        setNeedsLayout()
    }

    @objc private func tapped(_ sender: UIButton) {
        action?(sender === primary ? "primary" : "secondary")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        camera.frame = bounds
        let safe = safeAreaInsets
        let edge: CGFloat = 12
        let left = safe.left + edge
        let width = max(0, bounds.width - safe.left - safe.right - edge * 2)
        let top = safe.top + 8
        let button = CGSize(width: 108, height: 46)
        secondary.frame = CGRect(origin: CGPoint(x: left, y: top), size: button)
        primary.frame = CGRect(x: left + width - button.width, y: top, width: button.width, height: button.height)
        // 横屏时文字放在两个按钮中间，竖屏时放在按钮下面。
        let landscape = bounds.width > bounds.height
        let panelWidth = landscape ? max(0, width - (button.width + 8) * 2) : width
        let fit = message.sizeThatFits(CGSize(width: panelWidth - 16, height: 200))
        let height = max(landscape ? button.height : 34, min(fit.height, 96) + 12)
        panel.frame = CGRect(x: landscape ? left + button.width + 8 : left,
                             y: landscape ? top : top + button.height + 8, width: panelWidth, height: height)
        message.frame = panel.bounds.insetBy(dx: 8, dy: 6)
    }
}

#if targetEnvironment(simulator)
/// 仅模拟器编译：代替 RoomCaptureView 的假画面，真机安装包里没有这段代码。
final class RoomScanStandIn: UIView {
    var walls = 0 { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(red: 0.20, green: 0.32, blue: 0.42, alpha: 1)
        contentMode = .redraw
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        UIColor.white.setStroke()
        let area = bounds.insetBy(dx: bounds.width * 0.15, dy: bounds.height * 0.3)
        let corners = [area.origin, CGPoint(x: area.maxX, y: area.minY),
                       CGPoint(x: area.maxX, y: area.maxY), CGPoint(x: area.minX, y: area.maxY)]
        for index in 0..<min(walls, 4) {
            let path = UIBezierPath()
            path.lineWidth = 4
            path.move(to: corners[index])
            path.addLine(to: corners[(index + 1) % 4])
            path.stroke()
        }
        let style: [NSAttributedString.Key: Any] = [.foregroundColor: UIColor.white,
            .font: UIFont.boldSystemFont(ofSize: 17)]
        ("模拟器替身画面（不是相机）" as NSString).draw(at: CGPoint(x: area.minX, y: bounds.midY), withAttributes: style)
        let model = CGRect(x: bounds.midX - 60, y: bounds.maxY - 150, width: 120, height: 90)
        UIBezierPath(rect: model).stroke()
        ("小模型位置" as NSString).draw(at: CGPoint(x: model.minX + 16, y: model.midY - 10), withAttributes: style)
    }
}
#endif
