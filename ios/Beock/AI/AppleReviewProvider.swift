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

    func review(system: String, user: String) async throws -> ReviewDraft {
        if let reason = Self.availabilityDescription { throw AppleError.unavailable(reason) }
        let session = LanguageModelSession(instructions: system)
        let response = try await session.respond(to: user, generating: GeneratedReview.self)
        let review = response.content
        let suggestion = review.suggestion
        return ReviewDraft(
            headline: review.headline,
            summary: review.summary,
            suggestion: .init(
                kind: suggestion.kind.kind, exercise: suggestion.exercise, day: suggestion.day,
                value: suggestion.value, valueMax: suggestion.valueMax, weekday: suggestion.weekday,
                reason: suggestion.reason
            )
        )
    }
}

@Generable
struct GeneratedReview {
    @Guide(description: "6 words max, Title Case, no period")
    var headline: String
    @Guide(description: "One sentence, 20 words max, on how training is going lately")
    var summary: String
    @Guide(description: "The single most useful change for next week")
    var suggestion: GeneratedSuggestion
}

@Generable
enum GeneratedKind {
    case weight, sets, reps, schedule, start

    var kind: ReviewDraft.Kind {
        switch self {
        case .weight: .weight
        case .sets: .sets
        case .reps: .reps
        case .schedule: .schedule
        case .start: .start
        }
    }
}

@Generable
struct GeneratedSuggestion {
    @Guide(description: "What to change")
    var kind: GeneratedKind
    @Guide(description: "Exact exercise name for weight, sets and reps, else empty")
    var exercise: String
    @Guide(description: "Exact plan day name")
    var day: String
    @Guide(description: "weight: new lb. sets: new set count. reps: new bottom of the range. Else 0")
    var value: Double
    @Guide(description: "reps: new top of the range. Else 0")
    var valueMax: Double
    @Guide(description: "schedule: the new weekday, like Thursday. Else empty")
    var weekday: String
    @Guide(description: "12 words max, with a number, like \"Hit all reps 2 weeks running\"")
    var reason: String
}
