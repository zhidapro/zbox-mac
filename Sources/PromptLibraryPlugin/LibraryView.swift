import PromptLibraryCore
import SwiftUI
import ToolboxUI

struct Glyph: View {
    let name: String
    let size: CGFloat

    init(_ name: String, _ size: CGFloat = 16) {
        self.name = name
        self.size = size
    }

    // Keep extra symbols private to this app, alongside the shared 24 pt UI glyphs.
    private static let extras: [String: NSImage] = {
        let star = #"<path d="m12 2.85 2.88 5.81 6.41.94-4.65 4.53 1.1 6.38L12 17.49l-5.74 3.02 1.1-6.38L2.71 9.6l6.41-.94Z"/>"#
        let paths = [
            "star": star, "star-filled": "<g fill=\"black\">" + star + "</g>",
            "braces": #"<path d="M9 3H8a3 3 0 0 0-3 3v3c0 1.7-.7 3-2.5 3C4.3 12 5 13.3 5 15v3a3 3 0 0 0 3 3h1M15 3h1a3 3 0 0 1 3 3v3c0 1.7.7 3 2.5 3-1.8 0-2.5 1.3-2.5 3v3a3 3 0 0 1-3 3h-1"/>"#,
            "library": #"<rect x="3" y="4" width="18" height="14" rx="3"/><path d="m7 8 3 3-3 3m6 0h4M7 21h10"/>"#,
            "sort": #"<path d="M4 6h16M4 12h11M4 18h6"/>"#
        ]
        return paths.compactMapValues { path in
            let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" fill="none" stroke="black" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">"# + path + "</svg>"
            return NSImage(data: Data(svg.utf8))
        }
    }()

    var body: some View {
        if let image = Self.extras[name] ?? Assets.image("ui/" + name + ".svg") {
            Image(nsImage: image).renderingMode(.template).resizable()
                .frame(width: size, height: size).accessibilityHidden(true)
        }
    }
}

extension LibraryModel {
    func groupColor(_ id: UUID?) -> Color {
        guard let index = library.groups.firstIndex(where: { $0.id == id }) else { return Color(Style.muted) }
        let palette: [(UInt32, UInt32)] = [(0x4381EC, 0x78A6FF), (0x17A896, 0x4BCAB8), (0x9568DC, 0xB08AF6),
                                          (0xEE8A52, 0xFFA473), (0xDF6497, 0xFF94BC), (0x539E65, 0x86D48A)]
        let pair = palette[index % palette.count]
        return Color(Style.adaptive(pair.0, pair.1, minimal: (0x626262, 0xB4B4B4)))
    }

    var starColor: Color { Color(Style.adaptive(0xF4AA20, 0xFFBD47, minimal: (0x212121, 0xECECEC))) }
}

struct LibraryButton: ButtonStyle {
    var primary = false
    var height: CGFloat = 36
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium)).lineLimit(1)
            .padding(.horizontal, 13).frame(height: height)
            .foregroundStyle(Color(primary ? Style.primaryInk : Style.ink))
            .background(Color(primary ? Style.accent : Style.surface), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(primary ? .clear : Color(Style.line)))
            .contentShape(Rectangle()).opacity(configuration.isPressed ? 0.72 : 1)
    }
}

struct LibraryView: View {
    @ObservedObject var model: LibraryModel

