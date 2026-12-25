import Foundation

/// One line of the `ask` NDJSON stream.
enum CopilotStreamEvent: Equatable, Sendable {
    case delta(String)
    case sheet(name: String, data: JSONValue?, file: CopilotFile?)
    case done
    case error(String)
    case unknown(String)
}

/// Splits an NDJSON byte stream into events. Bytes can arrive in any chunks:
/// a JSON object split across chunks is buffered until its newline. A newline
/// byte never occurs inside a multi-byte UTF-8 character, so splitting on it
/// is safe before decoding.
struct NDJSONStreamParser: Sendable {
    private var buffer = Data()

    init() {}

    /// Adds bytes and returns every complete event they finish.
    mutating func append(_ chunk: Data) -> [CopilotStreamEvent] {
        buffer.append(chunk)
        var events: [CopilotStreamEvent] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            if let event = Self.parse(line: Data(line)) { events.append(event) }
        }
        return events
    }

    /// Call when the connection ends: parses a last line that had no newline.
    mutating func finish() -> [CopilotStreamEvent] {
        defer { buffer = Data() }
        guard !buffer.isEmpty, let event = Self.parse(line: buffer) else { return [] }
        return [event]
    }

    /// nil for a blank line. A line that isn't JSON comes back as `.unknown`.
    static func parse(line: Data) -> CopilotStreamEvent? {
        guard let text = String(data: line, encoding: .utf8) else { return .unknown("") }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let raw = try? JSONDecoder().decode(RawLine.self, from: Data(trimmed.utf8)) else {
            return .unknown("")
        }
        switch raw.t {
        case "delta":
            return .delta(raw.text ?? "")
        case "sheet":
            return .sheet(name: raw.name ?? "", data: raw.data, file: raw.file)
        case "done":
            return .done
        case "error":
            return .error(raw.message ?? "")
        default:
            return .unknown(raw.t ?? "")
        }
    }

    private struct RawLine: Decodable {
        let t: String?
        let text: String?
        let name: String?
        let data: JSONValue?
        let file: CopilotFile?
        let message: String?

        enum CodingKeys: String, CodingKey { case t, text, name, data, file, message }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            t = try? c.decodeIfPresent(String.self, forKey: .t)
            text = try? c.decodeIfPresent(String.self, forKey: .text)
            name = try? c.decodeIfPresent(String.self, forKey: .name)
            data = try? c.decodeIfPresent(JSONValue.self, forKey: .data)
            // A sheet whose file failed to save has no `file`: keep the text only.
            file = try? c.decodeIfPresent(CopilotFile.self, forKey: .file)
            message = try? c.decodeIfPresent(String.self, forKey: .message)
        }
    }
}
