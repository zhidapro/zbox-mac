import AppKit
import PromptLibraryCore
import SwiftUI
import ToolboxUI

private struct EditorPanel<Fields: View>: View {
    let title: String
    let english: Bool
    let isGroup: Bool
    let error: String?
    let dirty: Bool
    let onSave: () -> Void
    let onCancel: () -> Void
    let onDirtyChanged: (Bool) -> Void
    @ViewBuilder let fields: () -> Fields

    @State private var fieldsHeight: CGFloat = 520

    private func cancel() {
        if dirty && !presentReminder(title: english ? "Discard changes?" : "放弃这次修改？",
                                     message: english ? "Your unsaved changes will be lost." : "尚未保存的内容会丢失。",
                                     primary: english ? "Keep editing" : "继续编辑",
                                     secondary: english ? "Discard" : "放弃修改") { return }
        onCancel()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(isGroup ? ZBoxTextStyle.sectionTitle.swiftUIFont : ZBoxTextStyle.windowTitle.swiftUIFont)
                Spacer()
                if !isGroup {
                    Button(action: cancel) {
                        Glyph("close", 17).foregroundStyle(Color(Style.secondary))
                            .frame(width: 30, height: 30).contentShape(Rectangle())
                    }.accessibilityLabel(english ? "Close editor" : "关闭编辑器")
                }
            }.padding(.bottom, 15)
            // Keep the action row available even at the minimum window height.
            ScrollView {
                fields().onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fieldsHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: ceil(fieldsHeight))
            if let error {
                Text(error).font(ZBoxTextStyle.caption.swiftUIFont)
                    .foregroundStyle(Color(Style.adaptive(0xBD3941, 0xFF9999)))
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                    .accessibilityIdentifier("prompt.editor.error")
            }
            HStack(spacing: 10) {
                Spacer()
                Button(action: cancel) {
                    Text(english ? "Cancel" : "取消").frame(width: 112, height: 32)
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(Style.line)))
                        .contentShape(Rectangle())
                }.keyboardShortcut(.cancelAction).accessibilityIdentifier("prompt.editor.cancel")
                Button(action: onSave) {
                    Text(english ? "Save" : "保存").frame(width: 112, height: 32)
                        .foregroundStyle(Color(Style.primaryInk))
                        .background(Color(Style.accent), in: RoundedRectangle(cornerRadius: 8))
                }
                .keyboardShortcut(.return, modifiers: .command)
                .help(english ? "Save (⌘ Return)" : "保存 (⌘ Return)")
                .accessibilityIdentifier("prompt.editor.save")
            }
            .font(ZBoxTextStyle.control.swiftUIFont).padding(.top, 20)
        }
        .padding(24).frame(width: isGroup ? 400 : 586)
        .buttonStyle(.plain).font(ZBoxTextStyle.body.swiftUIFont).foregroundStyle(Color(Style.ink))
        .tint(Color(Style.accent))
        .background(RoundedRectangle(cornerRadius: 15).fill(Color(Style.surface))
            .shadow(color: .black.opacity(0.15), radius: 18, y: 8))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Color(Style.line)))
        .padding(.vertical, 14)
        .onChange(of: dirty) { _, value in onDirtyChanged(value) }
        .onDisappear { onDirtyChanged(false) }
    }
}

private extension View {
    func editorField(focused: Bool = false) -> some View {
        textFieldStyle(.plain).padding(.horizontal, 11).frame(maxWidth: .infinity, minHeight: 38)
            .background(Color(Style.surface), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(focused ? Style.accent : Style.line)))
    }
}

private func groupError(_ name: String, excluding id: UUID? = nil, groups: [PromptGroup], english: Bool) -> String? {
    if name.isEmpty { return english ? "Enter a group name." : "请填写分组名称。" }
    if ["未分组", "ungrouped"].contains(name.lowercased()) ||
        groups.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
        return english ? "This group name is already in use." : "这个分组名称已存在，请换一个。"
    }
    return nil
}

struct GroupEditor: View {
    let group: PromptGroup?
    let groups: [PromptGroup]
    let english: Bool
    let onSave: (PromptGroup) -> String?
    let onCancel: () -> Void
    let onDirtyChanged: (Bool) -> Void

    @State private var name: String
    @State private var error: String?
    @FocusState private var focused: Bool

    init(group: PromptGroup?, groups: [PromptGroup], english: Bool, onSave: @escaping (PromptGroup) -> String?,
         onCancel: @escaping () -> Void, onDirtyChanged: @escaping (Bool) -> Void = { _ in }) {
        self.group = group
        self.groups = groups
        self.english = english
        self.onSave = onSave
        self.onCancel = onCancel
        self.onDirtyChanged = onDirtyChanged
        _name = State(initialValue: group?.name ?? "")
    }

