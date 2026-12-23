import AppKit
import SwiftUI
import HabitReminderCore
import ToolboxUI

private struct HabitAppearanceKey: EnvironmentKey { static let defaultValue = "light" }
extension EnvironmentValues { var habitAppearance: String { get { self[HabitAppearanceKey.self] } set { self[HabitAppearanceKey.self] = newValue } } }
@MainActor func ink(_ color: NSColor, appearance: String? = nil) -> Color {
    var result = Color(nsColor: color)
    let resolved = appearance.map { NSAppearance(named: $0 == "dark" ? .darkAqua : .aqua)! } ?? NSApp.effectiveAppearance
    resolved.performAsCurrentDrawingAppearance { if let rgb = color.usingColorSpace(.sRGB) { result = Color(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent, opacity: rgb.alphaComponent) } }
    return result
}
struct HabitButton: ButtonStyle {
    @Environment(\.habitAppearance) private var appearance
    var primary = false, selected = false, compact = false, destructive = false, warm = false
    var width: CGFloat? = nil, height: CGFloat? = nil
    func makeBody(configuration: Configuration) -> some View {
        let filled = primary || destructive, accent = destructive ? Style.adaptive(0xD13D4A,0xBD3441) : Style.accent
        let warmFill = configuration.isPressed || selected ? Style.adaptive(0xF9E2B8,0x624A2A) : Style.adaptive(0xFFF2DE,0x433726)
        configuration.label.font(compact ? ZBoxTextStyle.badge.swiftUIFont : ZBoxTextStyle.control.swiftUIFont).foregroundStyle(filled ? (destructive ? Color.white : ink(Style.primaryInk, appearance: appearance)) : ink(warm ? Style.adaptive(0x8A5716,0xF1CB88) : selected ? Style.accent : Style.ink, appearance: appearance))
            .padding(.horizontal, compact ? 9 : 12).frame(width: width).frame(minHeight: height ?? (compact ? 28 : 32))
            .background(filled ? ink(accent, appearance: appearance) : ink(warm ? warmFill : configuration.isPressed || selected ? Style.soft : Style.surface, appearance: appearance))
            .clipShape(RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(ink(filled ? accent : warm ? Style.adaptive(0xEDD0A1,0x7A6040) : Style.line, appearance: appearance), lineWidth: 1))
    }
}
struct LineIcon: View {
    let name: String
    var body: some View {
        Canvas { context, size in
            var path = Path(); func move(_ x: CGFloat, _ y: CGFloat) { path.move(to: CGPoint(x: x, y: y)) }; func line(_ x: CGFloat, _ y: CGFloat) { path.addLine(to: CGPoint(x: x, y: y)) }
            switch name {
            case "check": move(5,12); line(9,16); line(19,6)
            case "plus": move(12,5); line(12,19); move(5,12); line(19,12)
            case "pause": move(8,5); line(8,19); move(16,5); line(16,19)
            case "play": move(8,5); line(19,12); line(8,19); path.closeSubpath()
            case "close": move(6,6); line(18,18); move(18,6); line(6,18)
            case "edit": move(5,16); line(16,5); line(20,9); line(9,20); line(4,21); path.closeSubpath(); move(13,8); line(17,12)
            case "history": path.addArc(center:CGPoint(x:12,y:12),radius:8,startAngle:.degrees(-135),endAngle:.degrees(140),clockwise:false); move(3,4); line(3,10); line(9,10); move(12,7); line(12,12); line(15,14)
            case "stats": move(4,3); line(4,20); line(21,20); move(8,16); line(8,11); move(13,16); line(13,7); move(18,16); line(18,4)
            case "calendar": path.addRoundedRect(in: CGRect(x:3,y:5,width:18,height:16), cornerSize: CGSize(width:3,height:3)); move(7,3); line(7,7); move(17,3); line(17,7); move(3,10); line(21,10)
            case "left": move(15,5); line(8,12); line(15,19)
            case "right": move(9,5); line(16,12); line(9,19)
            case "down": move(6,9); line(12,15); line(18,9)
            case "more": for x in [5.0,12.0,19.0] { path.addEllipse(in: CGRect(x:x-1.5,y:10.5,width:3,height:3)) }
            case "groups": for x in [3.0,14.0] { for y in [3.0,14.0] { path.addRoundedRect(in:CGRect(x:x,y:y,width:7,height:7),cornerSize:CGSize(width:2,height:2)) } }
            case "archive": path.addRoundedRect(in:CGRect(x:3,y:4,width:18,height:5),cornerSize:CGSize(width:1,height:1)); move(5,9); line(5,21); line(19,21); line(19,9); move(9,13); line(15,13)
            case "unarchive": path.addRoundedRect(in:CGRect(x:3,y:4,width:18,height:5),cornerSize:CGSize(width:1,height:1)); move(5,9); line(5,21); line(19,21); line(19,9); move(12,18); line(12,12); move(9,15); line(12,12); line(15,15)
            case "backup": move(4,15); line(4,20); line(20,20); line(20,15); move(12,3); line(12,15); move(7,10); line(12,15); line(17,10)
            case "restore": path.addArc(center:CGPoint(x:12,y:12),radius:8,startAngle:.degrees(-135),endAngle:.degrees(140),clockwise:false); move(3,5); line(3,11); line(9,11)
            case "trash": move(4,6); line(20,6); move(9,3); line(15,3); move(6,6); line(7,21); line(17,21); line(18,6); move(10,10); line(10,17); move(14,10); line(14,17)
            case "lock": path.addRoundedRect(in:CGRect(x:5,y:10,width:14,height:11),cornerSize:CGSize(width:2,height:2)); move(8,10); line(8,7); path.addArc(center:CGPoint(x:12,y:7),radius:4,startAngle:.degrees(180),endAngle:.degrees(0),clockwise:false); line(16,10); move(12,14); line(12,17)
            case "search": path.addEllipse(in:CGRect(x:3,y:3,width:13,height:13)); move(14,14); line(21,21)
            case "habits": move(5,12); line(19,12); line(18,20); line(6,20); path.closeSubpath(); move(12,12); line(12,7); path.addQuadCurve(to: CGPoint(x:6,y:3), control: CGPoint(x:6,y:8)); path.addQuadCurve(to: CGPoint(x:12,y:7), control: CGPoint(x:12,y:2)); path.addQuadCurve(to: CGPoint(x:18,y:3), control: CGPoint(x:12,y:2)); path.addQuadCurve(to: CGPoint(x:12,y:7), control: CGPoint(x:18,y:8))
            default: path.addEllipse(in: CGRect(x:4,y:4,width:16,height:16)); move(12,7); line(12,12); line(15,14)
            }
            context.scaleBy(x: size.width/24, y: size.height/24); if name == "more" { context.fill(path,with:.foreground) } else { context.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round)) }
        }.frame(width: 17, height: 17).accessibilityHidden(true)
    }
}
struct HabitGlyph: View {
    @Environment(\.habitAppearance) private var appearance
    let kind: String
    var size: CGFloat = 38
    var accent: NSColor { switch kind { case "stand", "meditate": return Style.teal; case "run", "book": return Style.amber; case "words": return Style.violet; default: return Style.accent } }
    var body: some View {
        Group {
            if let url = Bundle.main.resourceURL?.appendingPathComponent("HabitIcons/\(kind).svg"), let image = NSImage(contentsOf: url) { Image(nsImage: image).resizable().renderingMode(.template).padding(6) }
            else { LineIcon(name: "habits").padding(6) }
        }.foregroundStyle(ink(accent, appearance: appearance)).frame(width: size,height: size).background(ink(accent, appearance: appearance).opacity(0.1)).clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
struct Panel<Content: View>: View {
    @Environment(\.habitAppearance) private var appearance
    @ViewBuilder var content: Content
    var body: some View { content.padding(18).background(ink(Style.surface, appearance: appearance)).clipShape(RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(ink(Style.line, appearance: appearance),lineWidth: 1)) }
}
extension HabitApp {
    func dateTitle(_ date: Date, full: Bool = false) -> String { let f = DateFormatter(); f.locale = Locale(identifier: english ? "en_US" : "zh_CN"); f.dateFormat = full ? (english ? "EEEE, MMM d" : "M月d日EEEE") : (english ? "M/d" : "M/d"); return f.string(from: date) }
    func groupName(_ id: String) -> String { let name = groups.first { $0.id == id }?.name ?? id; return english ? ["身心健康":"Wellbeing","学习成长":"Learning","生活日常":"Everyday"][name] ?? name : name }
    func frequency(_ h: Habit) -> String { switch h.frequency { case "weekdays": return t("周一至周五","Mon–Fri"); case "days": return t("指定星期","Selected weekdays"); case "weekly": return t("每周 \(h.weeklyDays) 天","Any \(h.weeklyDays) days / week"); case "interval": return t("每隔 \(h.interval) 天","Every \(h.interval) days"); default: return t("每天","Every day") } }
    func progress(_ id: String, day: String, rows: [HabitOccurrence]? = nil) -> (Double, Double, String) {
        let list = (rows ?? records).filter { $0.habit.id == id && $0.day == day }, current = habits.first { $0.id == id }
        let h = current.flatMap { day >= HabitCalendar.day($0.effectiveAt,calendar:calendar) ? $0:nil } ?? list.max(by:{ $0.scheduledAt < $1.scheduledAt })?.habit ?? current
        guard let h else { return (0,1,"") }
        let matching = list.filter { $0.habit.sharesProgress(with:h) }
        return h.goal == "each" ? (Double(matching.filter { $0.status == "completed" }.count), Double(max(1,matching.count)), t("次","times")) : (matching.filter { $0.status == "completed" }.reduce(0) { $0+$1.amount }, h.target, h.unit)
    }
    func occurrenceGroup(_ o: HabitOccurrence) -> String { habits.first { $0.id == o.habit.id }?.group ?? o.habit.group }
    func suppressed(_ o: HabitOccurrence) -> Bool { progress.suppressed(o) }
    func toggleHabit(_ h: Habit, archived: Bool = false) { var next = h; if archived { next.archived.toggle() } else { next.paused.toggle() }; perform { try store.save(next, now: now); try load(); reschedule() } }
}
struct HabitRoot: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var app: HabitApp
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if let image = Assets.lightAppIcon { Image(nsImage: image).resizable().frame(width:48,height:48) }
                VStack(alignment:.leading,spacing:3) { Text(app.t("习惯提醒","Habit Reminders")).font(ZBoxTextStyle.windowTitle.swiftUIFont); Text(app.t("给日常一点温柔的秩序","A little rhythm for everyday life")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)) }
                Spacer(minLength:12)
                Button { app.pause(!app.pausedToday) } label: { HStack(spacing:6) { LineIcon(name:app.pausedToday ? "play":"pause"); Text(app.t(app.pausedToday ? "恢复提醒":"暂停今天",app.pausedToday ? "Resume reminders":"Pause today")) } }.buttonStyle(HabitButton(selected:app.pausedToday,warm:true)).accessibilityIdentifier("habit.pause")
                Button { app.openEditor() } label: { HStack(spacing:6) { LineIcon(name:"plus"); Text(app.t("新建习惯","New habit")) } }.buttonStyle(HabitButton(primary:true)).accessibilityIdentifier("habit.new")
            }.padding(.horizontal,24).padding(.vertical,22)
            HStack(spacing:24) {
                ForEach(["calendar","habits","stats"],id:\.self) { tab in Button { app.changeTab(tab) } label: { HStack(spacing:7) { LineIcon(name:tab); Text(tab == "calendar" ? app.t("日历视图","Calendar view") : tab == "habits" ? app.t("我的习惯","My habits") : app.t("统计回顾","Insights")) }.font(ZBoxTextStyle.control.swiftUIFont).padding(.vertical,12).foregroundStyle(ink(app.tab == tab ? Style.accent:Style.secondary)).overlay(alignment:.bottom) { if app.tab == tab { Rectangle().fill(ink(Style.accent)).frame(height:2) } } }.buttonStyle(.plain).accessibilityIdentifier("habit.tab."+tab) }; Spacer()
            }.padding(.horizontal,24).overlay(alignment:.bottom) { Rectangle().fill(ink(Style.line)).frame(height:1).padding(.horizontal,24) }
            Group { if app.tab == "calendar" { CalendarPage(app:app) } else if app.tab == "habits" { HabitsPage(app:app) } else { StatisticsPage(app:app) } }.frame(maxWidth:.infinity,maxHeight:.infinity).padding(24)
            HStack { Circle().fill(ink(app.preferences.background && !app.pausedToday ? Style.teal:Style.muted)).frame(width:6,height:6); Text(!app.preferences.background ? app.t("后台提醒未开启","Background reminders off") : app.pausedToday ? app.t("今天提醒已暂停","Paused for today") : app.t("后台提醒已开启","Background reminders on")); Spacer(); Text(app.status.isEmpty ? app.t("本地保存 · 跟随 ZBox 外观","Stored locally · Follows ZBox appearance") : app.status).lineLimit(2) }.font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)).padding(.horizontal,24).padding(.vertical,10).overlay(alignment:.top) { Rectangle().fill(ink(Style.line)).frame(height:1) }
        }.foregroundStyle(ink(Style.ink)).background(ink(Style.canvas))
        .sheet(item:$app.editing) { h in HabitEditor(app:app,initial:h) }
        .sheet(item:$app.detail) { o in RecordEditor(app:app,occurrence:o) }
        .sheet(item:$app.habitDetail) { h in HabitHistory(app:app,habit:h) }
        .sheet(isPresented:$app.managingGroups) { GroupsEditor(app:app) }
        .environment(\.habitAppearance, (app.context["theme"] == "system" ? (colorScheme == .dark ? "dark":"light") : (app.context["theme"] ?? "light")))
    }
}
struct CalendarPage: View {
    @ObservedObject var app: HabitApp
    var rows: [HabitOccurrence] {
        let range = app.range()
        return app.records.filter { o in
            if app.groupFilter != "all" && app.occurrenceGroup(o) != app.groupFilter { return false }
            if let selected = app.selected { guard o.day == HabitCalendar.day(selected,calendar:app.calendar) else { return false }; if !app.showHandled && o.status != "pending" { return false }; if !app.showExpired && o.state(now:app.now) == "expired" { return false }; return true }
            let day = HabitCalendar.day(o.nextAt,calendar:app.calendar)
            return day >= range.0 && day <= range.1 && o.nextAt >= app.now && o.status == "pending" && !app.suppressed(o) && app.habits.contains { $0.id == o.habit.id && !$0.paused && !$0.archived }
        }.sorted { $0.nextAt < $1.nextAt }.prefix(app.selected == nil ? 10:Int.max).map { $0 }
    }
    var body: some View {
        HStack(alignment:.top,spacing:24) {
            ScrollView { VStack(spacing:16) { CalendarPanel(app:app); Panel { let stats = HabitStatistics(app.todayRecords); VStack(alignment:.leading,spacing:14) { HStack { Text(app.t("今天的小积累","Today, so far")).font(ZBoxTextStyle.headline.swiftUIFont); Spacer(); Text(app.dateTitle(app.now)).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.muted)) }; HStack { tiny(app.t("提醒","Reminded"),stats.reminders); Spacer(); tiny(app.t("完成","Done"),stats.completed); Spacer(); tiny(app.t("忽略","Skipped"),stats.ignored) } } } } }.scrollIndicators(.hidden).frame(width:290)
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    HStack(spacing:8) {
                        Text(app.selected.map { app.dateTitle($0,full:true) } ?? app.t("接下来的 10 条提醒","Your next 10 reminders")).font(ZBoxTextStyle.sectionTitle.swiftUIFont).lineLimit(1).minimumScaleFactor(0.85)
                        Spacer(minLength:6)
                        filter(app.t("已完成/忽略","Handled"),$app.showHandled); filter(app.t("已过期","Overdue"),$app.showExpired)
                        Menu { Button(app.t("全部分组","All groups")) { app.groupFilter = "all" }; ForEach(app.groups) { g in Button(app.groupName(g.id)) { app.groupFilter = g.id } } } label: { Text(app.groupFilter == "all" ? app.t("全部分组","All groups"):app.groupName(app.groupFilter)).font(ZBoxTextStyle.caption.swiftUIFont) }.menuStyle(.borderlessButton).frame(width:94).padding(.horizontal,7).frame(height:30).background(ink(Style.surface)).clipShape(RoundedRectangle(cornerRadius:7)).overlay(RoundedRectangle(cornerRadius:7).stroke(ink(Style.line)))
                    }
                    Text(app.selected == nil ? app.t("仅当前日历范围内，从现在起的未完成提醒","Pending reminders from now, within this period") : app.t("按计划时间排列 · 点击事项查看记录","By scheduled time · Open an item to see its log")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.muted))
                    if rows.isEmpty { Panel { VStack(spacing:14) { HabitGlyph(kind:"book",size:48); Text(app.habits.isEmpty ? app.t("从一个小习惯开始","Start a small ritual"):app.t("这段时间，留给自己","A little space for yourself")).font(ZBoxTextStyle.headline.swiftUIFont); Text(app.t("试试其他日期或筛选，也可以新建一个习惯。","Try another date or filter, or create a habit.")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)); Button(app.t("新建习惯","New habit")) { app.openEditor() }.buttonStyle(HabitButton(primary:true)) }.frame(maxWidth:.infinity).padding(.vertical,40) } }
                    else { section(app.t("待办与提醒","UPCOMING & PENDING"),rows.filter { $0.status == "pending" }); section(app.t("已处理","HANDLED"),rows.filter { $0.status != "pending" }) }
                    Text(app.t("打卡会累加当日目标；忽略只影响本次提醒。","Check-ins add to your goal. Skipping affects this occurrence only.")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.muted))
                }.padding(.trailing,2)
            }
        }
    }
    func filter(_ title: String,_ binding: Binding<Bool>) -> some View { Button { binding.wrappedValue.toggle() } label: { HStack(spacing:5) { RoundedRectangle(cornerRadius:3).fill(binding.wrappedValue ? ink(Style.accent):ink(Style.surface)).frame(width:14,height:14).overlay(RoundedRectangle(cornerRadius:3).stroke(ink(binding.wrappedValue ? Style.accent:Style.line))).overlay { if binding.wrappedValue { LineIcon(name:"check").foregroundStyle(ink(Style.primaryInk)).scaleEffect(0.65) } }; Text(title).font(ZBoxTextStyle.caption.swiftUIFont).lineLimit(1).minimumScaleFactor(0.9) }.padding(.horizontal,7).frame(height:30).background(ink(binding.wrappedValue ? Style.soft:Style.surface)).clipShape(RoundedRectangle(cornerRadius:7)).overlay(RoundedRectangle(cornerRadius:7).stroke(ink(Style.line))) }.buttonStyle(.plain).disabled(app.selected == nil).accessibilityValue(binding.wrappedValue ? "1":"0") }
    func tiny(_ name: String,_ number: Int) -> some View { VStack(alignment:.leading,spacing:6) { Text(name).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)); Text(String(number)).font(.system(size:22,weight:.semibold)) } }
    @ViewBuilder func section(_ title: String,_ items:[HabitOccurrence]) -> some View { if !items.isEmpty { Text(title+" · \(items.count)").font(ZBoxTextStyle.badge.swiftUIFont).foregroundStyle(ink(Style.muted)); VStack(spacing:0) { ForEach(items) { o in OccurrenceRow(app:app,occurrence:o); if o.id != items.last?.id { Divider().overlay(ink(Style.line)) } } }.background(ink(Style.surface)).clipShape(RoundedRectangle(cornerRadius:12)).overlay(RoundedRectangle(cornerRadius:12).stroke(ink(Style.line))) } }
}
struct CalendarPanel: View {
    @ObservedObject var app: HabitApp
    var start: Date { let interval = app.calendar.dateInterval(of: app.week ? .weekOfYear:.month,for:app.anchor)!; return app.week ? interval.start:app.calendar.dateInterval(of:.weekOfYear,for:interval.start)!.start }
    var count: Int { if app.week { return 7 }; let interval = app.calendar.dateInterval(of:.month,for:app.anchor)!, last = app.calendar.dateInterval(of:.weekOfYear,for:interval.end.addingTimeInterval(-1))!.end; return app.calendar.dateComponents([.day],from:start,to:last).day! }
    var body: some View { Panel { VStack(spacing:15) {
        HStack { Text(app.anchor.formatted(.dateTime.year().month(.wide).locale(Locale(identifier:app.english ? "en_US":"zh_CN")))).font(ZBoxTextStyle.sectionTitle.swiftUIFont); Spacer(); Button { app.changeAnchor(-1) } label: { LineIcon(name:"left") }.buttonStyle(.plain); Button { app.changeAnchor(1) } label: { LineIcon(name:"right") }.buttonStyle(.plain) }
        HStack(spacing:3) { ForEach([false,true],id:\.self) { value in Button(app.t(value ? "周视图":"月视图",value ? "Week":"Month")) { app.week = value; app.perform { try app.load() } }.buttonStyle(HabitButton(selected:app.week == value,compact:true)).frame(maxWidth:.infinity) } }.padding(3).background(ink(Style.sidebar)).clipShape(RoundedRectangle(cornerRadius:8))
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:4),count:7),spacing:5) {
            ForEach(-7..<0,id:\.self) { index in let i = index + 7; Text((app.english ? ["M","T","W","T","F","S","S"]:["一","二","三","四","五","六","日"])[i]).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.muted)) }
            ForEach(0..<count,id:\.self) { i in let date = app.calendar.date(byAdding:.day,value:i,to:start)!, day = HabitCalendar.day(date,calendar:app.calendar), selected = app.selected.map { app.calendar.isDate($0,inSameDayAs:date) } ?? false
                Button { app.chooseDate(date) } label: { VStack(spacing:6) { Text(String(app.calendar.component(.day,from:date))).font(app.calendar.isDate(date,inSameDayAs:app.now) ? ZBoxTextStyle.control.swiftUIFont : ZBoxTextStyle.body.swiftUIFont); HStack(spacing:2) { ForEach(Array(Set(app.records.filter { $0.day == day }.map { $0.state(now:app.now) })).sorted().prefix(3),id:\.self) { state in Circle().fill(selected ? ink(Style.primaryInk).opacity(0.8):ink(state == "completed" ? Style.success:state == "ignored" ? Style.muted:Style.accent)).frame(width:3,height:3) } }.frame(height:3) }.frame(maxWidth:.infinity).frame(height:37).foregroundStyle(selected ? ink(Style.primaryInk):ink(app.calendar.isDate(date,inSameDayAs:app.now) ? Style.accent:Style.ink)).background(selected ? ink(Style.accent):.clear).clipShape(RoundedRectangle(cornerRadius:8)).opacity(app.calendar.isDate(date,equalTo:app.anchor,toGranularity:.month) || app.week ? 1:0.4) }.buttonStyle(.plain).accessibilityLabel(app.dateTitle(date,full:true))
            }
        }
        Divider(); HStack { Text(app.t("● 待提醒","● Upcoming")).foregroundStyle(ink(Style.accent)); Spacer(); Text(app.t("● 已完成","● Done")).foregroundStyle(ink(Style.success)); Spacer(); Text(app.t("● 已忽略","● Skipped")).foregroundStyle(ink(Style.muted)) }.font(ZBoxTextStyle.caption.swiftUIFont)
        HStack { Button(app.t("回到今天","Today")) { app.anchor = app.now; app.selected = app.now; app.perform { try app.load() } }; Spacer(); Button(app.selected == nil ? app.t("未来 10 条模式","Next 10 mode"):app.t("取消日期选择","Clear selection")) { app.selected = nil } }.buttonStyle(.plain).font(ZBoxTextStyle.control.swiftUIFont).foregroundStyle(ink(Style.accent))
    } } }
}
struct OccurrenceRow: View {
    @ObservedObject var app: HabitApp
    let occurrence: HabitOccurrence
    var body: some View { let o = occurrence, progress = app.progress(o.habit.id,day:o.day), expired = o.state(now:app.now) == "expired"
        HStack(spacing:10) {
            VStack(alignment:.leading,spacing:2) { if app.selected == nil { Text(app.dateTitle(o.nextAt)).font(ZBoxTextStyle.caption.swiftUIFont) }; Text(o.nextAt.formatted(.dateTime.hour(.twoDigits(amPM:.omitted)).minute(.twoDigits))).font(ZBoxTextStyle.caption.swiftUIFont) }.foregroundStyle(ink(Style.secondary)).frame(width:40,alignment:.leading)
            HabitGlyph(kind:o.habit.kind)
            VStack(alignment:.leading,spacing:4) { Button(o.habit.name) { app.detail = o }.buttonStyle(.plain).font(ZBoxTextStyle.rowTitle.swiftUIFont); Text(app.groupName(app.occurrenceGroup(o))+" · \(progress.0.formatted()) / \(progress.1.formatted()) \(progress.2)" + (o.snoozes > 0 ? app.t(" · 已延后"," · Snoozed"):" ") + (expired ? app.t(" · 已过期"," · Overdue"):"")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(expired ? Style.amber:Style.muted)) }.frame(maxWidth:.infinity,alignment:.leading)
            if o.status != "pending" { Text(o.status == "completed" ? app.t("✓ 已完成","✓ Done"):app.t("已忽略","Skipped")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(o.status == "completed" ? Style.success:Style.muted)) }
            else if app.suppressed(o) { Text(app.t("已达标","Goal met")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.success)) }
            else { Button { app.update(o,"complete") } label: { HStack(spacing:4) { LineIcon(name:"check"); Text(expired ? app.t("补记","Log"):o.habit.goal == "each" ? app.t("完成","Done"):"+\(o.habit.increment.formatted()) \(o.habit.unit)") } }.buttonStyle(HabitButton(compact:true)) }
            Menu { Button(app.t("记录与详情","Details & log")) { app.detail = o }; if o.status == "pending" { Button(app.t("忽略本次","Skip this time")) { app.update(o,"ignore") }; ForEach([5,10,30,60],id:\.self) { n in Button(n == 60 ? app.t("1小时后提醒","In 1 hour"):app.t("\(n)分钟后提醒","In \(n) minutes")) { app.update(o,"snooze",minutes:n) } } } else { Button(app.t("撤销处理","Undo")) { app.update(o,"undo") } } } label: { LineIcon(name:"more") }.menuIndicator(.hidden).menuStyle(.borderlessButton).frame(width:22)
        }.padding(.horizontal,12).padding(.vertical,14)
    }
}
struct HabitsPage: View {
    @ObservedObject var app: HabitApp
    @State private var showingActions = false
    var filtered: [Habit] { app.habits.filter { (app.habitFilter == "archived" ? $0.archived:!$0.archived) && (["all","archived"].contains(app.habitFilter) || $0.group == app.habitFilter) && (app.search.isEmpty || $0.name.localizedCaseInsensitiveContains(app.search)) } }
    var body: some View { ScrollView { VStack(alignment:.leading,spacing:20) {
        HStack(spacing:16) {
            ScrollView(.horizontal) {
                HStack(spacing:6) {
                    Button(app.t("全部习惯","All habits")) { app.habitFilter = "all" }.buttonStyle(HabitButton(selected:app.habitFilter == "all",compact:true,height:32))
                    ForEach(app.groups) { g in Button(app.groupName(g.id)) { app.habitFilter = g.id }.buttonStyle(HabitButton(selected:app.habitFilter == g.id,compact:true,height:32)) }
                    Button { showingActions.toggle() } label: { LineIcon(name:"more").foregroundStyle(ink(Style.secondary)) }.buttonStyle(HabitButton(compact:true,width:34,height:32))
                        .help(app.t("更多操作","More actions")).accessibilityLabel(app.t("更多操作","More actions")).accessibilityIdentifier("habit.more")
                        .popover(isPresented:$showingActions,arrowEdge:.bottom) {
                            VStack(spacing:3) {
                                action(app.t("已归档","Archived"),"archive") { app.habitFilter = "archived" }
                                action(app.t("管理分组","Manage groups"),"groups") { app.managingGroups = true }
                                Divider().padding(.vertical,3)
                                action(app.t("完整备份","Full backup"),"backup") { app.backup() }
                                action(app.t("恢复备份","Restore backup"),"restore") { app.restore() }
                                action(app.t("清除习惯与记录","Clear habits and history"),"trash") { app.clearData() }
                            }.padding(8).frame(width:252).background(ink(Style.surface)).onExitCommand { showingActions = false }
                        }
                }.padding(.vertical,1)
            }.scrollIndicators(.hidden).frame(height:34)
            HStack(spacing:7) { LineIcon(name:"search").foregroundStyle(ink(Style.muted)); TextField(app.t("搜索习惯","Search habits"),text:$app.search).textFieldStyle(.plain).font(ZBoxTextStyle.body.swiftUIFont) }.padding(.horizontal,10).frame(width:180,height:34).modifier(HabitFieldBorder())
        }
        if filtered.isEmpty { Panel { VStack(spacing:15) { HabitGlyph(kind:"book",size:48); Text(app.t("还没有这样的习惯","No habits here yet")).font(ZBoxTextStyle.headline.swiftUIFont); Button(app.t("新建习惯","New habit")) { app.openEditor() }.buttonStyle(HabitButton(primary:true)) }.frame(maxWidth:.infinity).padding(.vertical,45) } }
        LazyVGrid(columns:[GridItem(.adaptive(minimum:225),spacing:16)],spacing:16) { ForEach(filtered) { h in let p = app.progress(h.id,day:app.today,rows:app.todayRecords)
            Panel { VStack(alignment:.leading,spacing:12) { HStack { HabitGlyph(kind:h.kind); Spacer(); Text(app.groupName(h.group)).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)) }; Text(h.name).font(ZBoxTextStyle.headline.swiftUIFont); Text(app.frequency(h)+" · "+h.times.joined(separator:" / ")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)).fixedSize(horizontal:false,vertical:true); ProgressView(value:min(1,p.0/max(1,p.1))).tint(ink(Style.teal)); HStack { Text("\(p.0.formatted()) / \(p.1.formatted()) \(p.2)"); Spacer(); Text(h.archived ? app.t("已归档","Archived"):h.paused ? app.t("已暂停","Paused"):p.0 >= p.1 ? app.t("已达标","Goal met"):"\(Int(p.0/max(1,p.1)*100))%") }.font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)); Divider(); HStack { Button { app.habitDetail = h } label: { HStack(spacing:5) { LineIcon(name:"history"); Text(app.t("记录与详情","History & details")).lineLimit(1).minimumScaleFactor(0.9) } }.buttonStyle(.plain).foregroundStyle(ink(Style.accent)); Spacer(); Button { app.openEditor(h) } label: { HStack(spacing:5) { LineIcon(name:"edit"); Text(app.t("编辑","Edit")) } }.buttonStyle(HabitButton(compact:true)) }.font(ZBoxTextStyle.caption.swiftUIFont) } }
        } }
    } } }
    func action(_ title:String,_ icon:String,perform:@escaping ()->Void) -> some View {
        Button { showingActions = false; DispatchQueue.main.async { perform() } } label: {
            HStack(spacing:12) { LineIcon(name:icon); Text(title); Spacer() }.font(ZBoxTextStyle.control.swiftUIFont).foregroundStyle(ink(icon == "trash" ? NSColor.systemRed:Style.ink)).padding(.horizontal,10).frame(height:36).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
struct DaySelection: Identifiable { let id: String }
struct StatisticsPage: View {
    @ObservedObject var app: HabitApp
    @State private var selectedDay: DaySelection?
    var focused: Habit? { app.statsDimension == "habit" ? app.habits.first { $0.id == app.statsHabit }:nil }
    var values: [HabitOccurrence] { let r = app.range(); return app.records.filter { $0.day >= r.0 && $0.day <= r.1 && (focused == nil || $0.habit.id == focused!.id) } }
    func click(_ date: Date) { if focused != nil { selectedDay = DaySelection(id:HabitCalendar.day(date,calendar:app.calendar)) } else { app.statsDate = date; app.perform { try app.load() } } }
    var body: some View { ScrollView { VStack(alignment:.leading,spacing:18) {
        HStack { VStack(alignment:.leading,spacing:4) { Text(focused == nil ? app.t("每天，都有一点进步","Small steps add up"):app.t("每个习惯，都看得更清楚","A closer look at each habit")).font(ZBoxTextStyle.sectionTitle.swiftUIFont); Text(app.t("提醒按首次送达去重；延后重弹不重复计数。","Reminders count unique occurrences, excluding repeat snoozes.")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.muted)) }; Spacer(); HabitDateField(title:app.statsDimension == "date" ? app.t("统计日期","Date"):app.t("截至日期","Through"),selection:$app.statsDate,maximum:app.now,english:app.english).frame(width:184).onChange(of:app.statsDate) { _ in app.perform { try app.load() } }; Button(app.t("导出","Export")) { app.exportCSV() }.buttonStyle(HabitButton(width:80,height:42)) }
        HStack { ForEach(["date","habit"],id:\.self) { dimension in Button(dimension == "date" ? app.t("按日期","By date"):app.t("按习惯","By habit")) { app.statsDimension = dimension; app.perform { try app.load() } }.buttonStyle(HabitButton(selected:app.statsDimension == dimension,width:88,height:38)) }; Spacer(); if app.statsDimension == "habit" { HabitSelect(title:app.t("选择习惯","Habit"),selection:$app.statsHabit,choices:app.habits.map { ($0.name+($0.archived ? app.t("（已归档）"," (archived)"):""),$0.id) },placeholder:app.t("暂无习惯","No habits yet")).frame(width:260).onChange(of:app.statsHabit) { _ in app.perform { try app.load() } } } }
        if let h = focused { Panel { HStack { HabitGlyph(kind:h.kind); VStack(alignment:.leading,spacing:3) { Text(h.name).font(ZBoxTextStyle.headline.swiftUIFont); Text(app.frequency(h)+" · \(h.target.formatted()) \(h.unit)").font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)) }; Spacer(); let r = app.range(); Text("\(r.0) – \(r.1)").font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.muted)); HabitSelect(title:app.t("统计范围","Range"),selection:$app.statsRange,choices:[(app.t("近7天","Last 7 days"),"7"),(app.t("近30天","Last 30 days"),"30"),(app.t("全部记录","All records"),"all")],height:38).frame(width:146).onChange(of:app.statsRange) { _ in app.perform { try app.load() } } } } }
        let stats = HabitStatistics(values)
        HStack(spacing:12) { metric(app.t("提醒次数","Reminded"),stats.reminders); metric(app.t("完成次数","Completed"),stats.completed); metric(app.t("忽略次数","Skipped"),stats.ignored); metric(app.t("延后次数","Snoozed"),stats.snoozed) }
        HStack(alignment:.top,spacing:18) { Panel { VStack(alignment:.leading,spacing:8) { Text(app.t("近7天的节奏","Your last 7 days")).font(ZBoxTextStyle.headline.swiftUIFont); Text(app.t("点击查看当天记录","Select a day to see its records")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)); bars; HStack(spacing:14) { legend(app.t("提醒","Reminded"),Style.accent); legend(app.t("完成","Done"),Style.teal); legend(app.t("忽略","Skipped"),Style.muted) }.padding(.top,8) } }.frame(maxWidth:.infinity); Panel { heatmap }.frame(width:285) }
        if let h = focused { Text(app.t("每天的提醒记录","Daily reminder history")).font(ZBoxTextStyle.sectionTitle.swiftUIFont); tableHeader(app.t("日期","Date")); ForEach(HabitCalendar.days(from:app.range().0,through:app.range().1,calendar:app.calendar).reversed(),id:\.self) { day in let rows = values.filter { $0.day == day }, s = HabitStatistics(rows), p = app.progress(h.id,day:day); tableRow(title:app.dateTitle(HabitCalendar.date(day,calendar:app.calendar)!),progress:"\(p.0.formatted()) / \(p.1.formatted()) \(p.2)",stats:s) { selectedDay = DaySelection(id:day) } } }
        else { Text(app.t("当天习惯","Habits on this day")).font(ZBoxTextStyle.sectionTitle.swiftUIFont); tableHeader(app.t("习惯","Habit")); ForEach(app.habits) { h in let p = app.progress(h.id,day:HabitCalendar.day(app.statsDate,calendar:app.calendar)); tableRow(title:h.name,progress:"\(p.0.formatted()) / \(p.1.formatted()) \(p.2)",stats:HabitStatistics(values.filter { $0.habit.id == h.id })) { app.statsHabit = h.id; app.statsDimension = "habit"; app.perform { try app.load() } } } }
    } }.sheet(item:$selectedDay) { day in StatisticsDay(app:app,day:day.id,habitID:app.statsHabit) } }
    func metric(_ title:String,_ number:Int) -> some View { Panel { VStack(alignment:.leading,spacing:10) { Text(title).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)); Text(String(number)).font(.system(size:30,weight:.semibold)).monospacedDigit() }.frame(maxWidth:.infinity,alignment:.leading) } }
    func legend(_ title:String,_ color:NSColor) -> some View { HStack(spacing:4) { RoundedRectangle(cornerRadius:2).fill(ink(color)).frame(width:7,height:7); Text(title).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)) } }
    var chartDays:[String] { let day = HabitCalendar.day(app.statsDate,calendar:app.calendar); return (-6...0).map { HabitCalendar.adding($0,to:day,calendar:app.calendar) } }
    var bars: some View { let numbers = chartDays.map { day -> [Int] in let s = HabitStatistics(app.records.filter { $0.day == day && (focused == nil || $0.habit.id == focused!.id) }); return [s.reminders,s.completed,s.ignored] }, maxValue = max(1,numbers.flatMap { $0 }.max() ?? 1)
        return HStack(alignment:.bottom,spacing:12) { ForEach(Array(chartDays.enumerated()),id:\.offset) { index,day in Button { click(HabitCalendar.date(day,calendar:app.calendar)!) } label: { VStack(spacing:8) { HStack(alignment:.bottom,spacing:3) { ForEach(0..<3,id:\.self) { n in RoundedRectangle(cornerRadius:3).fill(ink([Style.accent,Style.teal,Style.muted][n])).frame(maxWidth:12).frame(height:CGFloat(numbers[index][n])/CGFloat(maxValue)*112) } }.frame(height:120,alignment:.bottom); Text(app.dateTitle(HabitCalendar.date(day,calendar:app.calendar)!)).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.muted)) } }.buttonStyle(.plain).frame(maxWidth:.infinity) } }.padding(.top,14)
    }
    var heatmap: some View { let start = app.calendar.dateInterval(of:.month,for:app.statsDate)!.start, days = app.calendar.range(of:.day,in:.month,for:app.statsDate)!.count, offset = (app.calendar.component(.weekday,from:start)+5)%7
        return VStack(alignment:.leading,spacing:12) { Text(app.t("当月习惯达成","This month’s habit goals")).font(ZBoxTextStyle.headline.swiftUIFont); Text(focused == nil ? app.t("颜色越深，达标习惯越多","Darker days mean more goals met"):app.t("当前习惯的每日进度","Daily progress for this habit")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)); LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:5),count:7),spacing:5) { ForEach(-offset..<0,id:\.self) { _ in Color.clear.frame(height:26) }; ForEach(0..<days,id:\.self) { index in let date = app.calendar.date(byAdding:.day,value:index,to:start)!, day = HabitCalendar.day(date,calendar:app.calendar), future = date > app.statsDate
                let percent = focused.map { h -> Double in let p = app.progress(h.id,day:day); return min(1,p.0/max(1,p.1)) } ?? dayProgress(day)
                Button { click(date) } label: { Text(String(index+1)).font(ZBoxTextStyle.caption.swiftUIFont).frame(maxWidth:.infinity).frame(height:26).background(ink(Style.teal).opacity(future ? 0.03:0.08+percent*0.75)).clipShape(RoundedRectangle(cornerRadius:5)) }.buttonStyle(.plain).disabled(future)
            } }; Text(app.t("未来日期不参与达成率计算。","Future days are excluded from progress.")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.muted)) }
    }
    func dayProgress(_ day:String) -> Double {
        let planned = Set(app.records.filter { $0.day == day }.map { $0.habit.id })
        let met = planned.filter { id in let p = app.progress(id,day:day); return p.0 >= p.1 }.count
        return Double(met)/Double(max(1,planned.count))
    }
    func tableHeader(_ first:String) -> some View { HStack { Text(first).frame(maxWidth:.infinity,alignment:.leading); Text(app.t("完成量 / 目标","Progress / goal")).frame(width:160,alignment:.leading); ForEach([app.t("提醒","Reminded"),app.t("完成","Done"),app.t("忽略","Skipped"),app.t("延后","Snoozed")],id:\.self) { Text($0).lineLimit(1).minimumScaleFactor(0.9).frame(width:70) } }.font(ZBoxTextStyle.tableHeader.swiftUIFont).foregroundStyle(ink(Style.muted)) }
    func tableRow(title:String,progress:String,stats:HabitStatistics,action:@escaping()->Void) -> some View { VStack(spacing:10) { HStack { Button(title,action:action).buttonStyle(.plain).foregroundStyle(ink(Style.accent)).frame(maxWidth:.infinity,alignment:.leading); Text(progress).frame(width:160,alignment:.leading); ForEach(Array([stats.reminders,stats.completed,stats.ignored,stats.snoozed].enumerated()),id:\.offset) { _,n in Text(String(n)).frame(width:70) } }.font(ZBoxTextStyle.body.swiftUIFont); Divider() } }
}
