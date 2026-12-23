import AppKit
import ToolboxUI

typealias HostTextStyle = ZBoxTextStyle

func hostLabel(_ text: String, _ style: HostTextStyle = .body) -> NSTextField {
    label(text, style)
}