    var body: some View {
        let title = group == nil ? (english ? "New group" : "新建分组") : (english ? "Rename group" : "重命名分组")
        EditorPanel(title: title, english: english, isGroup: true, error: error, dirty: name != (group?.name ?? ""),
                    onSave: save, onCancel: onCancel, onDirtyChanged: onDirtyChanged) {
            VStack(alignment: .leading, spacing: 6) {
                Text(english ? "Group name" : "分组名称").font(ZBoxTextStyle.control.swiftUIFont)
                TextField(english ? "e.g. Product research" : "例如，产品调研", text: $name)
                    .focused($focused).editorField(focused: focused)
                    .onSubmit(save).onChange(of: name) { _, _ in error = nil }
                    .accessibilityLabel(english ? "Group name" : "分组名称")
                    .accessibilityIdentifier("prompt.group.name")
            }
        }.onAppear { focused = true }
    }

    private func save() {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let issue = groupError(value, excluding: group?.id, groups: groups, english: english) {
            error = issue
            focused = true
            return
        }
        error = onSave(PromptGroup(id: group?.id ?? UUID(), name: value))
    }
}

struct PromptEditor: View {
    let prompt: Prompt
    let groups: [PromptGroup]
    let isNew: Bool
    let collecting: Bool
    let english: Bool
    let onSave: (Prompt, PromptGroup?) -> String?
    let onCancel: () -> Void
    let onDirtyChanged: (Bool) -> Void

    private enum Field { case title, tags, group, text, source }
    @FocusState private var focus: Field?
    @State private var draft: Prompt
    @State private var tags: String
    @State private var addingGroup = false
    @State private var groupName = ""
    @State private var error: String?
    @State private var selection: TextSelection?

    init(prompt: Prompt, groups: [PromptGroup], isNew: Bool, collecting: Bool, english: Bool,
         onSave: @escaping (Prompt, PromptGroup?) -> String?, onCancel: @escaping () -> Void,
         onDirtyChanged: @escaping (Bool) -> Void = { _ in }) {
        self.prompt = prompt
        self.groups = groups
        self.isNew = isNew
        self.collecting = collecting
        self.english = english
        self.onSave = onSave
        self.onCancel = onCancel
        self.onDirtyChanged = onDirtyChanged
        _draft = State(initialValue: prompt)
        _tags = State(initialValue: prompt.tags.joined(separator: ", "))
    }

    private func t(_ cn: String, _ en: String) -> String { english ? en : cn }

    private var dirty: Bool {
        draft != prompt || tags != prompt.tags.joined(separator: ", ") || (addingGroup && !groupName.isEmpty)
    }

    private var heading: String {
        if collecting { return t("收录提示词", "Save a prompt") }
        return isNew ? t("新建提示词", "New prompt") : t("编辑提示词", "Edit prompt")
    }

    var body: some View {
        EditorPanel(title: heading, english: english, isGroup: false, error: error, dirty: dirty,
                    onSave: save, onCancel: onCancel, onDirtyChanged: onDirtyChanged) {
            VStack(alignment: .leading, spacing: 15) {
                input(.title, label: t("标题", "Title"), placeholder: t("给提示词起一个容易搜索的名字", "Enter a searchable name"), text: $draft.title)
                HStack(alignment: .top, spacing: 14) {
                    groupPicker.frame(width: 206)
                    input(.tags, label: t("标签", "Tags"), placeholder: t("用逗号分隔多个标签", "Separate tags with commas"),
                          text: $tags, optional: true)
                }
                if addingGroup {
                    input(.group, label: t("新分组名称", "New group name"), placeholder: t("输入分组名称", "Enter a group name"), text: $groupName)
                        .onAppear { focus = .group }
                }
                bodyField
                input(.source, label: t("来源链接", "Source link"), placeholder: "https://", text: $draft.source, optional: true)
                Toggle(t("添加到我的星标", "Add to starred"), isOn: $draft.starred).toggleStyle(.checkbox)
                    .accessibilityIdentifier("prompt.editor.starred")
            }
        }
        .onAppear { focus = .title }
        .onChange(of: draft) { _, _ in error = nil }
        .onChange(of: groupName) { _, _ in error = nil }
        .onChange(of: addingGroup) { _, _ in error = nil }
        .onChange(of: tags) { _, _ in error = nil }
    }

