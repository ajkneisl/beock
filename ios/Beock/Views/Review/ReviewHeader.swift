import BeockKit
import SwiftData
import SwiftUI

/// The review on Summary, cut to one suggestion for next week: the exercise, the change, why,
/// and a button that makes it, or why the plan should stay as it is. Tap for the full review. Before any review exists, a Generate button.
struct ReviewSuggestion: View {
    @Environment(\.modelContext) private var context
    @Environment(ReviewService.self) private var reviews

    @Query(sort: \WorkoutSession.startedAt, order: .reverse) private var sessions: [WorkoutSession]

    private var latestWorkout: Date? {
        sessions.first { !$0.isActive }.map { $0.endedAt ?? $0.startedAt }
    }

    var body: some View {
        let review = reviews.current
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if review != nil {
                    NavigationLink { ReviewDetailView() } label: { label(chevron: true) }
                        .buttonStyle(.plain)
                } else {
                    label(chevron: false)
                }
                Spacer(minLength: 8)
                if review != nil, reviews.isStale(latestWorkout: latestWorkout) || reviews.isGenerating {
                    ReviewRefreshButton(compact: true)
                }
            }

            if let review {
                if let change = review.changes.first {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            if !change.exercise.isEmpty {
                                Text(change.exercise)
                                    .font(.title3.bold())
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                            }
                            Text(change.action)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(Theme.accent)
                                .lineLimit(1)
                        }
                        if !change.reason.isEmpty {
                            Text(change.reason)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    ReviewActionButton(change: change)
                } else if let keep = review.keep {
                    KeepRow(reason: keep)
                } else {
                    Text(review.summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("What to change next week, if anything.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                ReviewRefreshButton(compact: false)
            }
            ReviewErrorLine()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .themeCard()
        .task {
            if reviews.current == nil, !reviews.isGenerating { reviews.loadCached(context: context) }
        }
    }

    /// "✦ Next Week · 2 hours ago ›"
    private func label(chevron: Bool) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "sparkles")
                Text("Next Week")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.violet)
            if let generatedAt = reviews.generatedAt {
                Text(generatedAt.formatted(.relative(presentation: .named)))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Detail

struct ReviewDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(HealthService.self) private var health
    @Environment(ReviewService.self) private var reviews

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let review = reviews.current {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(review.headline)
                            .font(.largeTitle.bold())
                        Text(review.summary)
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 4)
                    .padding(.bottom, 4)

                    if !review.changes.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Next Week")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.violet)
                            ForEach(review.changes) { change in
                                VStack(alignment: .leading, spacing: 3) {
                                    ChangeRow(change: change, large: true)
                                    if !change.reason.isEmpty {
                                        Text(change.reason)
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                    }
                                    ReviewActionButton(change: change)
                                        .padding(.top, 8)
                                }
                                if change.id != review.changes.last?.id {
                                    Divider().overlay(Color.white.opacity(0.08))
                                }
                            }
                        }
                        .themeCard()
                    }

                    if review.changes.isEmpty, let keep = review.keep {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Next Week")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.violet)
                            KeepRow(reason: keep)
                        }
                        .themeCard()
                    }

                    if !review.wins.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Wins")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.positive)
                            ForEach(review.wins, id: \.self) { WinRow(text: $0, font: .subheadline) }
                        }
                        .themeCard()
                    }

                    sourcesCard
                } else {
                    Text("No review yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                ReviewErrorLine()
                ReviewRefreshButton(compact: false)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .background(Theme.canvas)
        .navigationTitle("Review")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// How much training the review covers, and who wrote it when.
    private var sourcesCard: some View {
        let isApple = reviews.provider == AIProvider.apple.rawValue
        let snapshot = try? TrainingSnapshot(context: context, countingSince: AuthService.countingSince)
        let sources = snapshot.map { ReviewSources(snapshot: $0, health: health.series, compact: isApple) }
        return VStack(alignment: .leading, spacing: 4) {
            Text("Based On")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(sources?.lines ?? [], id: \.self) { Text($0).font(.subheadline) }
            if let writer {
                Text(writer)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .themeCard()
    }

    /// "Claude, 2 hours ago"
    private var writer: String? {
        guard let generatedAt = reviews.generatedAt else { return nil }
        let when = generatedAt.formatted(.relative(presentation: .named))
        switch reviews.provider {
        case "claude": return "Claude, \(when)"
        case "apple": return "Apple Intelligence, \(when)"
        default: return when
        }
    }
}

// MARK: - Pieces

/// Makes the suggested change: "Set to 210 lb", "Move to Thursday", "Start Legs". Shows a checkmark
/// once the plan has it, and nothing when the exercise or day has left the plan.
private struct ReviewActionButton: View {
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Environment(CalendarService.self) private var calendar
    @Environment(PhoneWatchBridge.self) private var watch
    @Environment(ReviewService.self) private var reviews
    @Query(filter: #Predicate<WorkoutSession> { $0.endedAt == nil }) private var activeSessions: [WorkoutSession]

    var change: WeeklyReviewContent.Change

    var body: some View {
        if let planChange = change.planChange, planChange.isAvailable(in: context) {
            if planChange.isApplied(in: context, since: reviews.generatedAt ?? .distantPast) {
                Label("Done", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                Button { perform(planChange) } label: {
                    Text(title(planChange))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Theme.accent, in: Theme.smallShape)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func title(_ planChange: PlanChange) -> String {
        switch planChange {
        case let .weight(_, _, to): "Set to \(to.weightString) lb"
        case let .sets(_, to): "Set to \(to) set\(to == 1 ? "" : "s")"
        case let .reps(_, min, max): "Set to \(min == max ? "\(min)" : "\(min)-\(max)") reps"
        case let .schedule(_, weekday): "Move to \(Calendar.current.weekdaySymbols[weekday - 1])"
        case .start: activeSessions.isEmpty ? "Start \(change.exercise)" : "Resume Workout"
        }
    }

    private func perform(_ planChange: PlanChange) {
        if case let .start(dayID) = planChange {
            if let day = context.planDay(dayID) { appState.start(day: day, context: context) }
            return
        }
        guard planChange.apply(in: context) else { return }
        // Move the day's calendar event too, if it has one.
        if case let .schedule(dayID, _) = planChange, let day = context.planDay(dayID), day.calendarEventID != nil {
            calendar.apply(days: [day])
        }
        try? context.save()
        watch.sendPlan(context: context)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

/// "Keep the Plan", and why nothing needs changing.
private struct KeepRow: View {
    var reason: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Keep the Plan")
                .font(.title3.bold())
            Text(reason)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

/// "Chest press        205 → 210 lb"
private struct ChangeRow: View {
    var change: WeeklyReviewContent.Change
    var large = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if change.exercise.isEmpty {
                actionText
                Spacer(minLength: 0)
            } else {
                Text(change.exercise)
                    .font(large ? .body.weight(.semibold) : .subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                actionText
            }
        }
    }

    private var actionText: some View {
        Text(change.action)
            .font((large ? Font.body : .subheadline).weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(Theme.accent)
            .lineLimit(1)
    }
}

private struct WinRow: View {
    var text: String
    var font: Font = .footnote

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.positive)
            Text(text)
                .foregroundStyle(.primary)
        }
        .font(font)
    }
}

private struct ReviewErrorLine: View {
    @Environment(ReviewService.self) private var reviews

    var body: some View {
        if let error = reviews.lastError {
            Text(error)
                .font(.footnote)
                .foregroundStyle(.red)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }
}

/// Generates or refreshes the review; a spinner while it runs.
private struct ReviewRefreshButton: View {
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Environment(HealthService.self) private var health
    @Environment(ReviewService.self) private var reviews

    /// Compact is the small circular refresh in the card's corner.
    var compact: Bool

    var body: some View {
        if compact {
            Button(action: generate) {
                Group {
                    if reviews.isGenerating {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.footnote.weight(.bold))
                    }
                }
                .frame(width: 30, height: 30)
                .background(Theme.raised, in: Theme.smallShape)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.violet)
            .disabled(reviews.isGenerating)
            .accessibilityLabel("Refresh Review")
        } else {
            Button(action: generate) {
                HStack(spacing: 6) {
                    if reviews.isGenerating {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: reviews.current == nil ? "sparkles" : "arrow.clockwise")
                    }
                    Text(reviews.current == nil ? "Generate" : "Refresh")
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Theme.raised, in: Theme.smallShape)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.violet)
            .disabled(reviews.isGenerating)
        }
    }

    private func generate() {
        Task { await reviews.generate(context: context, health: health.series, settings: settings) }
    }
}