    var body: some View {
        ZStack {
            if model.readFailed {
                VStack(spacing: 14) {
                    Glyph("warn", 28).foregroundStyle(Color(Style.muted))
                    Text(model.t("无法读取提示词库，原文件已保留。", "Could not read the library. The original file was preserved."))
                    Button(model.t("重试", "Retry"), action: model.load).buttonStyle(LibraryButton())
                }
            } else {
                workspace.id(model.skin).disabled(model.editor != nil).accessibilityHidden(model.editor != nil)
                if let editor = model.editor {
                    Color.black.opacity(0.18)
                    switch editor {
                    case let .prompt(prompt, isNew, collecting):
                        PromptEditor(prompt: prompt, groups: model.library.groups, isNew: isNew, collecting: collecting,
                                     english: model.english, onSave: model.save, onCancel: model.dismiss,
                                     onDirtyChanged: { model.dirty = $0 })
                    case .group(let group):
                        GroupEditor(group: group, groups: model.library.groups, english: model.english,
                                    onSave: model.saveGroup, onCancel: model.dismiss,
                                    onDirtyChanged: { model.dirty = $0 })
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(Style.surface)).foregroundStyle(Color(Style.ink))
        .font(.system(size: 14)).buttonStyle(.plain).tint(Color(Style.accent))
        .overlay(alignment: .bottom) {
            if let text = model.notice, model.editor == nil {
                Text(text).font(.system(size: 13)).foregroundStyle(Color(Style.surface))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Color(Style.ink), in: RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 40).padding(.bottom, 82).allowsHitTesting(false)
            }
        }
    }

    private var workspace: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                LibrarySidebar(model: model).frame(width: min(200, max(model.english ? 192 : 176, geometry.size.width * 0.174)))
                Color(Style.line).frame(width: 1)
                if model.market {
                    MarketView(english: model.english, onCollect: model.create, onVisit: model.visit)
                } else {
                    PromptList(model: model).frame(width: min(324, max(252, geometry.size.width * 0.28)))
                    Color(Style.line).frame(width: 1)
                    if let current = model.current {
                        PromptDetail(model: model, prompt: current).id(current.id)
                    } else { empty }
                }
            }
        }
    }

    private var empty: some View {
        let filtered = model.filtering
        let caption: (String, String, String)
        if filtered {
            caption = ("search", model.t("没有匹配的提示词", "No matches"), model.t("试试其他关键词，或清除当前筛选条件。", "Try another keyword or clear your filters."))
        } else {
            switch model.scope {
            case .starred:
                caption = ("star", model.t("还没有星标", "No starred prompts"), model.t("点击标题旁的星星，把常用的提示词放在这里。", "Select the star next to a title to keep it here."))
            case .recent:
                caption = ("clock", model.t("还没有使用记录", "Nothing copied yet"), model.t("复制过的提示词会显示在这里。", "Prompts you copy will appear here."))
            case .group:
                caption = ("folder", model.t("这个分组还是空的", "This group is empty"), model.t("新建提示词，或在编辑时把其他提示词移到这里。", "Create a prompt or edit one to move it here."))
            case .all:
                caption = ("library", model.t("还没有提示词", "No prompts yet"), model.t("新建第一条提示词，或去提示词市场寻找灵感。", "Create your first prompt or explore the marketplace."))
            }
        }
        return VStack(spacing: 11) {
            Glyph(caption.0, 30).foregroundStyle(Color(Style.link)).frame(width: 56, height: 56)
                .background(Color(Style.soft), in: RoundedRectangle(cornerRadius: 16)).padding(.bottom, 5)
            Text(caption.1).font(.system(size: 18, weight: .semibold))
            Text(caption.2).foregroundStyle(Color(Style.secondary)).font(.system(size: 13)).multilineTextAlignment(.center)
            HStack(spacing: 8) {
                if filtered {
                    Button(model.t("清除筛选", "Clear filters"), action: model.clearFilters)
                } else if model.scope == .recent || model.scope == .starred {
                    Button(model.t("查看全部提示词", "View all prompts")) { model.show(.all) }
                } else {
                    Button { model.create() } label: {
                        HStack(spacing: 6) { Glyph("plus"); Text(model.t("新建提示词", "New prompt")) }
                    }
                    Button(model.t("提示词市场", "Marketplace")) { model.market = true }.buttonStyle(LibraryButton())
                }
            }.buttonStyle(LibraryButton(primary: true)).padding(.top, 8)
        }.padding(22).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// Tags wrap at their intrinsic widths, including long user-defined labels.
private struct TagLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        layout(width: proposal.width ?? 220, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (item, frame) in zip(subviews, layout(width: bounds.width, subviews: subviews).frames) {
            item.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func layout(width: CGFloat, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        var x: CGFloat = 0, y: CGFloat = 0, frames: [CGRect] = []
        for item in subviews {
            let w = min(width, item.sizeThatFits(.unspecified).width)
            if x > 0 && x + w > width { x = 0; y += 31 }
            frames.append(CGRect(x: x, y: y, width: w, height: 24))
            x += w + 7
        }
        return (CGSize(width: width, height: frames.isEmpty ? 0 : y + 24), frames)
    }
}

struct Tags: View {
    @ObservedObject var model: LibraryModel
    let labels: [String]

    var body: some View {
        TagLayout {
            ForEach(labels, id: \.self) { tag in
                let chosen = model.tags.contains(tag)
                Button { model.toggle(tag) } label: {
                    Text("# " + tag).font(.system(size: 12)).lineLimit(1)
                        .padding(.horizontal, 8).frame(height: 24)
                        .foregroundStyle(Color(chosen ? Style.link : Style.secondary))
                        .background(Color(chosen ? Style.soft : Style.surface), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(chosen ? Style.accent : Style.line)))
                        .contentShape(Rectangle())
                }.help(tag).accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }
}
