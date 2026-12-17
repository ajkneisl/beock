import BeockKit
import Charts
import SwiftUI

// Health-app style building blocks: rounded cards with a tinted category header.

struct CardHeader: View {
    var title: String
    var systemImage: String
    var tint: Color
    var trailing: String?

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
            Text(title)
            Spacer()
            if let trailing {
                Text(trailing)
                    .foregroundStyle(.secondary)
                    .font(.footnote)
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(tint)
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: Theme.cardRadius, style: .continuous))
    }
}

/// Health-style category label: small tinted title with a chevron ("Heart >").
struct CardLabel: View {
    var title: String
    var systemImage: String?
    var tint: Color
    var trailing: String?
    var chevron = true

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage).imageScale(.small) }
            Text(title)
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .imageScale(.small)
            }
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(tint)
    }
}

/// Grid cell: gray label, white value with a small unit, optional gray detail ("Avg: 8,468").
struct StatCell: View {
    var title: String
    var value: String
    var unit: String = ""
    var detail: String?
    var valueTint: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                if !unit.isEmpty {
                    Text(unit.uppercased())
                        .font(.system(.caption, design: .rounded).weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(valueTint)
            if let detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Activity-style progress ring. Progress above 1 keeps the ring full.
struct ProgressRing: View {
    var progress: Double
    var tint: Color
    var lineWidth: CGFloat = 12

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.22), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(progress, 1)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(lineWidth / 2)
    }
}

/// Up to three concentric rings, outermost first.
struct RingStack: View {
    var rings: [(progress: Double, tint: Color)]
    var lineWidth: CGFloat = 13
    var gap: CGFloat = 2

    var body: some View {
        ZStack {
            ForEach(Array(rings.enumerated()), id: \.offset) { index, ring in
                ProgressRing(progress: ring.progress, tint: ring.tint, lineWidth: lineWidth)
                    .padding(CGFloat(index) * (lineWidth + gap))
            }
        }
    }
}

struct SectionTitle: View {
    var text: String
    var body: some View {
        Text(text)
            .font(.title3.weight(.bold))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
    }
}

struct Sparkline: View {
    var points: [(Date, Double)]
    var tint: Color

    var body: some View {
        Chart(points, id: \.0) { point in
            LineMark(x: .value("Day", point.0), y: .value("Value", point.1))
                .interpolationMethod(.catmullRom)
                .foregroundStyle(tint)
            AreaMark(x: .value("Day", point.0), y: .value("Value", point.1))
                .interpolationMethod(.catmullRom)
                .foregroundStyle(LinearGradient(colors: [tint.opacity(0.25), tint.opacity(0)], startPoint: .top, endPoint: .bottom))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: .automatic(includesZero: false))
    }
}

extension HealthMetric {
    var tint: Color {
        switch self {
        case .bodyMass: .purple
        case .restingHeartRate: .red
        case .heartRateVariability: .pink
        case .steps: .orange
        case .activeEnergy: Color(red: 1, green: 0.36, blue: 0.22)
        case .vo2Max: .mint
        }
    }

    func format(_ value: Double) -> String {
        switch self {
        case .steps, .activeEnergy: value.formatted(.number.precision(.fractionLength(0)))
        case .bodyMass, .vo2Max: value.formatted(.number.precision(.fractionLength(1)))
        default: value.formatted(.number.precision(.fractionLength(0)))
        }
    }
}

extension MovementCategory {
    var tint: Color {
        switch self {
        case .push: .orange
        case .pull: .blue
        case .legs: .green
        case .core: .purple
        }
    }
}

extension DayStatus {
    var tint: Color {
        switch self {
        case .done: .green
        case .skipped: .red
        case .upcoming: .secondary
        }
    }

    var symbol: String {
        switch self {
        case .done: "checkmark.circle.fill"
        case .skipped: "xmark.circle.fill"
        case .upcoming: "circle.dashed"
        }
    }
}

extension Double {
    /// 205 -> "205", 12.5 -> "12.5"
    var weightString: String {
        formatted(.number.precision(.fractionLength(0...1)))
    }
}

/// Parses "yyyy-MM-dd" health keys.
enum DayKey {
    static func date(_ key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.beock.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}
