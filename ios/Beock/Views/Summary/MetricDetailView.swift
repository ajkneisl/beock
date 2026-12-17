import BeockKit
import Charts
import SwiftUI

struct MetricDetailView: View {
    @Environment(HealthService.self) private var health
    var metric: HealthMetric
    @State private var range = 30

    private var points: [(Date, Double)] {
        let cutoff = Calendar.beock.date(byAdding: .day, value: -range, to: .now) ?? .distantPast
        return (health.series[metric] ?? [:])
            .compactMap { key, value in DayKey.date(key).map { ($0, value) } }
            .filter { $0.0 >= cutoff }
            .sorted { $0.0 < $1.0 }
    }

    var body: some View {
        let data = points
        let values = data.map(\.1)
        List {
            Section {
                Picker("Range", selection: $range) {
                    Text("W").tag(7)
                    Text("M").tag(30)
                    Text("3M").tag(90)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)

                if !values.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(metric.isCumulative ? "DAILY AVERAGE" : "AVERAGE")
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(metric.format(values.reduce(0, +) / Double(values.count)))
                                .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                            Text(metric.unit).foregroundStyle(.secondary)
                        }
                    }
                }

                Chart(data, id: \.0) { point in
                    if metric.isCumulative {
                        BarMark(x: .value("Day", point.0, unit: .day), y: .value(metric.label, point.1))
                            .foregroundStyle(metric.tint)
                    } else {
                        LineMark(x: .value("Day", point.0, unit: .day), y: .value(metric.label, point.1))
                            .foregroundStyle(metric.tint)
                        PointMark(x: .value("Day", point.0, unit: .day), y: .value(metric.label, point.1))
                            .foregroundStyle(metric.tint)
                            .symbolSize(18)
                    }
                }
                .chartYScale(domain: .automatic(includesZero: metric.isCumulative))
                .frame(height: 240)
            }

            if let min = values.min(), let max = values.max() {
                Section("Range") {
                    LabeledContent("Lowest", value: "\(metric.format(min)) \(metric.unit)")
                    LabeledContent("Highest", value: "\(metric.format(max)) \(metric.unit)")
                    LabeledContent("Days with data", value: "\(values.count)")
                }
            }
        }
        .navigationTitle(metric.label)
        .navigationBarTitleDisplayMode(.inline)
    }
}