    private func input(_ field: Field, label: String, placeholder: String, text: Binding<String>, optional: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(label).font(ZBoxTextStyle.control.swiftUIFont)
                if optional {
                    Text(t("（选填）", "(optional)")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(Color(Style.muted))
                }
            }
            TextField(placeholder, text: text)
                .focused($focus, equals: field).editorField(focused: focus == field)
                .accessibilityLabel(label).accessibilityIdentifier("prompt.editor.\(field)")
        }
    }

    private var groupPicker: some View {
        let ungrouped = t("未分组", "Ungrouped"), add = t("新建分组…", "New group…")
        let current = groups.first { $0.id == draft.groupID }?.name ?? ungrouped
        return VStack(alignment: .leading, spacing: 6) {
            Text(t("分组", "Group")).font(ZBoxTextStyle.control.swiftUIFont)
            Menu {
                ForEach(groups) { group in
                    Button(group.name) { addingGroup = false; draft.groupID = group.id }
                }
                Button(ungrouped) { addingGroup = false; draft.groupID = nil }
                Divider()
                Button(add) { addingGroup = true }
            } label: {
                HStack {
                    Text(addingGroup ? add : current).lineLimit(1)
                    Spacer()
                    Glyph("down", 14).foregroundStyle(Color(Style.secondary))
                }.editorField().contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .accessibilityLabel(t("分组", "Group")).accessibilityValue(addingGroup ? add : current)
            .accessibilityIdentifier("prompt.editor.groupPicker")
        }
    }

    private var bodyField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(t("提示词正文", "Prompt text")).font(ZBoxTextStyle.control.swiftUIFont)
                Spacer()
                Button(action: insertVariable) {
                    HStack(spacing: 5) {
                        Glyph("braces", 14)
                        Text(t("插入变量", "Insert variable"))
                    }.font(ZBoxTextStyle.control.swiftUIFont).foregroundStyle(Color(Style.link))
                }.accessibilityIdentifier("prompt.editor.insert")
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $draft.text, selection: $selection)
                    .focused($focus, equals: .text).scrollContentBackground(.hidden)
                    .lineSpacing(4).padding(.horizontal, 6).padding(.vertical, 9)
                    .accessibilityLabel(t("提示词正文", "Prompt text")).accessibilityIdentifier("prompt.editor.text")
                if draft.text.isEmpty {
                    Text(collecting ? t("粘贴你收集的提示词，再按需修改", "Paste a prompt from the site and customize it")
                                    : t("输入或粘贴提示词内容", "Type or paste a prompt"))
                        .foregroundStyle(Color(Style.muted)).padding(.horizontal, 11).padding(.vertical, 9)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .frame(height: 180)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(focus == .text ? Style.accent : Style.line)))
            Text(t("用 {{变量名}} 标记每次需要替换的内容，如 {{文章主题}}。", "Mark text to fill in each time with {{variable}}, such as {{topic}}."))
                .font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(Color(Style.muted)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func insertVariable() {
        var text = draft.text
        var range = text.endIndex..<text.endIndex
        if let selection, case .selection(let selected) = selection.indices { range = selected }
        let selected = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
        if selected.utf16.count > 40 || selected.rangeOfCharacter(from: .newlines.union(CharacterSet(charactersIn: "{}"))) != nil {
            error = t("变量名最多 40 个字符，不能含换行或花括号。", "Use up to 40 characters without line breaks or braces.")
            return
        }
        let name = selected.isEmpty ? t("变量名", "variable") : selected
        let offset = range.lowerBound.utf16Offset(in: text) + 2
        text.replaceSubrange(range, with: "{{" + name + "}}")
        draft.text = text
        focus = .text
        let start = String.Index(utf16Offset: offset, in: text)
        let end = String.Index(utf16Offset: offset + name.utf16.count, in: text)
        selection = TextSelection(range: start..<end)
        // AppKit can move the caret past the braces after appending to a TextEditor.
        let target = NSRange(start..<end, in: text)
        DispatchQueue.main.async { [text] in
            guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView, !editor.isFieldEditor,
                  editor.string == text, editor.selectedRange().location == text.utf16.count else { return }
            editor.setSelectedRange(target)
            editor.scrollRangeToVisible(target)
        }
    }

    private func save() {
        var result = draft
        result.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        result.text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        result.source = draft.source.trimmingCharacters(in: .whitespacesAndNewlines)
        result.tags = Prompt.parseTags(tags)
        guard !result.title.isEmpty else {
            error = t("请填写提示词标题。", "Enter a title.")
            focus = .title
            return
        }
        guard !result.text.isEmpty else {
            error = t("请填写提示词正文。", "Enter prompt text.")
            focus = .text
            return
        }
        guard Prompt.isValidSource(result.source) else {
            error = t("请填写以 https:// 或 http:// 开头的完整网页链接。", "Enter a complete https:// or http:// URL.")
            focus = .source
            return
        }
        var newGroup: PromptGroup?
        if addingGroup {
            let name = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
            if let issue = groupError(name, groups: groups, english: english) {
                error = issue
                focus = .group
                return
            }
            newGroup = PromptGroup(name: name)
            result.groupID = newGroup?.id
        }
        error = onSave(result, newGroup)
    }
}
