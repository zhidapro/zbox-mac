import AppKit
import ToolboxUI

/// NSColorWell otherwise opens its shared picker at floating level, underneath the capture overlay.
final class CaptureColorWell: NSColorWell {
    override func activate(_ exclusive: Bool) {
        super.activate(exclusive)
        let panel = NSColorPanel.shared
        panel.level = NSWindow.Level(rawValue: (window?.level ?? .screenSaver).rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false; panel.isContinuous = true
        panel.orderFrontRegardless()
    }
    override func deactivate() {
        let wasActive = isActive
        super.deactivate()
        if wasActive { NSColorPanel.shared.orderOut(nil) }
    }
}

final class ToolProperties: NSStackView {
    var onChange: ((AnnotationStyle) -> Void)?
    private var style = AnnotationStyle()
    private var tool = "select"
    private var inputs: [String: NSControl] = [:]
    private var values: [String: NSTextField] = [:]

    init() {
        super.init(frame: .zero)
        orientation = .horizontal; alignment = .centerY; spacing = 12
        edgeInsets = NSEdgeInsets(top: 7, left: 12, bottom: 7, right: 12)
        let surface = Surface(Style.surface, border: Style.line, radius: 9)
        addSubview(surface, positioned: .below, relativeTo: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() { super.layout(); subviews.first(where: { $0 is Surface })?.frame = bounds }

    func configure(tool: String, style: AnnotationStyle) {
        closeColorPicker(); self.tool = tool
        // While attached to a window, AppKit would constrain new controls to the old frame.
        let translatesMask = translatesAutoresizingMaskIntoConstraints
        translatesAutoresizingMaskIntoConstraints = false
        defer { translatesAutoresizingMaskIntoConstraints = translatesMask }
        self.style = style; values.removeAll(); inputs.removeAll()
        arrangedSubviews.forEach { removeArrangedSubview($0); $0.removeFromSuperview() }
        guard tool != "select" else { isHidden = true; return }
        isHidden = false
        let range: ClosedRange<Double> = ["text", "step"].contains(tool) ? 12...72 : ["pencil", "mosaic"].contains(tool) ? 1...80 : 1...20
        if tool != "highlight" { addSlider(["text", "step"].contains(tool) ? "字号 / 大小" : "大小", key: "size", value: Double(style.size), range: range) }
        addSlider("不透明度", key: "opacity", value: Double(style.opacity * 100), range: 10...100)
        if tool == "highlight" {
            popup("高亮形状", key: "highlightShape", titles: ["矩形", "椭圆"], ids: ["rectangle", "ellipse"], selected: style.highlightShape)
        }
        if !["mosaic", "highlight"].contains(tool) {
            let color = CaptureColorWell(); color.color = style.color; color.supportsAlpha = false
            inputs["color"] = color; color.isContinuous = true
            color.identifier = .init("color"); color.target = self; color.action = #selector(change(_:))
            color.toolTip = "标注颜色"; color.setAccessibilityLabel("标注颜色")
            color.widthAnchor.constraint(equalToConstant: 44).isActive = true
            addArrangedSubview(color)
        }
        if ["rectangle", "ellipse", "step"].contains(tool) { checkbox("实心", key: "filled", value: style.filled) }
        if tool == "rectangle" { checkbox("圆角", key: "rounded", value: style.rounded) }
        if tool == "mosaic" || tool == "pencil" {
            popup("效果", key: "effect", titles: tool == "pencil" ? ["画笔", "毛玻璃", "马赛克"] : ["毛玻璃", "马赛克"],
                  ids: tool == "pencil" ? ["plain", "blur", "pixel"] : ["blur", "pixel"], selected: style.effect)
            addSlider("强度", key: "strength", value: Double(style.strength), range: 4...30)
            if tool == "mosaic" { checkbox("矩形区域", key: "region", value: style.region) }
        }
        if ["text", "step"].contains(tool) {
            popup("字体", key: "fontName", titles: ["系统默认", "PingFang SC", "Helvetica Neue", "Menlo"], selected: style.fontName)
            if tool == "text" {
                popup("文字样式", key: "textStyle", titles: ["普通", "底色", "描边"], selected: style.textStyle)
                let color = CaptureColorWell(); color.supportsAlpha = false; color.isContinuous = true
                color.identifier = .init("textEffectColor"); color.target = self; color.action = #selector(change(_:))
                color.widthAnchor.constraint(equalToConstant: 44).isActive = true
                inputs["textEffectColor"] = color; addArrangedSubview(color)
            }
        }
        updateAvailability()
        // Newly added controls need their space before the editor repositions the bar.
        frame.size = fittingSize
    }
    func closeColorPicker() {
        for color in inputs.values.compactMap({ $0 as? NSColorWell }) where color.isActive { color.deactivate() }
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { closeColorPicker() }
        super.viewWillMove(toWindow: newWindow)
    }
    private func updateAvailability() {
        if let color = inputs["textEffectColor"] as? NSColorWell {
            let title = style.textStyle == "底色" ? "文字底色" : "文字描边颜色"
            if style.textStyle == "普通", color.isActive { color.deactivate() }
            color.isHidden = style.textStyle == "普通"
            color.color = style.textStyle == "底色" ? style.textBackgroundColor : style.textStrokeColor
            color.toolTip = title; color.setAccessibilityLabel(title)
        }
        inputs["size"]?.isEnabled = !(["rectangle", "ellipse"].contains(tool) && style.filled) && !(tool == "mosaic" && style.region)
        inputs["strength"]?.isEnabled = style.effect != "plain"
        inputs["color"]?.isEnabled = tool != "pencil" || style.effect == "plain"
        if inputs["color"]?.isEnabled == false { closeColorPicker() }
        inputs["size"]?.toolTip = !((inputs["size"]?.isEnabled) ?? true) ? "当前模式不使用线宽或笔刷大小" : "标注大小"
        inputs["strength"]?.toolTip = style.effect == "plain" ? "切换为毛玻璃或马赛克后可调整强度" : "特效强度"
        inputs["color"]?.toolTip = tool == "pencil" && style.effect != "plain" ? "特效使用原图颜色，普通画笔可设置颜色" : "标注颜色"
    }
    private func addSlider(_ title: String, key: String, value: Double, range: ClosedRange<Double>) {
        let valueLabel = label(String(Int(value)), size: 11); values[key] = valueLabel
        valueLabel.widthAnchor.constraint(equalToConstant: 27).isActive = true
        let slider = NSSlider(value: value, minValue: range.lowerBound, maxValue: range.upperBound, target: self, action: #selector(change(_:)))
        inputs[key] = slider
        slider.identifier = .init(key); slider.isContinuous = true
        slider.setAccessibilityLabel(title); slider.toolTip = title
        slider.widthAnchor.constraint(equalToConstant: 72).isActive = true
        addArrangedSubview(stack([label(title, size: 11), slider, valueLabel], vertical: false, spacing: 4))
    }
    private func checkbox(_ title: String, key: String, value: Bool) {
        let button = NSButton(checkboxWithTitle: title, target: self, action: #selector(change(_:)))
        inputs[key] = button
        button.toolTip = title
        button.identifier = .init(key); button.state = value ? .on : .off; button.font = .systemFont(ofSize: 11)
        addArrangedSubview(button)
    }
    private func popup(_ title: String, key: String, titles: [String], ids: [String]? = nil, selected: String) {
        let popup = NSPopUpButton(); popup.addItems(withTitles: titles)
        for (index, item) in popup.itemArray.enumerated() { item.representedObject = (ids ?? titles)[index] }
        popup.selectItem(at: (ids ?? titles).firstIndex(of: selected) ?? 0)
        inputs[key] = popup
        popup.identifier = .init(key); popup.target = self; popup.action = #selector(change(_:)); popup.font = .systemFont(ofSize: 11)
        popup.setAccessibilityLabel(title); popup.toolTip = title
        addArrangedSubview(popup)
    }
    @objc private func change(_ sender: NSControl) {
        let key = sender.identifier?.rawValue ?? ""
        switch key {
        case "color": style.color = (sender as! NSColorWell).color
        case "textEffectColor":
            if style.textStyle == "底色" { style.textBackgroundColor = (sender as! NSColorWell).color }
            else { style.textStrokeColor = (sender as! NSColorWell).color }
        case "size": style.size = CGFloat(sender.integerValue)
        case "opacity": style.opacity = CGFloat(sender.integerValue) / 100
        case "strength": style.strength = CGFloat(sender.integerValue)
        case "filled": style.filled = (sender as! NSButton).state == .on
        case "rounded": style.rounded = (sender as! NSButton).state == .on
        case "region": style.region = (sender as! NSButton).state == .on
        case "effect": style.effect = (sender as! NSPopUpButton).selectedItem?.representedObject as? String ?? "plain"
        case "fontName": style.fontName = (sender as! NSPopUpButton).titleOfSelectedItem ?? "系统默认"
        case "highlightShape": style.highlightShape = (sender as! NSPopUpButton).selectedItem?.representedObject as? String ?? "rectangle"
        case "textStyle": style.textStyle = (sender as! NSPopUpButton).titleOfSelectedItem ?? "普通"
        default: return
        }
        values[key]?.stringValue = String(sender.integerValue)
        updateAvailability(); onChange?(style)
    }
}
