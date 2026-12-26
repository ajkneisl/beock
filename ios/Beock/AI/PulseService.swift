import BeockKit
import Foundation

/// Has Claude write the line under the Summary title when training has changed, and keeps it until it
/// changes again. Without Claude, or until it answers, Summary shows `TrainingPulse.line`.
@Observable
final class PulseService {
    private struct Written: Codable {
        var key: String
        var line: String
    }

    private var written: Written?

    private static let writtenKey = "pulse.written"
    private static let recentKey = "pulse.recent"
    private static let recentCount = 5

    init() {
        written = UserDefaults.standard.data(forKey: Self.writtenKey)
            .flatMap { try? JSONDecoder().decode(Written.self, from: $0) }
    }

    /// What a line is written from. The facts name the day, so there's a new one every day.
    static func key(_ pulse: TrainingPulse, title: String) -> String {
        ([title] + pulse.facts).joined(separator: "\n")
    }

    /// Claude's line for this moment, if there is one.
    func line(for pulse: TrainingPulse, title: String) -> String? {
        written?.key == Self.key(pulse, title: title) ? written?.line : nil
    }

    func refresh(_ pulse: TrainingPulse, title: String, settings: AppSettings) async {
        guard settings.aiProvider == .claude, !settings.claudeAPIKey.isEmpty, pulse.hasTraining,
              line(for: pulse, title: title) == nil else { return }
        // Sync and edits change the data in bursts: write once, when it settles.
        try? await Task.sleep(for: .seconds(2))
        guard !Task.isCancelled else { return }

        let recent = UserDefaults.standard.stringArray(forKey: Self.recentKey) ?? []
        let provider = ClaudeReviewProvider(apiKey: settings.claudeAPIKey, model: settings.claudeModel)
        // Offline or an error: the built-in line stays, and the next visit tries again.
        guard let text = try? await provider.line(
            system: PulsePrompt.system, user: PulsePrompt.userMessage(pulse: pulse, title: title, recent: recent)
        ), !Task.isCancelled else { return }

        // A line that gets the facts wrong is dropped for the built-in one, not asked for again.
        let line = PulsePrompt.accept(text, pulse: pulse) ?? pulse.line
        let written = Written(key: Self.key(pulse, title: title), line: line)
        self.written = written
        UserDefaults.standard.set(try? JSONEncoder().encode(written), forKey: Self.writtenKey)
        UserDefaults.standard.set(Array((recent + [line]).suffix(Self.recentCount)), forKey: Self.recentKey)
    }

    /// For when the account changes.
    static func clearCache() {
        UserDefaults.standard.removeObject(forKey: writtenKey)
        UserDefaults.standard.removeObject(forKey: recentKey)
    }
}
