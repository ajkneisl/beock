import BeockKit
import Foundation

/// Calls the Claude Messages API directly from the device with the user's own API key.
/// Swift has no official Anthropic SDK, so this uses raw HTTP.
struct ClaudeReviewProvider {
    var apiKey: String
    var model: String

    enum ClaudeError: LocalizedError {
        case missingKey, http(Int, String), refusal(String?), noContent, truncated

        var errorDescription: String? {
            switch self {
            case .missingKey: "Add your Claude API key in Settings."
            case let .http(code, body):
                if let data = body.data(using: .utf8),
                   let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let message = (object["error"] as? [String: Any])?["message"] as? String {
                    "Claude error \(code): \(message)"
                } else {
                    "Claude error \(code)."
                }
            case let .refusal(explanation): "Claude declined to write this review.\(explanation.map { " \($0)" } ?? "")"
            case .noContent: "Claude returned no review."
            case .truncated: "Claude ran out of room. Try again."
            }
        }
    }

    func review(system: String, user: String) async throws -> WeeklyReviewContent {
        guard !apiKey.isEmpty else { throw ClaudeError.missingKey }

        let body: [String: Any] = [
            "model": model,
            // Thinking counts toward max_tokens; the review itself is ~200 tokens.
            "max_tokens": 4096,
            "system": system,
            "messages": [["role": "user", "content": user]],
            "thinking": ["type": "adaptive"],
            "output_config": [
                "effort": "low",
                "format": ["type": "json_schema", "schema": WeeklyReviewContent.jsonSchema],
            ],
            // On a safety decline, the API retries on a fallback model inside the same call.
            "fallbacks": "default",
        ]

        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw ClaudeError.http(status, String(decoding: data, as: UTF8.self))
        }

        let message = try JSONDecoder().decode(MessageResponse.self, from: data)
        if message.stopReason == "refusal" {
            throw ClaudeError.refusal(message.stopDetails?.explanation)
        }
        if message.stopReason == "max_tokens" { throw ClaudeError.truncated }
        guard let text = message.content.first(where: { $0.type == "text" })?.text else {
            throw ClaudeError.noContent
        }
        return try JSONDecoder().decode(WeeklyReviewContent.self, from: Data(text.utf8))
    }

    private struct MessageResponse: Decodable {
        struct Block: Decodable {
            var type: String
            var text: String?
        }

        struct StopDetails: Decodable {
            var explanation: String?
        }

        var content: [Block]
        var stopReason: String?
        var stopDetails: StopDetails?

        enum CodingKeys: String, CodingKey {
            case content
            case stopReason = "stop_reason"
            case stopDetails = "stop_details"
        }
    }
}
