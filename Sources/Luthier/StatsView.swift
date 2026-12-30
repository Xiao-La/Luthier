import Charts
import LuthierCore
import SwiftUI

/// Time read and words known.
struct StatsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var days: [ReadingDay] = []
    @State private var speed: Double?
    @State private var narrow = false

    /// The last thirty days, with the empty ones.
    private var month: [ReadingDay] {
        let c = Calendar.current, today = c.startOfDay(for: .now), known = Dictionary(days.map { (c.startOfDay(for: $0.day), $0) }, uniquingKeysWith: { a, _ in a })
        return (0..<30).reversed().map { back in let d = c.date(byAdding: .day, value: -back, to: today)!; return known[d] ?? ReadingDay(day: d) }
    }

    var body: some View {
        let terms = model.store.map { Array($0.terms.values) } ?? [], month = month, streak = Store.streak(days)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .topLeading), count: narrow ? 2 : 4), alignment: .leading, spacing: 20) {
                    figure(time(month.last?.seconds ?? 0), "read today")
                    figure("\(streak)", streak == 1 ? "day in a row" : "days in a row")
                    figure(speed.map { "\(Int($0))" } ?? "–", "words a minute")
                    figure(terms.filter { $0.status == .known }.count.formatted(), "known words")
                }.padding(.bottom, 30)
                Text("Last 30 days").font(.custom("Georgia", size: 19))
                Text("\(time(month.reduce(0) { $0 + $1.seconds })) in all, \(month.reduce(0) { $0 + $1.words }) words").foregroundStyle(theme.muted).font(.system(size: 13)).padding(.top, 3).padding(.bottom, 14)
                Chart(month) { d in
                    BarMark(x: .value("Day", d.day, unit: .day), y: .value("Minutes", d.seconds / 60), width: .ratio(0.62)).foregroundStyle(theme.accent.opacity(0.75)).cornerRadius(3)
                        .accessibilityLabel(d.day.formatted(date: .abbreviated, time: .omitted)).accessibilityValue(time(d.seconds))
                }
                .chartYScale(domain: 0...max(10, (month.map(\.seconds).max() ?? 0) / 60 * 1.1))
                .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in AxisGridLine().foregroundStyle(theme.line); AxisValueLabel { if let m = v.as(Double.self) { Text("\(Int(m)) min").foregroundStyle(theme.muted) } } } }
                .chartXAxis { AxisMarks(values: .stride(by: .day, count: 7)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated).day()).foregroundStyle(theme.muted) } }
                .frame(height: 190).padding(.bottom, 34)
                Text("Words you’re learning").font(.custom("Georgia", size: 19)).padding(.bottom, 12)
                ForEach(Status.learning) { s in
                    let n = terms.filter { $0.status == s }.count, most = Status.learning.map { x in terms.filter { $0.status == x }.count }.max() ?? 0
                    HStack(spacing: 14) {
                        Text(s.name).frame(width: 84, alignment: .leading)
                        GeometryReader { g in Capsule().fill(theme.color(s)).frame(width: n == 0 ? 0 : max(8, g.size.width * Double(n) / Double(max(1, most)))) }.frame(height: 9)
                        Text(n.formatted()).monospacedDigit().foregroundStyle(theme.muted).frame(width: 56, alignment: .trailing)
                    }.font(.system(size: 14)).padding(.vertical, 6).accessibilityElement(children: .combine)
                }
                if let store = model.store, store.termLanguages.count > 1 {
                    Text("Known words by language").font(.custom("Georgia", size: 19)).padding(.top, 34).padding(.bottom, 12)
                    ForEach(store.termLanguages) { l in
                        HStack { Text(l.name); Spacer(); Text(terms.count { $0.status == .known && $0.language == l }.formatted()).monospacedDigit().foregroundStyle(theme.muted) }.font(.system(size: 14)).padding(.vertical, 6)
                    }
                }
            }
            .frame(maxWidth: 820).padding(.horizontal, narrow ? 20 : 36).padding(.vertical, 28).frame(maxWidth: .infinity)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 600 } action: { narrow = $0 }
        .navigationTitle("Activity")
        .onAppear { days = model.store?.readingDays() ?? []; speed = model.store?.readingSpeed() }
    }

    private func figure(_ value: String, _ name: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 3) { Text(value).font(.custom("Georgia", size: 30)); Text(name).font(.system(size: 13)).foregroundStyle(theme.muted) }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func time(_ seconds: Double) -> String { let m = Int(seconds / 60); return m < 60 ? String(localized: "\(m) min") : String(localized: "\(m / 60) h \(m % 60) min") }
}
