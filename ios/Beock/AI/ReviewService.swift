import BeockKit
import Foundation
import SwiftData

/// Generates and caches the AI review (the latest one is kept) with the provider chosen in Settings.
@Observable
final class ReviewService {
    private(set) var current: WeeklyReviewContent?
    private(set) var generatedAt: Date?
    private(set) var provider: String?
    private(set) var isGenerating = false
    var lastError: String?

    /// Bumped when what a review is written from changes, so older cached ones are dropped.
    /// 2: attendance counts only from the week the account was created.
    /// 3: the suggestion carries the change its button makes.
    /// 4: a day that passed this week is behind, not skipped.
    /// 5: the review can leave the plan as it is.
    private static let reviewVersion = 5
    private static let reviewVersionKey = "review.version"

    /// Loads the latest review. Old long-form reviews are ignored so the screen offers a new one.
    func loadCached(context: ModelContext) {
        if UserDefaults.standard.integer(forKey: Self.reviewVersionKey) < Self.reviewVersion {
            for old in (try? context.fetch(FetchDescriptor<WeeklyReview>())) ?? [] { context.delete(old) }
            try? context.save()
            UserDefaults.standard.set(Self.reviewVersion, forKey: Self.reviewVersionKey)
        }
        var latest = FetchDescriptor<WeeklyReview>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        latest.fetchLimit = 1
        guard let cached = try? context.fetch(latest).first,
              let content = WeeklyReviewContent.decodeCached(cached.json)
        else {
            current = nil
            generatedAt = nil
            provider = nil
            return
        }
        current = content
        generatedAt = cached.createdAt
        provider = cached.provider
    }

    func generate(context: ModelContext, health: HealthSeries, settings: AppSettings) async {
        guard !isGenerating else { return }
        isGenerating = true
        lastError = nil
        defer { isGenerating = false }

        do {
            let snapshot = try TrainingSnapshot(context: context, countingSince: AuthService.countingSince)
            let draft: ReviewDraft
            switch settings.aiProvider {
            case .claude:
                let user = ReviewPrompt.userMessage(snapshot: snapshot, health: health, previous: previous(in: context))
                draft = try await ClaudeReviewProvider(apiKey: settings.claudeAPIKey, model: settings.claudeModel)
                    .review(system: ReviewPrompt.system, user: user)
            case .apple:
                draft = try await AppleReviewProvider().review(snapshot: snapshot)
            }
            let content = try draft.resolved(in: context)

            // Only the latest review is kept.
            for old in (try? context.fetch(FetchDescriptor<WeeklyReview>())) ?? [] { context.delete(old) }
            context.insert(WeeklyReview(weekStart: Calendar.beock.weekStart(for: .now), provider: settings.aiProvider.rawValue,
                                        json: try JSONEncoder().encode(content)))
            try context.save()

            current = content
            generatedAt = .now
            provider = settings.aiProvider.rawValue
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// The last review's suggestion and whether it was done, so the next one builds on it.
    private func previous(in context: ModelContext) -> String? {
        guard let current, let generatedAt else { return nil }
        let isApplied = current.changes.first?.planChange?.isApplied(in: context, since: generatedAt) ?? false
        return ReviewPrompt.describe(current, from: generatedAt, isApplied: isApplied)
    }

    /// True when there is no review yet, or a workout finished after it was written.
    func isStale(latestWorkout: Date?) -> Bool {
        guard current != nil, let generatedAt else { return true }
        guard let latestWorkout else { return false }
        return latestWorkout > generatedAt
    }
}
