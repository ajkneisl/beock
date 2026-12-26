import BeockKit
import Charts
import SwiftUI

// Building blocks: cards with a tinted category header, progress bars and sparklines.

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
            .cardBackground()
    }
}

/// Category label: small tinted title with a chevron ("Heart >").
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

/// Flat progress bar. Progress above 1 keeps the bar full.
struct ProgressBar: View {
    var progress: Double
    var tint: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle().fill(tint.opacity(0.18))
                Rectangle().fill(tint).frame(width: proxy.size.width * max(0, min(progress, 1)))
            }
        }
        .frame(height: 8)
        .clipShape(.rect(cornerRadius: 3, style: .continuous))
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
        case .bodyMass: Theme.violet
        case .restingHeartRate: Theme.rose
        case .heartRateVariability: Theme.rose
        case .steps: Theme.timer
        case .activeEnergy: Theme.caution
        case .vo2Max: Theme.positive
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
        case .push: Theme.timer
        case .pull: Theme.accent
        case .legs: Theme.positive
        case .core: Theme.violet
        }
    }
}

extension DayStatus {
    var tint: Color {
        switch self {
        case .done: Theme.positive
        case .skipped: Theme.rose
        case .behind: Theme.timer
        case .upcoming: .secondary
        }
    }

    var symbol: String {
        switch self {
        case .done: "checkmark.circle.fill"
        case .skipped: "xmark.circle.fill"
        case .behind: "exclamationmark.circle"
        case .upcoming: "circle.dashed"
        }
    }

    var label: String {
        switch self {
        case .done: "Done"
        case .skipped: "Missed"
        case .behind: "Behind"
        case .upcoming: "To Do"
        }
    }
}

extension Double {
    /// 205 -> "205", 12.5 -> "12.5"
    var weightString: String {
        formatted(.number.precision(.fractionLength(0...1)))
    }
}
