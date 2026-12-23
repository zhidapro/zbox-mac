import AppKit
import HotNewsCore
import SwiftUI
import ToolboxUI

extension View {
    func panel(radius: CGFloat = 12) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        return background(Color(Style.surface)).clipShape(shape).overlay(shape.strokeBorder(Color(Style.line)))
    }
}

struct Glyph: View {
    let name: String
    var size: CGFloat = 16
    var body: some View {
        Group {
            if let image = Assets.image("ui/" + name + ".svg") {
                Image(nsImage: image).renderingMode(.template).resizable()
            } else if name == "list" {
                VStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { _ in
                        HStack(spacing: 3) { Circle().frame(width: 2); Capsule() }.frame(height: 2)
                    }
                }
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct SourceIcon: View {
    let feed: FeedID
    var size: CGFloat = 26
    private static let images = Dictionary(uniqueKeysWithValues: FeedID.allCases.compactMap { id -> (FeedID, NSImage)? in
        guard let url = Bundle.main.url(forResource: id.rawValue, withExtension: "png", subdirectory: "HotNewsIcons"),
              let image = NSImage(contentsOf: url) else { return nil }
        return (id, image)
    })

    var body: some View {
        if let image = Self.images[feed] {
            Image(nsImage: image).renderingMode(feed == .github ? .template : .original)
                .resizable().interpolation(.high).frame(width: size, height: size)
                .foregroundStyle(Color(Style.ink))
                .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .circular)).accessibilityHidden(true)
        }
    }
}

struct NewsView: View {
    @ObservedObject var model: NewsModel
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 12) {
            toolbar.padding(.vertical, 8)
            if model.cacheError {
                warning(model.t("本地缓存操作失败，当前窗口仍可使用。", "Local cache unavailable. You can continue browsing.")) {
                    dismiss { model.cacheError = false }
                }
            }
            if model.openError {
                warning(model.t("无法打开链接，请检查默认浏览器。", "Unable to open the link. Check your default browser.")) {
                    dismiss { model.openError = false }
                }
            }
            if !model.failures.isEmpty {
                warning(failureText) {
                    Button(model.t("重试失败渠道", "Retry failed sources")) { model.refresh(Array(model.failures)) }
                }
            }
            if model.enabled.isEmpty {
                message("grid", model.t("还没有开启渠道", "No sources enabled"), model.t("选择渠道", "Choose sources"), model.openSettings)
            } else if model.list {
                fullList
            } else {
                results
            }
        }
        .padding(.horizontal, 22).padding(.top, 12).padding(.bottom, 22)
        .foregroundStyle(Color(Style.ink)).font(ZBoxTextStyle.reading.swiftUIFont).buttonStyle(.plain)
        .tint(Color(Style.accent))
        .background(Color(Style.adaptive(0xF7F9FC, 0x18212E)))
        .onChange(of: searching) { _, new in model.focusSearch = new }
        .onChange(of: model.focusSearch) { _, new in searching = new }
    }

    private var failureText: String {
        let count = model.failures.count
        let cached = model.failures.contains { model.boards[$0] != nil }
        return model.t("\(count) 个渠道未更新。" + (cached ? "标有「缓存」的榜单为上次获取的内容。" : "可单独重试或前往平台查看。"),
                       "\(count) sources unavailable. " + (cached ? "Cached results are marked." : "Retry or visit the site."))
    }

    private func warning<Actions: View>(_ text: String, @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing: 8) {
            Glyph(name: "warn")
            Text(text)
            Spacer()
            actions()
        }
        .font(ZBoxTextStyle.caption.swiftUIFont).padding(.horizontal, 12).padding(.vertical, 8)
        .foregroundStyle(Color(Style.adaptive(0xA05420, 0xFFC08B)))
        .background(Color(Style.adaptive(0xFFF3E6, 0x47342B)), in: RoundedRectangle(cornerRadius: 8))
    }

    private func dismiss(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { Glyph(name: "close", size: 13) }.accessibilityLabel(model.t("关闭", "Dismiss"))
    }

    private var metadata: String {
        let count = model.shown.reduce(0) { $0 + model.stories($1).count }
        let numFeeds = model.sections.count
        let scope = model.selected?.name(english: model.english) ?? model.t("\(numFeeds) 个渠道", "\(numFeeds) sources")
        var parts = [scope, model.t("\(count) 条热点", "\(count) items")]
        if !model.loading.isEmpty {
            parts.append(model.t("正在刷新…", "Refreshing…"))
        } else if let latest = model.shown.compactMap({model.boards[$0]?.fetched}).max() {
            let time = model.time(latest)
            parts.append(model.t(time + " 获取", "Fetched " + time))
        }
        return parts.joined(separator: "   ·   ")
    }

    private var searchPrompt: String {
        if model.selected == .x { return model.t("搜索帖子或作者", "Posts or authors") }
        return model.selected == nil ? model.t("搜索全部热点", "Search all stories") : model.t("搜索当前渠道", "Search this source")
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            if let image = Assets.lightAppIcon {
                Image(nsImage: image).resizable().frame(width: 46, height: 46).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(model.term.isEmpty ? (model.list ? model.t("完整榜单", "Full rankings") : model.t("热点总览", "Top stories")) : model.t("搜索结果", "Search results"))
                    .font(ZBoxTextStyle.windowTitle.swiftUIFont)
                Text(metadata).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(Color(Style.secondary)).lineLimit(1)
            }.layoutPriority(1)
            Spacer(minLength: 0)
            HStack(spacing: 7) {
                Glyph(name: "search", size: 17)
                TextField(searchPrompt, text: $model.query)
                    .textFieldStyle(.plain).font(ZBoxTextStyle.body.swiftUIFont).focused($searching)
                    .foregroundStyle(Color(Style.ink)).accessibilityIdentifier("news.search")
                if model.query.isEmpty {
                    Text("⌘ F").font(ZBoxTextStyle.caption.swiftUIFont).padding(.horizontal, 4).padding(.vertical, 1).panel(radius: 4)
                } else {
                    Button { model.query = ""; model.focusSearch = true } label: { Glyph(name: "close", size: 14) }
                        .accessibilityLabel(model.t("清空搜索", "Clear search"))
                }
            }
            .padding(.horizontal, 10).frame(minWidth: 150, maxWidth: 238).frame(height: 34)
            .foregroundStyle(Color(Style.muted)).panel(radius: 8)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(searching ? Color(Style.accent) : .clear))
            HStack(spacing: 2) {
                layoutButton(false, name: "grid", label: model.t("热点总览", "Overview"))
                layoutButton(true, name: "list", label: model.t("完整榜单", "Full rankings"))
            }.padding(3).panel(radius: 8)
            Button { model.refresh(model.enabled) } label: {
                HStack(spacing: 6) {
                    if model.loading.isEmpty { Glyph(name: "refresh") }
                    else { ProgressView().controlSize(.small) }
                    Text(model.t("刷新", "Refresh"))
                }
                .font(ZBoxTextStyle.control.swiftUIFont).padding(.horizontal, 15).frame(height: 34)
                .foregroundStyle(Color(Style.primaryInk)).background(Color(Style.accent), in: RoundedRectangle(cornerRadius: 8))
            }
            .help(model.t("刷新已开启的渠道 (⌘R)", "Refresh enabled sources (⌘R)"))
            .disabled(!model.loading.isEmpty || model.enabled.isEmpty).accessibilityIdentifier("news.refresh")
        }.frame(height: 54)
    }

    private func layoutButton(_ list: Bool, name: String, label: String) -> some View {
        Button { model.present(list: list) } label: {
            Glyph(name: name).frame(width: 34, height: 28)
                .foregroundStyle(Color(model.list == list ? Style.link : Style.secondary))
                .background(model.list == list ? Color(Style.soft) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }.help(label).accessibilityLabel(label).accessibilityIdentifier("news." + name)
    }

    private var fullList: some View {
        HStack(alignment: .top, spacing: 14) {
            ScrollView {
                VStack(spacing: 3) {
                    channelButton(nil)
                    Divider().padding(.vertical, 7)
                    ForEach(model.enabled, id: \.self) { id in channelButton(id) }
                }.padding(10)
            }.frame(width: 190).panel()
            results.panel()
        }
    }

    private func channelButton(_ id: FeedID?) -> some View {
        let count = id.map { model.stories($0).count } ?? model.enabled.reduce(0) { $0 + model.stories($1).count }
        let chosen = model.selected == id
        return Button { model.present(list: true, feed: id) } label: {
            HStack(spacing: 9) {
                if let id { SourceIcon(feed: id, size: 21) }
                else { Glyph(name: "grid").frame(width: 21) }
                Text(id == .github ? "GitHub" : id?.name(english: model.english) ?? model.t("全部渠道", "All sources"))
                    .font(chosen ? ZBoxTextStyle.control.swiftUIFont : ZBoxTextStyle.body.swiftUIFont)
                    .lineLimit(1).minimumScaleFactor(0.9)
                Spacer(minLength: 0)
                Text(String(count)).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(Color(Style.secondary))
            }
            .foregroundStyle(Color(chosen ? Style.link : Style.ink))
            .padding(.horizontal, 10).frame(height: 40)
            .background(chosen ? Color(Style.soft) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }.accessibilityIdentifier("news.select." + (id?.rawValue ?? "all"))
    }

    private func message(_ glyph: String, _ text: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        VStack(spacing: 14) {
            Glyph(name: glyph, size: 30).foregroundStyle(Color(Style.muted))
            Text(text).font(ZBoxTextStyle.headline.swiftUIFont)
            Button(title, action: action).font(ZBoxTextStyle.control.swiftUIFont).foregroundStyle(Color(Style.link)).padding(.horizontal, 14).frame(height: 32).panel(radius: 7)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var results: some View {
        if model.sections.isEmpty {
            if !model.loading.isEmpty { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            else {
                message("search", model.t("未找到相关热点", "No matching stories"), model.t("清空搜索", "Clear search")) { model.query = "" }
            }
        } else if model.shown.allSatisfy({ model.boards[$0] == nil && !model.failures.contains($0) && !model.loading.contains($0) }) {
            message("clock", model.t("暂无热点", "No stories yet"), model.t("刷新榜单", "Refresh feeds")) { model.refresh(model.shown) }
        } else {
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    ScrollView {
                        if model.list {
                            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                                ForEach(model.sections, id: \.self) { id in
                                    Section {
                                        NewsRows(model: model, feed: id, height: 42)
                                    } header: {
                                        BoardHeader(model: model, feed: id)
                                    }
                                }
                            }
                        } else {
                            let columns = min(geometry.size.width >= 975 ? 3 : 2, model.sections.count)
                            let row: CGFloat = geometry.size.height < 500 ? 30 : 33
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: columns), spacing: 14) {
                                ForEach(model.sections, id: \.self) { id in
                                    VStack(spacing: 0) {
                                        BoardHeader(model: model, feed: id)
                                        VStack(spacing: 0) {
                                            NewsRows(model: model, feed: id, height: row)
                                        }
                                        .padding(.horizontal, 9).padding(.top, 6).padding(.bottom, 10)
                                    }.panel()
                                }
                            }
                        }
                    }
                    .id(model.selected?.rawValue ?? (model.list ? "all" : "grid"))
                    .onChange(of: model.cursor) { _, value in if let value { proxy.scrollTo(value) } }
                }
            }
        }
    }
}
