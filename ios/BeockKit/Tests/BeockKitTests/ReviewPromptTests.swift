import Foundation
import Testing
@testable import BeockKit

struct ReviewPromptTests {
    func words(_ s: String) -> Int { s.split(separator: " ").count }

    @Test func sanitizeEnforcesLimitsAndStripsDashes() {
        let long = WeeklyReviewContent(
            headline: "A really strong week of training for you overall.",
            summary: "You trained four times — up from three — and pressed more. Keep it up next week, it is going well.",
            wins: ["Chest press up 10 lb — best yet.", "Two", "Three", "Four", "  "],
            changes: [
                .init(exercise: "Chest press", action: "205 → 210 lb.", reason: "Hit all reps 2 weeks running — time to add weight now please."),
                .init(exercise: "", action: "Add Thursday", reason: "Legs done once in 3 weeks"),
                .init(exercise: "Row", action: "Add 1 set", reason: "Back at 6 sets vs 12 chest"),
                .init(exercise: "Curl", action: "Hold 30 lb", reason: "Reps 8–10 range"),
                .init(exercise: "Empty", action: "", reason: "dropped"),
            ]
        )
        let clean = long.sanitized()

        #expect(words(clean.headline) <= 6)
        #expect(!clean.headline.hasSuffix("."))
        #expect(words(clean.summary) <= 20)
        #expect(clean.summary == "You trained four times, up from three, and pressed more.")
        // The review is one suggestion for next week: no wins, a single change.
        #expect(clean.wins.isEmpty)
        #expect(clean.changes.count == 1)
        #expect(clean.changes[0].action == "205 → 210 lb")
        #expect(words(clean.changes[0].reason) <= 12)

        let all = [clean.headline, clean.summary] + clean.wins + clean.changes.flatMap { [$0.exercise, $0.action, $0.reason] }
        #expect(!all.contains { $0.contains("—") || $0.contains("–") })
    }

    @Test func numericRangesKeepAHyphen() {
        #expect(ReviewText.clean("Reps 8–12 on press", maxWords: 10, sentence: false) == "Reps 8-12 on press")
        #expect(ReviewText.clean("Slept 7 hr—up 30 min", maxWords: 10, sentence: true) == "Slept 7 hr, up 30 min.")
    }

    @Test func decodesNewFormat() throws {
        let json = """
        {"headline":"Four Sessions, Push Up 5%","summary":"Four of five days done, one more than last week.",
         "wins":["Chest press up 10 lb"],
         "changes":[{"exercise":"Chest press","action":"205 → 210 lb","reason":"Hit all reps 2 weeks running"}]}
        """
        let content = try #require(WeeklyReviewContent.decodeCached(Data(json.utf8)))
        #expect(content.changes.first?.action == "205 → 210 lb")
        let roundTrip = try JSONDecoder().decode(WeeklyReviewContent.self, from: JSONEncoder().encode(content))
        #expect(roundTrip == content)
    }

    @Test func oldCachedFormatDoesNotCrashAndIsDropped() throws {
        let json = """
        {"headline":"Solid week","summary":"Long paragraph — with dashes.","wins":[],
         "suggestions":[{"title":"Add a leg day","detail":"Lots of words","kind":"add_workout"}]}
        """
        let data = Data(json.utf8)
        let decoded = try JSONDecoder().decode(WeeklyReviewContent.self, from: data)
        #expect(decoded.changes.isEmpty)
        #expect(WeeklyReviewContent.decodeCached(data) == nil)
        #expect(WeeklyReviewContent.decodeCached(Data("garbage".utf8)) == nil)
    }

    @Test func schemaAvoidsConstraintsTheAPIRejects() throws {
        let data = try JSONSerialization.data(withJSONObject: ReviewDraft.jsonSchema)
        let text = String(decoding: data, as: UTF8.self)
        for keyword in ["maxItems", "maxLength", "minLength", "minimum", "maximum", "oneOf"] {
            #expect(!text.contains("\"\(keyword)\""), "\(keyword) is not supported by structured outputs")
        }
        let required = try #require(ReviewDraft.jsonSchema["required"] as? [String])
        #expect(Set(required) == ["headline", "summary", "suggestion"])
    }

    @Test func promptsHaveNoDashesAndListReadyWeights() {
        #expect(!ReviewPrompt.system.contains("—") && !ReviewPrompt.system.contains("–"))
        #expect(!PulsePrompt.system.contains("—") && !PulsePrompt.system.contains("–"))
        #expect(!ReviewPrompt.compactSystem.contains("—") && !ReviewPrompt.compactSystem.contains("–"))

        let day = DayInfo(id: UUID(), name: "Push", order: 1)
        let press = SlotInfo(id: UUID(), dayID: day.id, dayName: "Push", exerciseName: "Chest press",
                             muscle: .chest, order: 1, sets: 3, repMin: 8, repMax: 10)
        let now = Date.now
        let session = SessionInfo(id: UUID(), dayID: day.id, startedAt: now.addingTimeInterval(-86400), sets: (1...3).map {
            SetInfo(slotID: press.id, setNumber: $0, weight: 205, reps: 10, completedAt: now)
        })
        let snapshot = TrainingSnapshot(days: [day], slots: [press], sessions: [session])
        let message = ReviewPrompt.userMessage(snapshot: snapshot, health: [:], now: now)

        #expect(message.contains("Chest press (Push): 205 → 210 lb"))
        #expect(!message.contains("—") && !message.contains("–"))
    }
}
