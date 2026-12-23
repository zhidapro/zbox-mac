import AppKit
import SwiftUI
import HabitReminderCore
import ToolboxUI

struct HabitEditor: View {
    @ObservedObject var app: HabitApp
    let initial: Habit
    @State private var draft: Habit
    @State private var start: Date
    @State private var timeIndex: Int?
    @State private var hoveringTime: Int?
    @State private var error = ""
    @State private var durationChoice: Int
    @State private var windows: [HabitReminderWindow]
    init(app:HabitApp,initial:Habit) { self.app = app; self.initial = initial; _draft = State(initialValue:initial); _windows = State(initialValue:initial.reminderWindows); _start = State(initialValue:HabitCalendar.date(initial.startDay,calendar:app.calendar) ?? app.now); _durationChoice = State(initialValue:[0,21,30,100].contains(initial.duration) ? initial.duration:-1) }
    var body: some View {
        VStack(spacing:0) {
            HStack(alignment:.top,spacing:16) {
                VStack(alignment:.leading,spacing:7) {
                    Text(app.habits.contains { $0.id == initial.id } ? app.t("编辑习惯","Edit habit"):app.t("开始一个小习惯","Start a small ritual")).font(ZBoxTextStyle.windowTitle.swiftUIFont)
                    Text(app.t("让提醒适应生活，也给自己留一点余地。","Make room for a routine that fits your life.")).font(ZBoxTextStyle.body.swiftUIFont).foregroundStyle(ink(Style.secondary))
                }
                Spacer()
                Button("×") { cancel() }.buttonStyle(.plain).font(.system(size:20)).foregroundStyle(ink(Style.secondary)).frame(width:30,height:30).background(ink(Style.canvas)).clipShape(RoundedRectangle(cornerRadius:8)).accessibilityLabel(app.t("关闭","Close"))
            }.padding(.horizontal,28).padding(.top,26).padding(.bottom,20)
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    templates
                    field(app.t("习惯名称","Habit name")) {
                        TextField(app.t("想为自己做点什么？","What would you like to do?"),text:$draft.name).textFieldStyle(HabitInputStyle()).accessibilityIdentifier("habit.editor.name")
                    }
                    HStack(alignment:.top,spacing:20) {
                        field(app.t("重复频率","Repeat")) {
                            HabitSelect(title:app.t("重复频率","Repeat"),selection:$draft.frequency,choices:repeatChoices)
                            repeatDetails
                        }
                        field(app.t("所属分组","Group")) {
                            HabitSelect(title:app.t("所属分组","Group"),selection:$draft.group,choices:app.groups.map { (app.groupName($0.id),$0.id) })
                        }
                    }
                    HStack(alignment:.top,spacing:20) {
                        field(app.t("目标","Goal")) {
                            HabitSelect(title:app.t("目标","Goal"),selection:$draft.goal,choices:[(app.t("每天完成一定量","Daily amount"),"amount"),(app.t("每次提醒完成打卡","Check in each reminder"),"each")])
                            if draft.goal == "amount" {
                                HStack(spacing:12) {
                                    TextField(app.t("目标量","Amount"),value:$draft.target,format:.number).frame(width:104)
                                    Rectangle().fill(ink(Style.line)).frame(width:1,height:20)
                                    TextField(app.t("单位","Unit"),text:$draft.unit)
                                }.textFieldStyle(.plain).font(ZBoxTextStyle.reading.swiftUIFont).padding(.horizontal,12).frame(height:42).modifier(HabitFieldBorder())
                            }
                        }
                        field(app.t("每次默认记录","Default check-in amount")) {
                            HStack(spacing:8) {
                                TextField("",value:$draft.increment,format:.number).textFieldStyle(.plain).font(ZBoxTextStyle.reading.swiftUIFont)
                                Text(draft.goal == "each" ? app.t("次","times"):draft.unit).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary))
                            }.padding(.horizontal,12).frame(height:42).modifier(HabitFieldBorder()).disabled(draft.goal == "each").opacity(draft.goal == "each" ? 0.6:1)
                            Text(app.t("打卡时可以调整本次完成量","You can adjust the amount at check-in")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.muted)).padding(.top,3)
                        }
                    }
                    HStack(alignment:.top,spacing:20) {
                        field(app.t("开始日期","Start date")) {
                            HabitDateField(title:app.t("开始日期","Start date"),selection:$start,english:app.english).onChange(of:start) { value in draft.startDay = HabitCalendar.day(value,calendar:app.calendar) }
                        }
                        field(app.t("坚持天数","Duration")) {
                            HabitSelect(title:app.t("坚持天数","Duration"),selection:$durationChoice,choices:durationChoices)
                            if durationChoice == -1 { TextField(app.t("天数","Days"),value:$draft.duration,format:.number).textFieldStyle(HabitInputStyle()) }
                        }
                    }
                    Rectangle().fill(ink(Style.line)).frame(height:1).padding(.vertical,2)
                    field(app.t("提醒安排","Reminder schedule")) {
                        HabitSelect(title:app.t("提醒安排","Reminder schedule"),selection:$draft.reminderMode,choices:[(app.t("指定时间（支持多个）","At specific times"),"times"),(app.t("时间段内循环提醒（支持多个）","Repeat within time windows"),"interval")])
                        if draft.reminderMode == "times" { timeChips.padding(.top,5) }
                        else { timeWindows.padding(.top,5) }
                    }
                    field(app.t("提醒时对自己说","A little encouragement")) {
                        TextField(app.t("给自己一句温柔的提醒","A gentle reminder to yourself"),text:$draft.note,axis:.vertical).lineLimit(1...3).textFieldStyle(HabitInputStyle())
                    }
                    if !error.isEmpty { Text(error).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true) }
                }.padding(.horizontal,28).padding(.top,2).padding(.bottom,20)
            }
            Divider()
            HStack(spacing:12) {
                Spacer()
                Button(app.t("取消","Cancel")) { cancel() }.buttonStyle(HabitButton(width:132,height:40))
                Button(app.t("保存习惯","Save habit")) { save() }.buttonStyle(HabitButton(primary:true,width:132,height:40)).keyboardShortcut(.defaultAction).disabled(draft.reminderMode == "interval" && !overlappingWindows.isEmpty).opacity(draft.reminderMode == "interval" && !overlappingWindows.isEmpty ? 0.45:1).accessibilityIdentifier("habit.editor.save")
            }.padding(.horizontal,28).padding(.vertical,18)
        }.frame(width:720,height:min(880,(NSScreen.main?.visibleFrame.height ?? 1000)-96)).foregroundStyle(ink(Style.ink)).background(ink(Style.surface))
        .onChange(of:draft) { _ in if app.editing?.id == initial.id { app.editingDirty = draft != initial } }
        .onChange(of:windows) { _ in draft.windows = windows; error = "" }
        .onChange(of:durationChoice) { value in if value >= 0 { draft.duration = value } }
        .onExitCommand { cancel() }
    }
    var templates: some View {
        HStack(spacing:10) {
            ForEach(["water","stand","run","meditate","book","words"],id:\.self) { kind in
                Button {
                    var value = app.template(kind); value.id = draft.id; value.startDay = draft.startDay; value.effectiveAt = draft.effectiveAt; draft = value; windows = value.reminderWindows; durationChoice = 0
                } label: {
                    VStack(spacing:6) { HabitGlyph(kind:kind,size:32); Text(kindName(kind)).font(ZBoxTextStyle.badge.swiftUIFont) }
                        .frame(maxWidth:.infinity).frame(height:68).background(ink(draft.kind == kind ? Style.soft:Style.surface))
                        .clipShape(RoundedRectangle(cornerRadius:10)).overlay(RoundedRectangle(cornerRadius:10).stroke(ink(draft.kind == kind ? Style.accent:Style.line),lineWidth:draft.kind == kind ? 1.5:1))
                }.buttonStyle(.plain)
            }
        }
    }
    var repeatChoices: [(String,String)] { [(app.t("每天","Every day"),"daily"),(app.t("周一至周五","Weekdays"),"weekdays"),(app.t("指定星期","Selected weekdays"),"days"),(app.t("每周几天","Days per week"),"weekly"),(app.t("每隔几天","Every N days"),"interval")] }
    var durationChoices: [(String,Int)] { [(app.t("长期坚持","Ongoing"),0)] + [21,30,100].map { (app.t("\($0)天","\($0) days"),$0) } + [(app.t("自定义","Custom"),-1)] }
    @ViewBuilder var repeatDetails: some View {
        if draft.frequency == "days" {
            HStack(spacing:4) { ForEach([2,3,4,5,6,7,1],id:\.self) { day in
                Button((app.english ? ["S","M","T","W","T","F","S"]:["日","一","二","三","四","五","六"])[day-1]) { if draft.weekdays.contains(day) { draft.weekdays.removeAll { $0 == day } } else { draft.weekdays.append(day) } }.buttonStyle(HabitButton(selected:draft.weekdays.contains(day),compact:true,width:32,height:30))
            } }
        }
        if draft.frequency == "weekly" { HabitSelect(title:app.t("每周天数","Days per week"),selection:$draft.weeklyDays,choices:(1...7).map { (app.t("每周 \($0) 天","\($0) days per week"),$0) }) }
        if draft.frequency == "interval" { HStack { Text(app.t("间隔天数","Days apart")).font(ZBoxTextStyle.caption.swiftUIFont); TextField("",value:$draft.interval,format:.number).textFieldStyle(HabitInputStyle()) } }
    }
    func kindName(_ kind:String) -> String { app.t(["water":"喝水","stand":"起立","run":"锻炼","meditate":"冥想","book":"阅读","words":"背单词"][kind]!,["water":"Water","stand":"Stand","run":"Move","meditate":"Calm","book":"Read","words":"Words"][kind]!) }
    var overlappingWindows: Set<Int> {
        let valid = windows.indices.filter { HabitCalendar.validTime(windows[$0].start) && HabitCalendar.validTime(windows[$0].end) && windows[$0].start < windows[$0].end }
        return Set(valid.filter { i in valid.contains { j in i != j && windows[i].start < windows[j].end && windows[j].start < windows[i].end } })
    }
    func windowValue<Value>(_ i: Int, _ key: WritableKeyPath<HabitReminderWindow,Value>, fallback: Value) -> Binding<Value> {
        Binding(get:{ windows.indices.contains(i) ? windows[i][keyPath:key]:fallback },set:{ if windows.indices.contains(i) { windows[i][keyPath:key] = $0 } })
    }
    var timeWindows: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text(app.t("分段安排","Time windows")).font(ZBoxTextStyle.control.swiftUIFont).foregroundStyle(ink(Style.secondary))
                Spacer()
                Button { addWindow() } label: { HStack(spacing:6) { LineIcon(name:"plus"); Text(app.t("添加时间段","Add window")) } }.buttonStyle(HabitButton(compact:true,height:32)).accessibilityIdentifier("habit.windows.add")
            }
            if !overlappingWindows.isEmpty { Text(app.t("标记的时间段存在重叠，请调整开始或结束时间。","The marked windows overlap. Adjust their start or end times.")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(.red).accessibilityIdentifier("habit.windows.overlap") }
            ForEach(windows.indices,id:\.self) { i in
                HStack(spacing:10) {
                    Text(String(format:"%02d",i+1)).font(ZBoxTextStyle.badge.swiftUIFont).foregroundStyle(ink(Style.secondary)).frame(width:22)
                    TextField("09:00",text:windowValue(i,\.start,fallback:"")).frame(width:112).accessibilityLabel(app.t("时间段\(i+1)开始","Window \(i+1) start")).accessibilityIdentifier("habit.windows.\(i).start")
                    Text("–").foregroundStyle(ink(Style.muted))
                    TextField("18:00",text:windowValue(i,\.end,fallback:"")).frame(width:112).accessibilityLabel(app.t("时间段\(i+1)结束","Window \(i+1) end")).accessibilityIdentifier("habit.windows.\(i).end")
                    Spacer(minLength:0)
                    Text(app.t("每","Every")).font(ZBoxTextStyle.caption.swiftUIFont)
                    TextField("60",value:windowValue(i,\.minutes,fallback:60),format:.number.grouping(.never)).frame(width:76).accessibilityLabel(app.t("时间段\(i+1)间隔分钟","Window \(i+1) interval in minutes")).accessibilityIdentifier("habit.windows.\(i).minutes")
                    Text(app.t("分钟","min")).font(ZBoxTextStyle.caption.swiftUIFont)
                    Button { windows.remove(at:i) } label: { LineIcon(name:"trash").frame(width:32,height:32) }.buttonStyle(.plain).foregroundStyle(ink(Style.secondary)).disabled(windows.count == 1).accessibilityLabel(app.t("删除时间段\(i+1)","Remove window \(i+1)")).accessibilityIdentifier("habit.windows.\(i).remove")
                }.textFieldStyle(HabitInputStyle()).padding(12).background(ink(Style.canvas)).clipShape(RoundedRectangle(cornerRadius:10)).overlay(RoundedRectangle(cornerRadius:10).stroke(overlappingWindows.contains(i) ? Color.red:.clear))
            }
            Text(app.t("各段独立设置间隔，时间段不能重叠；首尾相接时只提醒一次。每天最多48次，间隔15–720分钟。","Set each interval independently. Windows must not overlap; shared endpoints remind once. Up to 48 times per day, 15–720 minutes apart.")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)).fixedSize(horizontal:false,vertical:true)
        }
    }
    func addWindow() {
        guard windows.count < 48 else { error = app.t("每天最多48个提醒时间。","Up to 48 reminder times per day."); return }
        let occupied = windows.filter { HabitCalendar.validTime($0.start) && HabitCalendar.validTime($0.end) && $0.start < $0.end }.sorted { $0.start < $1.start }
        func minute(_ value:String)->Int { let parts = value.split(separator:":").compactMap { Int($0) }; return parts[0]*60+parts[1] }
        var cursor = 0, gaps: [(Int,Int)] = []
        for range in occupied { let start = minute(range.start); if start > cursor { gaps.append((cursor,start)) }; cursor = max(cursor,minute(range.end)) }
        if cursor < 1439 { gaps.append((cursor,1439)) }
        if let gap = gaps.last {
            let end = min(gap.0+120,gap.1)
            windows.append(HabitReminderWindow(start:String(format:"%02d:%02d",gap.0/60,gap.0%60),end:String(format:"%02d:%02d",end/60,end%60)))
        } else { error = app.t("当天已无空余时间，请先调整已有时间段。","No time remains in the day. Adjust an existing window first.") }
    }
    func field<Content:View>(_ title:String,@ViewBuilder content:()->Content) -> some View { VStack(alignment:.leading,spacing:8) { Text(title).font(ZBoxTextStyle.control.swiftUIFont).foregroundStyle(ink(Style.secondary)); content() }.frame(maxWidth:.infinity,alignment:.leading) }
    var timeChips: some View { VStack(alignment:.leading,spacing:8) {
        LazyVGrid(columns:[GridItem(.adaptive(minimum:94,maximum:104),spacing:10)],alignment:.leading,spacing:10) {
            ForEach(Array(draft.times.indices),id:\.self) { i in HStack(spacing:0) { TextField("HH:mm",text:Binding(get:{ draft.times.indices.contains(i) ? draft.times[i]:"" },set:{ if draft.times.indices.contains(i) { draft.times[i] = String($0.prefix(5)) } })).textFieldStyle(.plain).multilineTextAlignment(.center).font(ZBoxTextStyle.reading.swiftUIFont).padding(.leading,10); Button { timeIndex = i } label: { LineIcon(name:"down").frame(width:24,height:40).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(app.t("选择提醒时间","Choose reminder time")) }.frame(height:42).modifier(HabitFieldBorder()).onHover { hoveringTime = $0 ? i:nil }.overlay(alignment:.topTrailing) { if hoveringTime == i || timeIndex == i { Button("×") { timeIndex = nil; if draft.times.indices.contains(i) { draft.times.remove(at:i) } }.buttonStyle(.plain).font(.system(size:12)).foregroundStyle(ink(Style.surface)).frame(width:16,height:16).background(ink(Style.secondary)).clipShape(Circle()).offset(x:4,y:-5) } }.popover(isPresented:Binding(get:{ timeIndex == i },set:{ if !$0 { timeIndex = nil } }),arrowEdge:.bottom) {
                let values = Array(Set((0..<48).map { String(format:"%02d:%02d",$0/2,$0%2*30) } + (draft.times.indices.contains(i) && HabitCalendar.validTime(draft.times[i]) ? [draft.times[i]]:[]))).sorted()
                ScrollViewReader { proxy in ScrollView { VStack(spacing:0) { ForEach(values,id:\.self) { time in Button { if draft.times.indices.contains(i) { draft.times[i] = time }; timeIndex = nil } label: { HStack { Text(time); Spacer(); if draft.times.indices.contains(i),draft.times[i] == time { LineIcon(name:"check").foregroundStyle(ink(Style.accent)) } }.font(ZBoxTextStyle.body.swiftUIFont).padding(10).contentShape(Rectangle()) }.buttonStyle(.plain).id(time) } } }.frame(width:145,height:240).onAppear { if draft.times.indices.contains(i) { proxy.scrollTo(draft.times[i],anchor:.center) } } }
            } }
            Button { addTime() } label: { LineIcon(name:"plus").frame(width:42,height:42).modifier(HabitFieldBorder()).frame(maxWidth:.infinity,alignment:.leading) }.buttonStyle(.plain).accessibilityLabel(app.t("添加提醒时间","Add reminder time"))
        }
        Text(app.t("可直接输入时间，或展开列表选择；＋ 添加，悬浮可删除。","Type a time or open the list. Use + to add; hover to remove.")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.muted))
    } }
    func addTime() {
        guard draft.times.count < 48 else { error = app.t("每天最多48个提醒时间。","Up to 48 reminder times per day."); return }
        let pieces = (draft.times.last ?? "08:30").split(separator:":").compactMap { Int($0) }, base = pieces.count == 2 ? (pieces[0]*60+pieces[1]+30)%1440:540
        for i in 0..<48 { let minute = (base+i*30)%1440, value = String(format:"%02d:%02d",minute/60,minute%60); if !draft.times.contains(value) { draft.times.append(value); break } }
    }
    func cancel() { if app.prepareClose() { app.editing = nil; app.editingDirty = false } }
    func save() {
        do {
            if draft.reminderMode == "interval" {
                draft.windows = windows; draft.times = try draft.intervalTimes()
            }
            draft.times = Array(Set(draft.times)).sorted(); draft.name = draft.name.trimmingCharacters(in:.whitespacesAndNewlines)
            if draft.goal == "each" { draft.target = 1; draft.increment = 1; draft.unit = app.t("次","times") }
            if durationChoice >= 0 { draft.duration = durationChoice }; try draft.validate(); app.save(draft)
        } catch { self.error = error.localizedDescription }
    }
}
struct RecordEditor: View {
    @ObservedObject var app: HabitApp
    let occurrence: HabitOccurrence
    @Environment(\.dismiss) private var dismiss
    @State private var amount:Double
    @State private var note:String
    init(app:HabitApp,occurrence:HabitOccurrence) { self.app = app; self.occurrence = occurrence; _amount = State(initialValue:occurrence.amount > 0 ? occurrence.amount:occurrence.habit.increment); _note = State(initialValue:occurrence.note) }
    var body: some View { VStack(alignment:.leading,spacing:18) {
        HStack { HabitGlyph(kind:occurrence.habit.kind,size:48); VStack(alignment:.leading,spacing:5) { Text(occurrence.habit.name).font(ZBoxTextStyle.sectionTitle.swiftUIFont); Text(app.dateTitle(HabitCalendar.date(occurrence.day,calendar:app.calendar)!,full:true)+" · "+occurrence.time).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)) }; Spacer() }
        let p = app.progress(occurrence.habit.id,day:occurrence.day)
        HStack { detailValue(app.t("当日累计","Daily total"),p.0.formatted()); Spacer(); detailValue(app.t("当日目标","Daily goal"),p.1.formatted()); Spacer(); detailValue(app.t("延后次数","Snoozes"),String(occurrence.snoozes)) }.padding(14).background(ink(Style.canvas)).clipShape(RoundedRectangle(cornerRadius:9))
        Text(app.t("本次完成量","Amount this time")).font(ZBoxTextStyle.control.swiftUIFont); HStack { TextField("",value:$amount,format:.number).textFieldStyle(.roundedBorder); Text(occurrence.habit.unit) }
        Text(app.t("打卡日志（可选）","A note (optional)")).font(ZBoxTextStyle.control.swiftUIFont); TextEditor(text:$note).font(ZBoxTextStyle.body.swiftUIFont).frame(height:100).padding(6).background(ink(Style.surface)).overlay(RoundedRectangle(cornerRadius:7).stroke(ink(Style.line)))
        HStack(spacing:10) {
            Button(app.t("返回","Back")) { cancel() }.buttonStyle(HabitButton()); Spacer()
            Button(occurrence.status == "pending" ? app.t("忽略本次","Skip this time"):app.t("撤销处理","Undo")) { if app.update(occurrence,occurrence.status == "pending" ? "ignore":"undo") { app.recordDirty = false; dismiss() } }.buttonStyle(HabitButton())
            Button(app.t("保存记录","Save log")) { if app.update(occurrence,"complete",amount:amount,note:note) { app.recordDirty = false; dismiss() } }.buttonStyle(HabitButton(primary:true))
        }
    }.padding(24).frame(width:480).foregroundStyle(ink(Style.ink)).background(ink(Style.surface)).onChange(of:amount) { _ in app.recordDirty = true }.onChange(of:note) { _ in app.recordDirty = true }.onDisappear { app.recordDirty = false }.onExitCommand { cancel() } }
    func detailValue(_ name:String,_ value:String) -> some View { VStack(alignment:.leading,spacing:7) { Text(name).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)); Text(value).font(.system(size:22,weight:.semibold)) } }
    func cancel() { if app.recordDirty,app.preferences.closeReminder,!presentReminder(title:app.t("放弃本次编辑？","Discard these edits?"),message:app.t("尚未保存的记录修改会被丢弃。","Unsaved log changes will be discarded."),primary:app.t("返回编辑","Back to editing"),secondary:app.t("放弃编辑","Discard edits")) { return }; app.recordDirty = false; dismiss() }
}
struct HabitHistory: View {
    @ObservedObject var app: HabitApp
    let habit:Habit
    @State private var rows:[HabitOccurrence] = []
    @State private var selected:HabitOccurrence?
    @Environment(\.dismiss) private var dismiss
    var current:Habit { app.habits.first { $0.id == habit.id } ?? habit }
    var recentRows:[HabitOccurrence] { Array(rows.sorted { $0.scheduledAt > $1.scheduledAt }.prefix(100).reversed()) }
    var body: some View { VStack(alignment:.leading,spacing:18) {
        let metDays = Set(Dictionary(grouping: rows, by: \.day).compactMap { day, dailyRows -> String? in
            let progress = app.progress(habit.id, day: day, rows: dailyRows)
            return progress.0 >= progress.1 ? day : nil
        })
        let streak = HabitStatistics.currentStreak(for: current, metDays: metDays, today: app.today, calendar: app.calendar)
        HStack { HabitGlyph(kind:habit.kind,size:48); VStack(alignment:.leading,spacing:4) { Text(current.name).font(ZBoxTextStyle.sectionTitle.swiftUIFont); Text(app.frequency(current)).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)) }; Spacer(); Button("×") { dismiss() }.buttonStyle(.plain) }
        HStack { metric(app.t("连续达标","Current streak"),String(streak)); Spacer(); metric(app.t("累计达标","Goals met"),String(metDays.count)); Spacer(); metric(app.t("总完成量","Total amount"),rows.filter { $0.status == "completed" && $0.habit.sharesProgress(with:current) }.reduce(0) { $0+$1.amount }.formatted()) }.padding(14).background(ink(Style.canvas)).clipShape(RoundedRectangle(cornerRadius:9))
        HStack { Text(app.t("最近记录","Recent history")).font(ZBoxTextStyle.headline.swiftUIFont); Spacer(); Text(app.t("由早到晚","Oldest to newest")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)) }
        ScrollView { VStack(spacing:0) { ForEach(recentRows) { o in HStack { Text(app.dateTitle(o.scheduledAt)+" "+o.time).frame(width:115,alignment:.leading); Text(o.status == "completed" ? "+\(o.amount.formatted()) \(o.habit.unit)":o.status == "ignored" ? app.t("已忽略","Skipped"):app.t("未完成","Pending")); Spacer(); Button(app.t("查看记录","View log")) { selected = o }.buttonStyle(.plain).foregroundStyle(ink(Style.accent)) }.font(ZBoxTextStyle.body.swiftUIFont).padding(.vertical,10); Divider() } } }.frame(height:220)
        HStack(spacing:10) { Button { app.toggleHabit(current) } label: { HStack(spacing:6) { LineIcon(name:current.paused ? "play":"pause"); Text(current.paused ? app.t("恢复","Resume"):app.t("暂停","Pause")) } }.buttonStyle(HabitButton()); Button { if presentReminder(title:app.t("更改归档状态？","Change archive status?"),message:app.t("历史记录保留，归档期间停止提醒。","History is kept. Archived habits send no reminders."),primary:app.t("返回","Back"),secondary:app.t("确定更改","Apply change")) { app.toggleHabit(current,archived:true) } } label: { HStack(spacing:6) { LineIcon(name:current.archived ? "unarchive":"archive"); Text(current.archived ? app.t("恢复归档","Unarchive"):app.t("归档","Archive")) } }.buttonStyle(HabitButton()); Button { _ = app.deleteHabit(current) } label: { HStack(spacing:6) { LineIcon(name:"trash"); Text(app.t("删除","Delete")) } }.buttonStyle(HabitButton(destructive:true)).accessibilityIdentifier("habit.history.delete"); Spacer(); Button { dismiss() } label: { HStack(spacing:6) { LineIcon(name:"close"); Text(app.t("关闭","Close")) } }.buttonStyle(HabitButton(primary:true)) }
    }.padding(24).frame(width:540).foregroundStyle(ink(Style.ink)).background(ink(Style.surface)).onAppear { load() }.sheet(item:$selected,onDismiss:{ load() }) { o in RecordEditor(app:app,occurrence:o) } }
    func metric(_ name:String,_ value:String) -> some View { VStack(alignment:.leading,spacing:7) { Text(name).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)); Text(value).font(.system(size:22,weight:.semibold)) } }
    func load() { app.perform { rows = try app.store.occurrences(for: habit.id) } }
}
struct StatisticsDay:View {
    @ObservedObject var app:HabitApp
    let day:String,habitID:String
    @State private var selected:HabitOccurrence?
    @Environment(\.dismiss) private var dismiss
    var rows:[HabitOccurrence] { app.records.filter { $0.day == day && $0.habit.id == habitID }.sorted { $0.nextAt < $1.nextAt } }
    var body:some View { VStack(alignment:.leading,spacing:16) { HStack { VStack(alignment:.leading,spacing:4) { Text(app.habits.first { $0.id == habitID }?.name ?? app.t("习惯记录","Habit history")).font(ZBoxTextStyle.sectionTitle.swiftUIFont); Text(day).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)) }; Spacer(); Button("×") { dismiss() }.buttonStyle(.plain) }; let s = HabitStatistics(rows); Text(app.t("提醒 \(s.reminders) · 完成 \(s.completed) · 忽略 \(s.ignored) · 延后 \(s.snoozed)","Reminded \(s.reminders) · Done \(s.completed) · Skipped \(s.ignored) · Snoozed \(s.snoozed)")).font(ZBoxTextStyle.caption.swiftUIFont).padding(12).frame(maxWidth:.infinity,alignment:.leading).background(ink(Style.soft)).clipShape(RoundedRectangle(cornerRadius:8)); ScrollView { ForEach(rows) { o in HStack { Text(o.time); Spacer(); Text(o.status == "completed" ? app.t("已完成","Done"):o.status == "ignored" ? app.t("已忽略","Skipped"):app.t("未完成","Pending")); Button(app.t("查看记录","View log")) { selected = o }.buttonStyle(.plain).foregroundStyle(ink(Style.accent)) }.font(ZBoxTextStyle.caption.swiftUIFont).padding(.vertical,9); Divider() } }.frame(maxHeight:300); Button(app.t("返回统计","Back to insights")) { dismiss() }.buttonStyle(HabitButton(primary:true)).frame(maxWidth:.infinity,alignment:.trailing) }.padding(24).frame(width:500).foregroundStyle(ink(Style.ink)).background(ink(Style.surface)).sheet(item:$selected) { o in RecordEditor(app:app,occurrence:o) } }
}
struct GroupsEditor: View {
    @ObservedObject var app: HabitApp
    let original: [HabitGroup]
    @State private var drafts: [HabitGroup]
    @State private var newName = ""
    @State private var removed: [(HabitGroup,Int)] = []
    @State private var error = ""
    @Environment(\.dismiss) private var dismiss
    init(app:HabitApp) { self.app = app; original = app.groups; _drafts = State(initialValue:app.groups) }
    var dirty: Bool { drafts != original || !newName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
    var destination: String { drafts.first { $0.id == "life" }?.name ?? app.t("生活日常","Everyday") }
    var body: some View {
        VStack(spacing:0) {
            HStack(alignment:.top,spacing:16) {
                VStack(alignment:.leading,spacing:7) {
                    Text(app.t("管理分组","Manage groups")).font(ZBoxTextStyle.windowTitle.swiftUIFont)
                    Text(app.t("按生活节奏整理习惯，修改完成后统一保存。","Organize your routines, then save your changes together.")).font(ZBoxTextStyle.body.swiftUIFont).foregroundStyle(ink(Style.secondary))
                }
                Spacer()
                Button("×") { cancel() }.font(.system(size:20)).foregroundStyle(ink(Style.secondary)).frame(width:30,height:30).background(ink(Style.canvas)).clipShape(RoundedRectangle(cornerRadius:8)).buttonStyle(.plain).accessibilityLabel(app.t("关闭","Close"))
            }.padding(.horizontal,28).padding(.top,26).padding(.bottom,22)
            VStack(alignment:.leading,spacing:14) {
                HStack { Text(app.t("当前分组","Your groups")).font(ZBoxTextStyle.rowTitle.swiftUIFont); Text(String(drafts.count)).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)).padding(.horizontal,7).padding(.vertical,3).background(ink(Style.canvas)).clipShape(Capsule()); Spacer() }
                ScrollView {
                    VStack(spacing:10) {
                        ForEach(drafts) { group in groupRow(group) }
                    }.padding(.vertical,1)
                }.frame(maxHeight:.infinity)
                if let last = removed.last {
                    HStack(spacing:10) {
                        Text(app.t("已移除「\(last.0.name)」，保存后生效。","“\(last.0.name)” will be removed when saved.")).font(ZBoxTextStyle.caption.swiftUIFont).lineLimit(2)
                        Spacer()
                        Button(app.t("撤销","Undo")) { if let value = removed.popLast() { drafts.insert(value.0,at:min(value.1,drafts.count)) }; error = "" }.buttonStyle(.plain).font(ZBoxTextStyle.control.swiftUIFont).foregroundStyle(ink(Style.accent))
                    }.padding(12).background(ink(Style.soft)).clipShape(RoundedRectangle(cornerRadius:9))
                }
                Text(app.t("删除分组后，其中的习惯会移入「\(destination)」，打卡记录保留。","Habits in removed groups move to “\(destination)”. Check-in history is kept.")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)).fixedSize(horizontal:false,vertical:true)
                Divider().padding(.vertical,2)
                VStack(alignment:.leading,spacing:8) {
                    Text(app.t("新建分组","New group")).font(ZBoxTextStyle.control.swiftUIFont).foregroundStyle(ink(Style.secondary))
                    HStack(spacing:12) {
                        TextField(app.t("输入分组名称","Enter a group name"),text:$newName).textFieldStyle(HabitInputStyle()).onSubmit { add() }.accessibilityIdentifier("habit.groups.new")
                        Button { add() } label: { HStack(spacing:6) { LineIcon(name:"plus"); Text(app.t("添加","Add")) } }.buttonStyle(HabitButton(width:104,height:42))
                    }
                    Text(app.t("名称最多20字，按 Enter 添加，保存后生效。","Up to 20 characters. Press Enter to add; save to apply.")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.muted))
                }
                if !error.isEmpty { Text(error).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true) }
            }.padding(.horizontal,28).padding(.bottom,22)
            Divider()
            HStack(spacing:12) {
                Text(dirty ? app.t("有未保存的修改","Unsaved changes"):app.t("所有修改已保存","All changes saved")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.muted))
                Spacer()
                Button(app.t("取消","Cancel")) { cancel() }.buttonStyle(HabitButton(width:128,height:40))
                Button(app.t("保存更改","Save changes")) { save() }.buttonStyle(HabitButton(primary:true,width:128,height:40)).disabled(!dirty).opacity(dirty ? 1:0.5).accessibilityIdentifier("habit.groups.save")
            }.padding(.horizontal,28).padding(.vertical,18)
        }.frame(width:640,height:min(600,(NSScreen.main?.visibleFrame.height ?? 1000)-96)).foregroundStyle(ink(Style.ink)).background(ink(Style.surface))
            .onChange(of:drafts) { _ in app.groupsDirty = dirty; error = "" }
            .onChange(of:newName) { _ in app.groupsDirty = dirty; error = "" }
            .onDisappear { app.groupsDirty = false }.onExitCommand { cancel() }
    }
    func groupRow(_ group:HabitGroup) -> some View {
        let count = app.habits.filter { $0.group == group.id }.count
        return HStack(spacing:10) {
            LineIcon(name:"groups").foregroundStyle(ink(Style.accent)).frame(width:36,height:36).background(ink(Style.soft)).clipShape(RoundedRectangle(cornerRadius:9))
            TextField(app.t("分组名称","Group name"),text:Binding(get:{ drafts.first { $0.id == group.id }?.name ?? "" },set:{ value in if let index = drafts.firstIndex(where:{ $0.id == group.id }) { drafts[index].name = value } })).textFieldStyle(HabitInputStyle()).accessibilityIdentifier("habit.groups.name."+group.id)
            Text(app.t("\(count)个习惯","\(count) habits")).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.secondary)).lineLimit(1).minimumScaleFactor(0.9).frame(width:64)
            Button { if let index = drafts.firstIndex(where:{ $0.id == group.id }) { removed.append((drafts[index],index)); drafts.remove(at:index) } } label: { LineIcon(name:group.id == "life" ? "lock":"trash") }.buttonStyle(HabitButton(compact:true,width:32,height:32)).disabled(group.id == "life").opacity(group.id == "life" ? 0.45:1)
                .help(group.id == "life" ? app.t("用于接收未分组的习惯，不能删除。","Kept for habits from removed groups."):app.t("删除分组，保存后生效","Remove group when saved"))
                .accessibilityLabel(group.id == "life" ? app.t("保留分组，不能删除","Protected group"):app.t("删除分组","Remove group")).accessibilityIdentifier("habit.groups.remove."+group.id)
        }.padding(10).background(ink(Style.canvas)).clipShape(RoundedRectangle(cornerRadius:10)).overlay(RoundedRectangle(cornerRadius:10).stroke(ink(Style.line)))
    }
    func validate(_ values:[HabitGroup]) throws {
        if values.contains(where:{ $0.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }) { throw HabitError.invalid(app.t("分组名称不能为空。","A group name cannot be empty.")) }
        if values.contains(where:{ $0.name.trimmingCharacters(in:.whitespacesAndNewlines).count > 20 }) { throw HabitError.invalid(app.t("分组名称最多20字。","Group names can contain up to 20 characters.")) }
        let names = values.map { $0.name.trimmingCharacters(in:.whitespacesAndNewlines).lowercased() }
        if Set(names).count != names.count { throw HabitError.invalid(app.t("已有同名分组，请换个名称。","That group name is already in use.")) }
    }
    func add() {
        do { let value = HabitGroup(name:newName.trimmingCharacters(in:.whitespacesAndNewlines)); try validate(drafts+[value]); drafts.append(value); newName = ""; app.groupsDirty = true }
        catch { self.error = error.localizedDescription }
    }
    func save() {
        do {
            var values = drafts.map { HabitGroup(id:$0.id,name:$0.name.trimmingCharacters(in:.whitespacesAndNewlines)) }
            if !newName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { values.append(HabitGroup(name:newName.trimmingCharacters(in:.whitespacesAndNewlines))) }
            try validate(values); try app.store.saveGroups(values); try app.load(); close()
        } catch { self.error = error.localizedDescription }
    }
    func cancel() {
        if dirty,app.preferences.closeReminder,!presentReminder(title:app.t("放弃分组修改？","Discard group changes?"),message:app.t("尚未保存的新增、改名和删除将被丢弃。","Unsaved additions, renames and removals will be discarded."),primary:app.t("返回编辑","Back to editing"),secondary:app.t("放弃修改","Discard changes")) { return }
        close()
    }
    func close() { app.groupsDirty = false; app.managingGroups = false; dismiss() }
}
