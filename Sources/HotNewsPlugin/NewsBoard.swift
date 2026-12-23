import AppKit
import HotNewsCore
import SwiftUI
import ToolboxUI

extension NewsModel {
    func time(_ date: Date, dayOnly: Bool = false) -> String {
        let day = date.formatted(.dateTime.month(.twoDigits).day(.twoDigits))
        if dayOnly { return day }
        let time = date.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDateInToday(date) ? time : day + " " + time
    }

    func postAge(_ date: Date, at now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return t("刚刚", "Just now") }
        if minutes < 60 { return t("\(minutes) 分钟前", "\(minutes)m ago") }
        let hours = minutes / 60
        if hours < 24 { return t("\(hours) 小时前", "\(hours)h ago") }
        return t("\(hours / 24) 天前", "\(hours / 24)d ago")
    }

    func destination(_ kind: LinkKind) -> String {
        switch kind {
        case .article: return t("查看原文", "Article")
        case .search: return t("搜索热词", "Search")
        case .topic: return t("查看话题", "Topic")
        case .post: return t("查看帖子", "Post")
        case .event: return t("查看专题", "Story")
        case .note: return t("查看笔记", "Note")
        case .video: return t("观看视频", "Video")
        case .question: return t("查看问题", "Question")
        case .repository: return t("查看仓库", "Repository")
        }
    }

    func metric(_ text: String) -> String {
        guard english else { return text }
        for (suffix, unit) in [(" 个来源", " sources"), (" 分", " pts")] where text.hasSuffix(suffix) {
            return text.dropLast(suffix.count) + unit
        }
        if let unit = text.last, unit == "万" || unit == "亿",
           let value = Double(text.dropLast().trimmingCharacters(in: .whitespaces)) {
            return (value * (unit == "万" ? 10000 : 100000000)).formatted(.number.notation(.compactName).locale(Locale(identifier: "en_US")))
        }
        return text
    }
}

struct BoardHeader: View {
    @ObservedObject var model: NewsModel
    let feed: FeedID
    private var failed: Bool { model.failures.contains(feed) }
    private var board: NewsFeed? { model.boards[feed] }
    private var source: String {
        guard let board else { return "" }
        if feed == .x {
            let scope = model.list ? model.t("近 24 小时 · 按回复数排序", "Last 24 hours · Ranked by replies")
                                   : model.t("近 24 小时", "Last 24 hours")
            return scope + " · " + (board.source ?? feed.domain)
        }
        var labels = [String]()
        if feed == .red { labels.append(model.t("每日榜", "Daily")) }
        if feed == .github { labels.append(model.t("今日榜", "Today")) }
        labels.append(board.source ?? feed.domain)
        if let date = board.published { labels.append(model.time(date)) }
        else if model.list { labels.append(model.time(board.fetched)) }
        return labels.joined(separator: " · ")
    }
    private var status: String {
        if failed { return board == nil ? model.t("未更新", "Unavailable") : model.t("缓存", "Cached") }
        let count = model.stories(feed).count
        return model.t((model.term.isEmpty ? "全部 " : "匹配 ") + "\(count) 条", "\(count) items")
    }

    private var name: some View {
        HStack(spacing: 10) {
            SourceIcon(feed: feed)
            VStack(alignment: .leading, spacing: 1) {
                Text(feed.name(english: model.english)).font(ZBoxTextStyle.headline.swiftUIFont)
                if !source.isEmpty {
                    Text(source).font(ZBoxTextStyle.caption.swiftUIFont).minimumScaleFactor(0.9).foregroundStyle(Color(Style.secondary))
                }
            }.lineLimit(1)
        }.contentShape(Rectangle())
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if model.list { name }
                else {
                    Button { model.present(list: true, feed: feed) } label: { name }
                        .accessibilityIdentifier("news.channel." + feed.rawValue)
                }
                Spacer(minLength: 0)
                if model.loading.contains(feed) {
                    ProgressView().controlSize(.small)
                } else if failed {
                    if let board {
                        Text(model.t("缓存 ", "Cached ") + model.time(board.fetched)).foregroundStyle(Color(Style.secondary))
                    }
                    Button(model.t("重试", "Retry")) { model.refresh([feed]) }.foregroundStyle(Color(Style.link))
                } else if !model.list {
                    Button { model.present(list: true, feed: feed) } label: {
                        HStack(spacing: 3) { Text(status); Glyph(name: "chevron", size: 13) }
                            .foregroundStyle(Color(Style.secondary))
                    }.accessibilityLabel(feed.name(english: model.english) + " " + status)
                }
                if model.list {
                    Button { model.platform(feed) } label: {
                        HStack(spacing: 6) { Text(model.t("前往平台", "Visit site")); Glyph(name: "external", size: 13) }
                            .foregroundStyle(Color(Style.link))
                    }
                }
            }
            .font(ZBoxTextStyle.caption.swiftUIFont).frame(height: 57).padding(.horizontal, 17)
            Rectangle().fill(Color(Style.line)).frame(height: 1).padding(.horizontal, model.list ? 0 : 17)
        }
        .background(Color(Style.surface))
        .help(board.map { source + model.t(" · 获取于 ", " · Fetched ") + model.time($0.fetched) } ?? feed.domain)
    }
}

