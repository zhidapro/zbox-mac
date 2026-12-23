import AppKit
import SwiftUI
import ToolboxUI

/// Shared field geometry for the editor and the insights toolbar.
struct HabitFieldBorder: ViewModifier {
    @Environment(\.habitAppearance) private var appearance
    var focused = false
    func body(content: Content) -> some View {
        content.background(ink(Style.surface, appearance: appearance))
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(ink(focused ? Style.accent : Style.line, appearance: appearance), lineWidth: focused ? 1.5 : 1))
    }
}
struct HabitInputStyle: TextFieldStyle {
    @FocusState private var focused: Bool
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.textFieldStyle(.plain).font(ZBoxTextStyle.reading.swiftUIFont)
            .focused($focused).padding(.horizontal, 12).padding(.vertical, 10)
            .frame(minHeight: 42).modifier(HabitFieldBorder(focused: focused))
    }
}
struct HabitSelect<Value: Hashable>: View {
    @Environment(\.habitAppearance) private var appearance
    let title: String
    @Binding var selection: Value
    let choices: [(String, Value)]
    var placeholder = ""
    var height: CGFloat = 42
    @State private var showing = false
    var current: String { choices.first { $0.1 == selection }?.0 ?? placeholder }
    var body: some View {
        Button { showing.toggle() } label: {
            HStack(spacing:10) {
                Text(current).foregroundStyle(ink(choices.isEmpty ? Style.muted : Style.ink, appearance:appearance)).lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                LineIcon(name:"down").foregroundStyle(ink(Style.secondary,appearance:appearance))
            }.font(ZBoxTextStyle.reading.swiftUIFont).padding(.horizontal,12).frame(height:height)
                .contentShape(Rectangle()).modifier(HabitFieldBorder(focused:showing))
        }.buttonStyle(.plain).disabled(choices.isEmpty).accessibilityLabel(title).accessibilityValue(current)
            .popover(isPresented:$showing,arrowEdge:.bottom) {
                ScrollView {
                    VStack(spacing:2) {
                        ForEach(choices.indices,id:\.self) { index in
                            Button { selection = choices[index].1; showing = false } label: {
                                HStack(spacing:12) {
                                    Text(choices[index].0).frame(maxWidth:.infinity,alignment:.leading)
                                    if selection == choices[index].1 { LineIcon(name:"check") }
                                }.font(ZBoxTextStyle.body.swiftUIFont).foregroundStyle(ink(selection == choices[index].1 ? Style.accent:Style.ink,appearance:appearance))
                                    .padding(.horizontal,12).frame(minHeight:36).contentShape(Rectangle())
                                    .background(selection == choices[index].1 ? ink(Style.soft,appearance:appearance):.clear).clipShape(RoundedRectangle(cornerRadius:6))
                            }.buttonStyle(.plain)
                        }
                    }.padding(6)
                }.frame(width:280,height:min(278,CGFloat(choices.count)*38+12)).background(ink(Style.surface,appearance:appearance)).onExitCommand { showing = false }
            }
    }
}
struct HabitDateField: View {
    @Environment(\.habitAppearance) private var appearance
    let title: String
    @Binding var selection: Date
    var maximum: Date? = nil
    var english = false
    @State private var showing = false
    var body: some View {
        Button { showing.toggle() } label: {
            HStack(spacing: 10) {
                Text(selection.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).locale(Locale(identifier: english ? "en_US" : "zh_CN"))))
                    .font(ZBoxTextStyle.reading.swiftUIFont).monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
                LineIcon(name: "calendar").foregroundStyle(ink(Style.secondary, appearance: appearance))
            }.foregroundStyle(ink(Style.ink, appearance: appearance)).padding(.horizontal, 12).frame(height: 42)
                .contentShape(Rectangle()).modifier(HabitFieldBorder(focused: showing))
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(selection.formatted(date: .numeric, time: .omitted))
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                HabitDateCalendar(selection:$selection,maximum:maximum,english:english) { showing = false }
            }
    }
}

