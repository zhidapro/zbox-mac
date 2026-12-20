import PromptLibraryCore
import SwiftUI
import ToolboxUI

struct LibrarySidebar: View {
    @ObservedObject var model: LibraryModel
    @State private var showTags = false
    @State private var hovered: LibraryScope?

    private var tags: [String] {
        model.allTags.filter(model.tags.contains) + model.allTags.filter { !model.tags.contains($0) }.prefix(max(0, 6 - model.tags.count))
    }

    var body: some View {
        VStack(spacing: 0) {
            Button { model.create() } label: {
                HStack(spacing: 7) {
                    Glyph("plus", 17)
                    Text(model.t("新建提示词", "New prompt")).font(.system(size: 14, weight: .medium))
                }.frame(maxWidth: .infinity)
            }.buttonStyle(LibraryButton(primary: true)).help("⌘ N")
                .padding(.horizontal, 15).padding(.top, 18).padding(.bottom, 13)
                .accessibilityIdentifier("prompt.new")
            ScrollView {
                VStack(spacing: 3) {
                    row(.all, glyph: "grid")
                    row(.starred, glyph: "star")
                    row(.recent, glyph: "clock")
                    section(model.t("分组", "Groups")) {
                        Button { model.editor = .group(nil) } label: { Glyph("plus").frame(width: 24, height: 22) }
                            .accessibilityIdentifier("prompt.group.new").help(model.t("新建分组", "New group"))
                    }
                    ForEach(model.library.groups) { group in
                        row(.group(group.id), glyph: "folder", group: group)
                    }
                    row(.group(nil), glyph: "folder")
                    if !model.allTags.isEmpty {
                        section(model.t("标签", "Tags")) {
                            Button { showTags.toggle() } label: { Glyph("more").frame(width: 24, height: 22) }
                                .help(model.t("全部标签", "All tags"))
                                .popover(isPresented: $showTags) { tagPicker }
                        }
                        Tags(model: model, labels: tags).padding(.horizontal, 10).padding(.top, 3)
                    }
                }.padding(.horizontal, 11).padding(.bottom, 12)
            }
            Color(Style.line).frame(height: 1)
            Button {
                model.searching = false
                model.market = true
            } label: {
                HStack(spacing: 9) {
                    let purple = Color(Style.adaptive(0x7956CF, 0xB69CFF, rose: 0xA8103D, minimal: (0x343434, 0xECECEC)))
                    Glyph("compass", 20).foregroundStyle(purple).frame(width: 29, height: 29)
                        .background(purple.opacity(0.13), in: RoundedRectangle(cornerRadius: 8))
                    Text(model.t("提示词市场", "Marketplace")).font(.system(size: 14, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                    Glyph("chevron", 14).foregroundStyle(Color(Style.muted))
                }
                .foregroundStyle(Color(model.market ? Style.link : Style.ink))
                .padding(.horizontal, 8).frame(height: 44)
                .background(model.market ? Color(Style.selection) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
            }.padding(11).accessibilityIdentifier("prompt.market")
        }.background(Color(Style.adaptive(0xF7F8FA, 0x18212E, clearSky: 0xF4F7FB, warm: 0xEBE8E0,
                                          rose: 0xF0E7E8, lavender: 0xECE8FF, minimal: (0xF9F9F9, 0x171717))))
    }

    private var tagPicker: some View {
        VStack(spacing: 12) {
            HStack {
                Text(model.t("全部标签", "All tags")).fontWeight(.semibold)
                Spacer()
                Button(model.t("清除筛选", "Clear filters")) { model.clearFilters(); showTags = false }
                    .foregroundStyle(Color(Style.link))
            }
            ScrollView {
                Tags(model: model, labels: model.allTags)
            }.frame(maxHeight: 250)
        }.buttonStyle(.plain).padding(16).frame(width: 285)
    }

    private func section<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        VStack(spacing: 8) {
            Color(Style.line).frame(height: 1)
            HStack {
                Text(title).font(.system(size: 12, weight: .medium)).padding(.leading, 3)
                Spacer()
                control()
            }.foregroundStyle(Color(Style.secondary))
        }.padding(.horizontal, 8).padding(.top, 9).padding(.bottom, 3)
    }

    private func row(_ scope: LibraryScope, glyph: String, group: PromptGroup? = nil) -> some View {
        let selected = !model.market && model.scope == scope
        let showMenu = group != nil && (hovered == scope || selected)
        return HStack(spacing: 0) {
            Button { model.show(scope) } label: {
                HStack(spacing: 9) {
                    Glyph(glyph, 17).foregroundStyle(glyph == "folder" ? model.groupColor(group?.id) : Color(selected ? Style.link : Style.secondary))
                    Text(model.title(scope)).font(.system(size: 13.5, weight: selected ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                    if !showMenu {
                        Text(String(model.counts[scope, default: 0])).font(.system(size: 12))
                            .foregroundStyle(Color(selected ? Style.link : Style.secondary)).padding(.trailing, 11)
                    }
                }
                .foregroundStyle(Color(selected ? Style.link : Style.ink))
                .padding(.leading, 11).frame(height: 34).contentShape(Rectangle())
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
            if let group, showMenu {
                Menu { groupActions(group) } label: { Glyph("more", 16).frame(width: 22, height: 25) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().padding(.trailing, 5)
                    .accessibilityLabel(model.t("管理分组", "Manage group"))
            }
        }
        .background(selected ? Color(Style.selection) : hovered == scope ? Color(Style.muted).opacity(0.10) : .clear,
                    in: RoundedRectangle(cornerRadius: 8))
        .onHover { inside in
            if inside { hovered = scope } else if hovered == scope { hovered = nil }
        }
        .contextMenu { if let group { groupActions(group) } }
    }

    @ViewBuilder private func groupActions(_ group: PromptGroup) -> some View {
        Button(model.t("重命名分组", "Rename group")) { model.editor = .group(group) }
        Button(model.t("删除分组", "Delete group"), role: .destructive) { model.removeGroup(group) }
    }
}

struct PromptList: View {
    @ObservedObject var model: LibraryModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            search.padding(.horizontal, 16).padding(.top, 18)
            HStack(spacing: 6) {
                Text(model.query.isEmpty ? model.title(model.scope) : model.t("搜索结果", "Results"))
                    .font(.system(size: 16, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(String(model.visible.count)).font(.system(size: 12)).foregroundStyle(Color(Style.muted))
                Spacer(minLength: 0)
                Menu {
                    ForEach(PromptSort.allCases, id: \.self) { key in
                        Button(orderTitle(key)) { model.order(key) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        if !model.english { Glyph("sort", 15) }
                        Text(orderTitle(model.sort))
                        Glyph("down", 12)
                    }.font(.system(size: 12)).foregroundStyle(Color(Style.secondary))
                }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                if !model.tags.isEmpty {
                    Button { model.clearFilters() } label: { Glyph("close", 12) }.help(model.t("清除筛选", "Clear filters"))
                }
            }.frame(height: 28).padding(.horizontal, model.english ? 13 : 18).padding(.top, 14).padding(.bottom, 7)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        if model.visible.isEmpty {
                            Text(model.t("暂无提示词", "No prompts")).font(.system(size: 13))
                                .foregroundStyle(Color(Style.muted)).padding(.vertical, 36)
                        }
                        ForEach(model.visible) { entry in
                            listRow(entry).id(entry.id)
                        }
                    }.padding(.horizontal, 9).padding(.bottom, 8)
                }
                .onChange(of: model.selection, initial: true) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
                .onChange(of: model.visible.first?.id) { _, first in
                    if let first, model.selection == first { proxy.scrollTo(first, anchor: .top) }
                }
            }
        }
    }

    private func orderTitle(_ key: PromptSort) -> String {
        switch key {
        case .edited: model.t("最近编辑", "Last edited")
        case .uses: model.t("复制次数", "Most copied")
        case .title: model.t("标题排序", "Title")
        case .recent: model.t("最近使用", "Last used")
        }
    }

    private var search: some View {
        HStack(spacing: 7) {
            Glyph("search").foregroundStyle(Color(Style.secondary))
            TextField(model.t("搜索标题、正文或标签", "Search prompts or tags"), text: $model.query)
                .textFieldStyle(.plain).font(.system(size: 13)).focused($focused).accessibilityIdentifier("prompt.search")
            if model.query.isEmpty {
                Text("⌘ F").font(.system(size: 11)).foregroundStyle(Color(Style.secondary))
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Color(Style.surface), in: RoundedRectangle(cornerRadius: 4))
            } else {
                Button { model.query = ""; focused = true } label: { Glyph("close", 13) }
                    .accessibilityLabel(model.t("清空搜索", "Clear search"))
            }
        }.padding(.horizontal, 10).frame(height: 36)
        .background(Color(Style.canvas), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(focused ? Style.accent : Style.line)))
        .onChange(of: focused) { _, value in model.searching = value }
        .onChange(of: model.searching, initial: true) { _, value in focused = value }
    }

    private func listRow(_ entry: Prompt) -> some View {
        let selected = model.selection == entry.id
        return Button {
            model.selection = entry.id
            model.searching = false
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(entry.title).font(.system(size: 14.5, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(Color(selected ? Style.link : Style.ink))
                    Spacer(minLength: 0)
                    if entry.starred { Glyph("star-filled", 15).foregroundStyle(model.starColor) }
                }
                Text(String(entry.text.prefix(150)).replacingOccurrences(of: "\n", with: " "))
                    .font(.system(size: 12.5)).foregroundStyle(Color(Style.secondary)).lineLimit(1)
                HStack(spacing: 6) {
                    Circle().fill(model.groupColor(entry.groupID)).frame(width: 7, height: 7)
                    Text(model.groupName(entry.groupID)).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(timestamp(entry.edited)).foregroundStyle(Color(Style.muted)).fixedSize()
                }.font(.system(size: 11.5)).foregroundStyle(Color(Style.secondary))
            }
            .padding(.horizontal, 12).frame(height: 96)
            .background(selected ? Color(Style.soft) : .clear, in: RoundedRectangle(cornerRadius: 9))
            .overlay(alignment: .bottom) {
                if !selected { Color(Style.line).opacity(0.75).frame(height: 1).padding(.horizontal, 12) }
            }.contentShape(Rectangle())
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func timestamp(_ date: Date) -> String {
        let interval = Date().timeIntervalSince(date)
        if interval >= 0 && interval < 60 { return model.t("刚刚", "Now") }
        if interval >= 60 && interval < 3600 {
            let minutes = Int(interval / 60)
            return model.t("\(minutes) 分钟前", "\(minutes)m ago")
        }
        if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if Calendar.current.isDateInYesterday(date) { return model.t("昨天", "Yesterday") }
        return date.formatted(date: .numeric, time: .omitted)
    }
}