struct NewsRows: View {
    @ObservedObject var model: NewsModel
    let feed: FeedID
    let height: CGFloat

    var body: some View {
        let rows = model.visible(feed)
        if rows.isEmpty {
            VStack(spacing: 10) {
                if model.loading.contains(feed) {
                    Text(model.t("正在获取榜单…", "Fetching stories…"))
                } else if model.failures.contains(feed) {
                    Glyph(name: "warn", size: 24)
                    Text(feed == .x ? model.t("暂时无法获取热议帖", "X posts are unavailable")
                                    : model.t("暂时无法获取榜单", "This source is unavailable"))
                    Button { model.platform(feed) } label: {
                        HStack { Text(model.t("前往平台", "Visit site")); Glyph(name: "external", size: 13) }
                            .foregroundStyle(Color(Style.link))
                    }
                } else {
                    Button(model.t("刷新榜单", "Refresh feed")) { model.refresh([feed]) }
                }
            }
            .font(ZBoxTextStyle.body.swiftUIFont).foregroundStyle(Color(Style.secondary))
            .frame(maxWidth: .infinity).frame(height: model.list ? 165 : CGFloat(NewsModel.overviewLimit) * height)
        } else {
            if model.list {
                HStack(spacing: 14) {
                    Text(model.t("排名", "Rank")).frame(width: 34)
                    Text(contentTitle).lineLimit(1)
                    Spacer()
                    Text(metricTitle)
                    Text(model.t("跳转目标", "Open")).frame(width: 88, alignment: .trailing)
                }
                .font(ZBoxTextStyle.tableHeader.swiftUIFont).foregroundStyle(Color(Style.secondary))
                .padding(.horizontal, 17).frame(height: 31).background(Color(Style.canvas))
            }
            ForEach(rows) { story in
                NewsRow(model: model, story: story, height: height)
                    .id(story.id)
            }
        }
    }

    private var contentTitle: String {
        switch feed {
        case .x: return model.t("作者与帖子内容", "Author and post")
        case .github: return model.t("仓库与项目简介", "Repository and description")
        default: return model.t("热点标题", "Headline")
        }
    }

    private var metricTitle: String {
        switch feed {
        case .ai: return model.t("来源数", "Sources")
        case .x: return model.t("回复数", "Replies")
        case .hn: return model.t("得分", "Score")
        case .baidu: return model.t("热搜指数", "Search index")
        case .github: return model.t("今日新增星标", "Stars today")
        default: return model.t("热度", "Popularity")
        }
    }
}

private struct NewsRow: View {
    @ObservedObject var model: NewsModel
    let story: RankedStory
    let height: CGFloat
    @State private var hover = false

    private var active: Bool { hover || model.cursor == story.id }
    private var titleColor: Color {
        Color(active ? Style.link : (model.read.contains(story.id) ? Style.muted : Style.ink))
    }

    private var rankColor: Color {
        switch story.rank {
        case 1: return Color(Style.adaptive(0xEF4544, 0xFF7373))
        case 2: return Color(Style.adaptive(0xF0762D, 0xFF9868))
        case 3: return Color(Style.adaptive(0xC68A16, 0xE9B452))
        default: return Color(Style.muted)
        }
    }
    private var rank: some View {
        Text(String(story.rank))
            .font(.system(size: story.rank < 4 ? 15 : 14, weight: story.rank < 4 ? .bold : .semibold))
            .monospacedDigit().frame(width: model.list ? 34 : 22).foregroundStyle(rankColor)
    }

    private func highlighted(_ value: String, size: CGFloat = 14) -> AttributedString {
        var text = AttributedString(value)
        if !model.term.isEmpty, let match = text.range(of: model.term, options: .caseInsensitive) {
            text[match].foregroundColor = Color(Style.link)
            text[match].backgroundColor = Color(Style.soft)
            text[match].font = .system(size: size, weight: .semibold)
        }
        return text
    }

    private var title: Text {
        var text = highlighted(story.item.title)
        if story.feed == .github { text.font = ZBoxTextStyle.rowTitle.swiftUIFont }
        // Use one text layout so the description can consume every remaining point.
        if let summary = story.item.summary, !summary.isEmpty {
            var detail = AttributedString("  " + summary)
            detail.foregroundColor = Color(Style.secondary)
            detail.font = model.list ? ZBoxTextStyle.detail.swiftUIFont : ZBoxTextStyle.caption.swiftUIFont
            text.append(detail)
        }
        return Text(text)
    }