private struct HabitDateCalendar: View {
    @Environment(\.habitAppearance) private var appearance
    @Binding var selection: Date
    let maximum: Date?
    let english: Bool
    let close: () -> Void
    @State private var month: Date
    init(selection:Binding<Date>,maximum:Date?,english:Bool,close:@escaping ()->Void) {
        _selection = selection; self.maximum = maximum; self.english = english; self.close = close
        _month = State(initialValue:selection.wrappedValue)
    }
    var calendar: Calendar { var c = Calendar.current; c.firstWeekday = 2; return c }
    var start: Date { calendar.dateInterval(of:.month,for:month)!.start }
    var offset: Int { (calendar.component(.weekday,from:start)+5)%7 }
    var count: Int { ((offset+calendar.range(of:.day,in:.month,for:month)!.count+6)/7)*7 }
    func choose(_ date:Date) { selection = date; close() }
    var body: some View {
        VStack(spacing:14) {
            HStack {
                Text(month.formatted(.dateTime.year().month(.wide).locale(Locale(identifier:english ? "en_US":"zh_CN")))).font(ZBoxTextStyle.headline.swiftUIFont)
                Spacer()
                Button { month = calendar.date(byAdding:.month,value:-1,to:month)! } label: { LineIcon(name:"left").frame(width:28,height:28) }.buttonStyle(.plain).accessibilityLabel(english ? "Previous month":"上个月")
                Button { month = calendar.date(byAdding:.month,value:1,to:month)! } label: { LineIcon(name:"right").frame(width:28,height:28) }.buttonStyle(.plain).accessibilityLabel(english ? "Next month":"下个月")
            }
            LazyVGrid(columns:Array(repeating:GridItem(.fixed(32),spacing:4),count:7),spacing:5) {
                ForEach(-7..<0,id:\.self) { index in Text((english ? ["M","T","W","T","F","S","S"]:["一","二","三","四","五","六","日"])[index+7]).font(ZBoxTextStyle.caption.swiftUIFont).foregroundStyle(ink(Style.muted,appearance:appearance)).frame(height:22) }
                ForEach(0..<count,id:\.self) { index in
                    let date = calendar.date(byAdding:.day,value:index-offset,to:start)!, selected = calendar.isDate(date,inSameDayAs:selection)
                    let disabled = maximum.map { calendar.startOfDay(for:date) > calendar.startOfDay(for:$0) } ?? false
                    Button { choose(date) } label: {
                        Text(String(calendar.component(.day,from:date))).font(selected ? ZBoxTextStyle.control.swiftUIFont : ZBoxTextStyle.body.swiftUIFont).frame(width:32,height:32)
                            .foregroundStyle(selected ? ink(Style.primaryInk,appearance:appearance):ink(calendar.isDate(date,equalTo:month,toGranularity:.month) ? Style.ink:Style.muted,appearance:appearance))
                            .background(selected ? ink(Style.accent,appearance:appearance):.clear).clipShape(RoundedRectangle(cornerRadius:7))
                    }.buttonStyle(.plain).disabled(disabled).opacity(disabled ? 0.3:1).accessibilityLabel(date.formatted(.dateTime.year().month().day().locale(Locale(identifier:english ? "en_US":"zh_CN"))))
                }
            }
            Divider()
            Button(english ? "Today":"回到今天") { choose(min(Date(),maximum ?? Date())) }.buttonStyle(.plain).font(ZBoxTextStyle.control.swiftUIFont).foregroundStyle(ink(Style.accent,appearance:appearance)).frame(maxWidth:.infinity,alignment:.leading)
        }.padding(16).frame(width:280).foregroundStyle(ink(Style.ink,appearance:appearance)).background(ink(Style.surface,appearance:appearance)).onExitCommand { close() }
    }
}
