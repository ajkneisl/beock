import BeockKit
import Foundation
import FoundationModels

/// On-device review with Apple's Foundation Models: free and private, but too small to judge a
/// training log. `ReviewPrompt.suggestion` decides what to change; the model words the rest.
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

    func review(snapshot: TrainingSnapshot) async throws -> ReviewDraft {
        if let reason = Self.availabilityDescription { throw AppleError.unavailable(reason) }
        let message = ReviewPrompt.compactMessage(snapshot: snapshot)
        let session = LanguageModelSession(instructions: ReviewPrompt.compactSystem)
        let review = try await session.respond(to: message, generating: GeneratedReview.self).content
        return ReviewPrompt.checked(
            ReviewDraft(headline: review.headline, summary: review.summary, suggestion: ReviewPrompt.suggestion(snapshot)),
            against: message, snapshot: snapshot
        )
    }
}

@Generable
struct GeneratedReview {
    @Guide(description: "6 words max, no period")
    var headline: String
    @Guide(description: "One sentence, 20 words max")
    var summary: String
}