    var body: some View {
        if story.feed == .x, let post = story.item.post {
            TimelineView(.everyMinute) { tick in
                postRow(post, age: model.postAge(post.createdAt, at: tick.date))
            }
        } else {
            standardRow
        }
    }

    private func destinationLabel(_ text: String) -> some View {
        HStack(spacing: 5) { Text(text); Glyph(name: "external", size: 13) }
            .foregroundStyle(Color(active ? Style.link : Style.secondary))
            .font(ZBoxTextStyle.caption.swiftUIFont).fixedSize().frame(width: model.list ? 88 : nil, alignment: .trailing)
    }

    private func row<Content: View>(help: String, label: String, @ViewBuilder content: () -> Content) -> some View {
        let list = model.list
        return Button { model.visit(story) } label: {
            HStack(spacing: list ? 14 : 8, content: content)
                .padding(.horizontal, list ? 17 : 9).padding(.vertical, list ? 9 : 0)
                .frame(minHeight: height)
                .background(active ? Color(Style.soft) : .clear, in: RoundedRectangle(cornerRadius: list ? 0 : 6))
                .contentShape(Rectangle())
        }
        .overlay(alignment: .bottom) { if list { Rectangle().fill(Color(Style.line)).frame(height: 1) } }
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel("\(story.rank) · \(label)")
        .accessibilityIdentifier("news.item.\(story.feed.rawValue).\(story.rank)")
    }

    private var standardRow: some View {
        let list = model.list
        let repository = story.feed == .github
        let destination = model.destination(story.item.kind)
        let fullTitle = [story.item.title, story.item.summary].compactMap { $0 }.joined(separator: "\n")
        return row(help: fullTitle + "\n" + destination + " · " + (story.item.url.host ?? ""),
                   label: fullTitle + " · " + destination) {
            rank
            title.lineLimit(list && !repository ? nil : 1).truncationMode(.tail)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: repository ? .infinity : nil, alignment: .leading)
                .foregroundStyle(titleColor)
            if let tag = story.item.tag, !tag.isEmpty, !model.english {
                Text(tag).font(ZBoxTextStyle.badge.swiftUIFont).lineLimit(1)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .foregroundStyle(Color(Style.adaptive(0xD85130, 0xFF9868)))
                    .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 4))
            }
            if !repository { Spacer(minLength: 0) }
            if let metric = story.item.metric, list || !active || repository {
                Text(model.metric(metric)).font(ZBoxTextStyle.caption.swiftUIFont).monospacedDigit()
                    .foregroundStyle(Color(Style.secondary)).fixedSize()
            }
            if list || (active && !repository) { destinationLabel(destination) }
        }
    }

    private func postRow(_ post: XPost, age: String) -> some View {
        let handle = post.mention
        let replies = post.replyCount.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))
        let replyLabel = model.t(replies + " 条回复", replies + (post.replyCount == 1 ? " reply" : " replies"))
        let destination = model.t("查看原帖", "View post")
        let details = "\(post.author) \(handle) · \(age)\n\(story.item.title)\n\(replyLabel) · \(destination)"
        return row(help: details, label: "X · " + details) {
            if model.list {
                HStack(alignment: .top, spacing: 14) {
                    rank
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(highlighted(post.author)).font(ZBoxTextStyle.rowTitle.swiftUIFont)
                                .foregroundStyle(Color(Style.ink))
                            Text(highlighted(handle, size: 12))
                            Text("· " + age).fixedSize()
                        }
                        .font(ZBoxTextStyle.caption.swiftUIFont).lineLimit(1).foregroundStyle(Color(Style.secondary))
                        title.lineLimit(2).lineSpacing(2).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true).foregroundStyle(titleColor)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 2)
            } else {
                rank
                postPreview(post, handle: handle).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(titleColor)
            }
            if model.list || !active {
                HStack(spacing: 5) { Glyph(name: "reply", size: 14); Text(replies).monospacedDigit() }
                    .font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(Color(Style.secondary)).fixedSize()
            }
            if model.list || active { destinationLabel(destination) }
        }
    }

    private func postPreview(_ post: XPost, handle: String) -> Text {
        // Show why an author-only search matched without adding another line to the card.
        let term = model.term
        if !term.isEmpty, !story.item.title.localizedCaseInsensitiveContains(term),
           let byline = [post.author, handle].first(where: { $0.localizedCaseInsensitiveContains(term) }) {
            return Text(highlighted(byline + " · " + story.item.title))
        }
        return title
    }
}
