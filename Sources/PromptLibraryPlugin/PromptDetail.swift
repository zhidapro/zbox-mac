import PromptLibraryCore
import SwiftUI
import ToolboxUI

struct PromptDetail: View {
    @ObservedObject var model: LibraryModel
    let prompt: Prompt
    @FocusState private var focus: String?

    private var fields: [String: String] { model.values[prompt.id] ?? [:] }
    private var variables: [String] { prompt.variables }
    private var previewing: Bool { fields.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
    private var tint: Color { Color(Style.link) }
    private var secondary: Color { Color(Style.secondary) }

    var body: some View {
        GeometryReader { size in
            let pad: CGFloat = size.size.width < 500 ? 18 : 28
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            heading
                            Color(Style.line).frame(height: 1).padding(.vertical, 19)
                            Text(previewing ? model.t("成稿预览", "Preview") : model.t("提示词正文", "Prompt text"))
                                .font(.system(size: 14, weight: .semibold))
                            Text(highlighted).font(.system(size: 15)).lineSpacing(7)
                                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 13)
                                .environment(\.openURL, OpenURLAction { url in
                                    guard url.scheme == "prompt-field", let i = Int(url.lastPathComponent),
                                          variables.indices.contains(i) else { return .discarded }
                                    focus = variables[i]
                                    return .handled
                                })
                            if !variables.isEmpty {
                                variablesPanel(width: size.size.width - 2 * pad)
                                    .padding(.top, 24)
                            }
                        }.padding(.horizontal, pad).padding(.vertical, 24)
                    }
                    .onChange(of: focus) { _, value in
                        if let value { proxy.scrollTo(value) }
                    }
                    .onChange(of: model.missing) { _, name in
                        if let name { focus = name; proxy.scrollTo(name) }
                    }
                }
                Color(Style.line).frame(height: 1)
                actions(width: size.size.width).padding(.horizontal, pad).padding(.vertical, 16)
            }
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Text(prompt.title).font(.system(size: 23, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 10) {
                    Button { model.star(prompt) } label: {
                        Glyph(prompt.starred ? "star-filled" : "star", 19)
                            .foregroundStyle(prompt.starred ? model.starColor : secondary)
                            .frame(width: 30, height: 30).contentShape(Rectangle())
                    }
                    .help(prompt.starred ? model.t("取消星标", "Remove star") : model.t("添加星标", "Star prompt"))
                    .accessibilityIdentifier("prompt.star")
                    Button { model.edit(prompt) } label: {
                        HStack(spacing: 5) { Glyph("edit"); Text(model.t("编辑", "Edit")) }
                            .frame(height: 30).contentShape(Rectangle())
                    }.help("⌘ E").accessibilityIdentifier("prompt.edit")
                    Menu {
                        Button(model.t("创建副本", "Duplicate")) { model.edit(prompt, duplicate: true) }
                        Button(model.t("删除提示词", "Delete prompt"), role: .destructive) { model.delete(prompt) }
                    } label: {
                        Glyph("more", 18).frame(width: 30, height: 30)
                    }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                        .fixedSize().accessibilityLabel(model.t("更多操作", "More actions"))
                }.font(.system(size: 13)).foregroundStyle(secondary).fixedSize()
            }
            HStack(alignment: .top, spacing: 12) {
                Button { model.show(.group(prompt.groupID)) } label: {
                    HStack(spacing: 6) {
                        Glyph("folder").foregroundStyle(model.groupColor(prompt.groupID))
                        Text(model.groupName(prompt.groupID)).lineLimit(1)
                    }.font(.system(size: 13)).frame(height: 24).foregroundStyle(secondary)
                }.layoutPriority(1)
                if !prompt.tags.isEmpty { Tags(model: model, labels: prompt.tags) }
            }
            if !prompt.source.isEmpty, let url = URL(string: prompt.source), let host = url.host {
                Button { model.visit(url) } label: {
                    HStack(spacing: 4) {
                        Text(model.t("来源", "Source"))
                        Text(host).lineLimit(1)
                        Glyph("external", 13)
                    }.font(.system(size: 12)).foregroundStyle(tint)
                }.help(prompt.source).accessibilityIdentifier("prompt.source")
            }
        }
    }

    private var highlighted: AttributedString {
        var result = AttributedString()
        var start = prompt.text.startIndex
        let inputs = fields, names = variables
        for (name, range) in prompt.placeholders {
            result.append(AttributedString(prompt.text[start..<range.lowerBound]))
            let value = inputs[name, default: ""]
            let display = value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? String(prompt.text[range]) : value
            var token = AttributedString(display)
            token.backgroundColor = Color(Style.soft)
            token.foregroundColor = tint
            token.font = .system(size: 14, weight: .medium)
            if let i = names.firstIndex(of: name) { token.link = URL(string: "prompt-field://input/\(i)") }
            result.append(token)
            start = range.upperBound
        }
        result.append(AttributedString(prompt.text[start...]))
        return result
    }

    private func variablesPanel(width: CGFloat) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 13, alignment: .top), count: width < 405 || variables.count == 1 ? 1 : 2)
        return VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 7) {
                Glyph("braces", 17).foregroundStyle(tint)
                Text(model.t("填入变量", "Fill variables")).font(.system(size: 14, weight: .semibold))
                Spacer()
                Button {
                    model.values.removeValue(forKey: prompt.id)
                    model.missing = nil
                } label: {
                    HStack(spacing: 4) { Glyph("undo", 14); Text(model.t("重置", "Reset")) }
                        .font(.system(size: 12)).foregroundStyle(secondary)
                }
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                ForEach(variables, id: \.self) { name in
                    field(name).id(name)
                }
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 17)
        .background(Color(Style.adaptive(0xF7F9FC, 0x253240, clearSky: 0xF7F8FA, warm: 0xF6F4EF, rose: 0xF8F5F5,
                                         lavender: 0xF4F1FF, minimal: (0xF9F9F9, 0x212121))), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color(Style.line)))
    }

    private func field(_ name: String) -> some View {
        let binding = Binding(get: { fields[name, default: ""] }, set: { value in
            model.values[prompt.id, default: [:]][name] = value
            if model.missing == name { model.missing = nil }
        })
        return VStack(alignment: .leading, spacing: 6) {
            Text(name).foregroundStyle(secondary)
            TextField(model.t("填写\(name)", "Enter \(name)"), text: binding, axis: .vertical)
                .textFieldStyle(.plain).lineLimit(1...7).focused($focus, equals: name)
                .padding(.horizontal, 11).padding(.vertical, 9).frame(minHeight: 38)
                .background(Color(Style.surface), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(
                    model.missing == name ? Color.red : Color(focus == name ? Style.accent : Style.line)))
                .accessibilityLabel(name)
        }.font(.system(size: 13))
    }

    private func actions(width: CGFloat) -> some View {
        HStack(spacing: 10) {
            if width >= (model.english ? 565 : 440) {
                Text(model.t("已复制 \(prompt.copyCount) 次", "Copied \(prompt.copyCount) times"))
                    .font(.system(size: 12)).foregroundStyle(Color(Style.secondary)).lineLimit(1)
            }
            Spacer(minLength: 0)
            if !variables.isEmpty {
                Button { model.copy(template: true) } label: {
                    HStack(spacing: 6) { Glyph("copy", 15); Text(model.t("复制模板", "Copy template")) }
                }.buttonStyle(LibraryButton()).accessibilityIdentifier("prompt.copy-template")
            }
            Button { model.copy() } label: {
                HStack(spacing: 7) {
                    Glyph("copy")
                    Text(variables.isEmpty ? model.t("复制提示词", "Copy prompt") : model.t("复制成稿", "Copy result"))
                    if width > 510 { Text("⌘ ↵").font(.system(size: 12)).opacity(0.9) }
                }
            }.buttonStyle(LibraryButton(primary: true)).help("⌘ Return").accessibilityIdentifier("prompt.copy")
        }
    }
}
