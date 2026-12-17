import BeockKit
import Foundation
import FoundationModels

/// On-device review with Apple's Foundation Models: free and private, smaller context window.
struct AppleReviewProvider {
    enum AppleError: LocalizedError {
        case unavailable(String)

        var errorDescription: String? {
            switch self {
            case let .unavailable(reason): "Apple Intelligence isn't available: \(reason)"
            }
        }
    }

    static var availabilityDescription: String? {
        switch SystemLanguageModel.default.availability {
        case .available: nil
        case let .unavailable(reason): String(describing: reason)
        }
    }

    func review(system: String, user: String) async throws -> WeeklyReviewContent {
        if let reason = Self.availabilityDescription { throw AppleError.unavailable(reason) }
        let session = LanguageModelSession(instructions: system)
        let response = try await session.respond(to: user, generating: GeneratedReview.self)
        let review = response.content
        return WeeklyReviewContent(
            headline: review.headline,
            summary: review.summary,
            wins: review.wins,
            changes: review.changes.map { .init(exercise: $0.exercise, action: $0.action, reason: $0.reason) }
        )
    }
}

@Generable
struct GeneratedReview {
    @Guide(description: "6 words max, Title Case, no period")
    var headline: String
    @Guide(description: "One sentence, 20 words max, on how training is going lately")
    var summary: String
    @Guide(description: "Leave empty", .maximumCount(0))
    var wins: [String]
    @Guide(description: "The single most useful change for next week", .count(1))
    var changes: [GeneratedChange]
}

@Generable
struct GeneratedChange {
    @Guide(description: "Exercise or day name, or empty")
    var exercise: String
    @Guide(description: "The change, like \"205 → 210 lb\" or \"Add 1 set\"")
    var action: String
    @Guide(description: "12 words max, with a number, like \"Hit all reps 2 weeks running\"")
    var reason: String
}
