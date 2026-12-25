import Foundation

/// The new-chat / review state of one Copilot screen.
///
/// - Opening Copilot always starts a new chat at `chatStartedAt`.
/// - If the server's history holds anything older than that, the person can
///   review it; from then on questions continue the whole earlier
///   conversation (`since` is left out).
/// - "New chat" starts again from now.
struct CopilotChatState: Equatable, Sendable {
    private(set) var chatStartedAt: Date
    private(set) var reviewing = false
    private(set) var earlier: [CopilotMessage] = []
    private(set) var historyLoaded = false

    init(now: Date = Date()) {
        chatStartedAt = now
    }

    /// Whether to offer "Review previous Copilot conversation".
    var canReview: Bool { !reviewing && !earlier.isEmpty }

    /// The `since` to send with `ask`: the chat's start, or nil while reviewing.
    var since: Date? { reviewing ? nil : chatStartedAt }

    /// Records `GET …/messages`. Messages with no readable time count as earlier.
    mutating func historyArrived(_ messages: [CopilotMessage]) {
        historyLoaded = true
        earlier = messages.filter { message in
            guard let date = message.date else { return true }
            return date < chatStartedAt
        }
    }

    /// "Review" pressed: returns the earlier messages to show.
    mutating func review() -> [CopilotMessage] {
        reviewing = true
        return earlier
    }

    /// "New chat" pressed. The history must be fetched again afterwards.
    mutating func newChat(now: Date = Date()) {
        chatStartedAt = now
        reviewing = false
        earlier = []
        historyLoaded = false
    }
}

enum CopilotText {
    /// Strips trailing "(Sheet made: …)" lines from a history message and
    /// returns the sheet titles they named.
    static func stripSheetLines(_ content: String) -> (text: String, sheetTitles: [String]) {
        var lines = content.components(separatedBy: "\n")
        var titles: [String] = []
        while let last = lines.last {
            let trimmed = last.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                lines.removeLast()
                continue
            }
            let prefix = "(Sheet made:"
            if trimmed.hasPrefix(prefix), trimmed.hasSuffix(")") {
                let title = trimmed.dropFirst(prefix.count).dropLast().trimmingCharacters(in: .whitespaces)
                if !title.isEmpty { titles.insert(title, at: 0) }
                lines.removeLast()
                continue
            }
            break
        }
        return (lines.joined(separator: "\n"), titles)
    }

    /// The question as it will be sent: trimmed, at most `limit` characters.
    static func cleanQuestion(_ text: String, limit: Int = 1500) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(limit))
    }

    static func capped(_ text: String, _ limit: Int) -> String {
        text.count > limit ? String(text.prefix(limit)) : text
    }
}

/// Builds the `page_image` data URL within the server's size cap.
enum PageImageDataURL {
    static let prefix = "data:image/jpeg;base64,"
    static let maxCharacters = 1_500_000

    /// Long edge and JPEG quality to try, best first.
    static let attempts: [(longEdge: Int, quality: Double)] = [
        (1024, 0.6), (1024, 0.45), (896, 0.4), (768, 0.35), (640, 0.3), (512, 0.25),
    ]

    /// Characters a data URL of `byteCount` JPEG bytes would take.
    static func length(forByteCount byteCount: Int) -> Int {
        prefix.utf8.count + ((byteCount + 2) / 3) * 4
    }

    /// `encode` renders the page at a long edge and quality and returns JPEG
    /// bytes. Returns nil if nothing fits under the cap (send no image then).
    static func make(encode: (_ longEdge: Int, _ quality: Double) -> Data?) -> String? {
        for attempt in attempts {
            guard let jpeg = encode(attempt.longEdge, attempt.quality), !jpeg.isEmpty else { continue }
            guard length(forByteCount: jpeg.count) <= maxCharacters else { continue }
            return prefix + jpeg.base64EncodedString()
        }
        return nil
    }
}
