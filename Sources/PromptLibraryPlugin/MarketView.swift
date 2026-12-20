import AppKit
import SwiftUI
import ToolboxUI

private enum MarketCategory: CaseIterable {
    case all, text, visual, learning

    func title(english: Bool) -> String {
        switch self {
        case .all: return english ? "All" : "全部"
        case .text: return english ? "Text" : "文本"
        case .visual: return english ? "Images & video" : "图像与视频"
        case .learning: return english ? "Learn" : "学习"
        }
    }
}

private struct MarketSite: Identifiable {
    let id: String
    let name: String
    let url: URL
    let category: MarketCategory
    let label: String
    let summary: String

    static func directory(english: Bool) -> [MarketSite] {
        func t(_ cn: String, _ en: String) -> String { english ? en : cn }
        return [
            MarketSite(id: "aishort", name: "AiShort", url: URL(string: "https://www.aishort.top/")!, category: .text,
                       label: t("中文 · 综合", "Chinese · General"),
                       summary: t("按写作、翻译、编程等场景查找模板，试填变量后再复制。",
                                  "Find templates for writing, translation and coding. Fill in variables and copy the result.")),
            MarketSite(id: "chat", name: "prompts.chat", url: URL(string: "https://prompts.chat/")!, category: .text,
                       label: t("社区 · 多模态", "Community · Multimodal"),
                       summary: t("浏览社区分享的角色设定和任务提示词，比较同一问题的不同写法。",
                                  "Explore community prompts and compare how people phrase the same task.")),
            MarketSite(id: "base", name: "PromptBase", url: URL(string: "https://promptbase.com/")!, category: .visual,
                       label: t("交易市场 · 含付费内容", "Marketplace · Includes paid content"),
                       summary: t("按模型挑选文本、图像和视频提示词，通过作品示例对比效果。",
                                  "Browse text, image and video prompts by model and compare sample results.")),
            MarketSite(id: "hero", name: "PromptHero", url: URL(string: "https://prompthero.com/")!, category: .visual,
                       label: t("图像 · 视频", "Images · Video"),
                       summary: t("按模型或风格找作品，对照画面学习如何描述构图、光线和镜头。",
                                  "Browse by model or style to study how prompts describe composition, lighting and lenses.")),
            MarketSite(id: "guide", name: t("提示工程指南", "Prompt Engineering Guide"),
                       url: URL(string: "https://www.promptingguide.ai/zh/prompts")!, category: .learning,
                       label: t("中文导航 · 示例教程", "Chinese navigation · Examples"),
                       summary: t("从分类、摘要和信息提取入手，学习如何组织指令和示例。",
                                  "Learn to structure instructions and examples for classification, summaries and extraction.")),
            MarketSite(id: "flow", name: "FlowGPT", url: URL(string: "https://flowgpt.com/")!, category: .text,
                       label: t("社区 · 角色对话", "Community · Roleplay"),
                       summary: t("体验社区创作的角色和对话场景，参考语气设定与多轮提问方式。",
                                  "Try community characters and explore tone and follow-up questions in conversations."))
        ]
    }
}

struct MarketView: View {
    let english: Bool
    let onCollect: (String) -> Void
    let onVisit: (URL) -> Void
    @State private var category = MarketCategory.all

    private func t(_ cn: String, _ en: String) -> String { english ? en : cn }

    var body: some View {
        GeometryReader { area in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if area.size.width >= (english ? 900 : 780) {
                        HStack(spacing: 16) { heading; Spacer(minLength: 0); filters }
                    } else {
                        VStack(alignment: .leading, spacing: 12) { heading; filters }
                    }
                    let columns = Array(repeating: GridItem(.flexible(), spacing: 14), count: area.size.width >= 775 ? 2 : 1)
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(MarketSite.directory(english: english).filter { category == .all || category == $0.category }) { site in
                            card(site)
                        }
                    }
                }
                .padding(.horizontal, 26).padding(.vertical, 24)
            }
        }
        .buttonStyle(.plain).foregroundStyle(Color(Style.ink))
        .background(Color(Style.adaptive(0xF7F9FC, 0x18212E, clearSky: 0xF7F8FA, warm: 0xF6F4EF,
                                         rose: 0xF8F5F5, lavender: 0xF4F1FF, minimal: (0xFFFFFF, 0x212121))))
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t("提示词市场", "Prompt markets")).font(.system(size: 23, weight: .semibold))
            Text(t("在浏览器中查看示例，回到这里收录喜欢的提示词并保留来源。",
                   "Explore examples in your browser, then save prompts here with their sources."))
                .font(.system(size: 13)).foregroundStyle(Color(Style.secondary)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var filters: some View {
        HStack(spacing: 2) {
            ForEach(MarketCategory.allCases, id: \.self) { kind in
                Button { category = kind } label: {
                    Text(kind.title(english: english)).font(.system(size: 12.5, weight: category == kind ? .semibold : .regular))
                        .foregroundStyle(Color(category == kind ? Style.link : Style.secondary))
                        .padding(.horizontal, 10).frame(height: 27)
                        .background(category == kind ? Color(Style.soft) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }.accessibilityAddTraits(category == kind ? .isSelected : [])
            }
        }
        .padding(4).fixedSize()
        .background(Color(Style.surface), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color(Style.line)))
    }

    private func card(_ site: MarketSite) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 12) {
                mark(site)
                VStack(alignment: .leading, spacing: 3) {
                    Text(site.name).font(.system(size: 16, weight: .semibold))
                    Text(site.label).font(.system(size: 12)).foregroundStyle(Color(Style.muted))
                }
            }
            Text(site.summary).font(.system(size: 13)).lineSpacing(3)
                .foregroundStyle(Color(Style.secondary)).fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 43, alignment: .topLeading)
            HStack {
                Button { onCollect(site.url.absoluteString) } label: {
                    HStack(spacing: 4) {
                        Glyph("plus", 15)
                        Text(t("收录提示词", "Save a prompt"))
                    }.foregroundStyle(Color(Style.secondary)).frame(height: 30).contentShape(Rectangle())
                }
                .accessibilityLabel(t("从 \(site.name) 收录提示词", "Save a prompt from \(site.name)"))
                .accessibilityIdentifier("prompt.market.collect." + site.id)
                Spacer()
                Button { onVisit(site.url) } label: {
                    HStack(spacing: 6) {
                        Text(t("访问网站", "Visit site"))
                        Glyph("external", 14)
                    }
                    .foregroundStyle(Color(Style.link)).padding(.horizontal, 11).frame(height: 30)
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(Style.line)))
                    .contentShape(Rectangle())
                }
                .help(site.url.absoluteString).accessibilityLabel(t("访问 \(site.name) 网站", "Visit \(site.name)"))
                .accessibilityIdentifier("prompt.market.visit." + site.id)
            }.font(.system(size: 12.5, weight: .medium))
        }
        .padding(.horizontal, 20).padding(.vertical, 18)
        .background(Color(Style.surface), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(Style.line)))
    }

    private func mark(_ site: MarketSite) -> some View {
        Group {
            if let url = Bundle.main.url(forResource: site.id, withExtension: "png", subdirectory: "PromptMarkets"),
               let image = NSImage(contentsOf: url) {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                    .padding(site.id == "guide" ? 9 : ["chat", "flow"].contains(site.id) ? 6 : 0)
            } else {
                Glyph("globe", 24).foregroundStyle(Color(Style.color(0x3B7BF8)))
            }
        }
        .frame(width: 42, height: 42).background(.white)
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.black.opacity(0.07)))
        .accessibilityHidden(true)
    }
}
