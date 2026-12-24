import Foundation

public enum SSEDeltaEvent: Sendable, Equatable {
    case token(String)
    case done
    case error(String)
    case ignore
}

/// Pure, allocation-light SSE data-line parser supporting OpenAI-compatible, Anthropic Claude, and Google Gemini streams.
public enum SSEParser {
    public static func parseLine(_ rawLine: String, kind: ProviderKind) -> SSEDeltaEvent {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else { return .ignore }
        let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
        if payload.isEmpty { return .ignore }
        if payload == "[DONE]" { return .done }

        guard let data = payload.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .ignore
        }

        // Check for inline error objects across providers
        if let errObj = obj["error"] as? [String: Any],
           let msg = errObj["message"] as? String, !msg.isEmpty {
            return .error(msg)
        }

        switch kind {
        case .openAICompatible:
            if let choices = obj["choices"] as? [[String: Any]], let first = choices.first {
                if let delta = first["delta"] as? [String: Any],
                   let content = delta["content"] as? String, !content.isEmpty {
                    return .token(content)
                }
                if let message = first["message"] as? [String: Any],
                   let content = message["content"] as? String, !content.isEmpty {
                    return .token(content)
                }
                if let finish = first["finish_reason"] as? String, !finish.isEmpty && finish != "null" {
                    return .done
                }
            }
            return .ignore

        case .anthropic:
            let eventType = (obj["type"] as? String) ?? ""
            if eventType == "message_stop" { return .done }
            if eventType == "content_block_delta",
               let delta = obj["delta"] as? [String: Any],
               let text = delta["text"] as? String, !text.isEmpty {
                return .token(text)
            }
            return .ignore

        case .gemini:
            if let candidates = obj["candidates"] as? [[String: Any]],
               let first = candidates.first,
               let content = first["content"] as? [String: Any],
               let parts = content["parts"] as? [[String: Any]] {
                var joined = ""
                for part in parts {
                    // Skip thinking/thought parts if Gemini 2.5 emits thought summaries
                    if (part["thought"] as? Bool) == true { continue }
                    if let t = part["text"] as? String {
                        joined += t
                    }
                }
                if !joined.isEmpty { return .token(joined) }
            }
            return .ignore

        case .cliScript, .googleFree:
            return .ignore
        }
    }

    public static func extractErrorMessage(from data: Data, statusCode: Int) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = obj["error"] as? [String: Any], let msg = err["message"] as? String, !msg.isEmpty {
                return "HTTP \(statusCode): \(msg)"
            }
            if let err = obj["error"] as? String, !err.isEmpty {
                return "HTTP \(statusCode): \(err)"
            }
            if let msg = obj["message"] as? String, !msg.isEmpty {
                return "HTTP \(statusCode): \(msg)"
            }
        }
        if let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return "HTTP \(statusCode): \(String(raw.prefix(240)))"
        }
        return "HTTP \(statusCode)"
    }
}
