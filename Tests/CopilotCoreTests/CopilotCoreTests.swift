import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import CopilotCore

final class NDJSONParserTests: XCTestCase {
    private let sheetLine = #"{"t":"sheet","name":"make_flashcards","data":{"title":"Brenda flashcards","cards":[{"front":"Who?","back":"Brenda"}]},"file":{"id":"9d1e","book_id":"5b0c","kind":"flashcards","label":"Flashcards","title":"Brenda flashcards","filename":"Brenda flashcards.pdf","content_type":"application/pdf","url":"https://library.georgehalltuition.com/api/app/v1/copilot/files/9d1e","data_url":"https://library.georgehalltuition.com/api/app/v1/copilot/files/9d1e?format=json","created_at":"2026-12-25T18:02:11.000Z"}}"#

    func testWholeStream() {
        var parser = NDJSONStreamParser()
        let text = "{\"t\":\"delta\",\"text\":\"Bulrushes are tall \"}\n{\"t\":\"delta\",\"text\":\"plants.\"}\n\(sheetLine)\n{\"t\":\"done\"}\n"
        let events = parser.append(Data(text.utf8)) + parser.finish()
        XCTAssertEqual(events.count, 4)
        XCTAssertEqual(events[0], .delta("Bulrushes are tall "))
        XCTAssertEqual(events[1], .delta("plants."))
        guard case let .sheet(name, data, file) = events[2] else { return XCTFail("expected sheet") }
        XCTAssertEqual(name, "make_flashcards")
        XCTAssertEqual(data?["title"]?.string, "Brenda flashcards")
        XCTAssertEqual(data?["cards"]?.array.count, 1)
        XCTAssertEqual(file?.id, "9d1e")
        XCTAssertEqual(file?.filename, "Brenda flashcards.pdf")
        XCTAssertEqual(file?.url.absoluteString, "https://library.georgehalltuition.com/api/app/v1/copilot/files/9d1e")
        XCTAssertEqual(events[3], .done)
    }

    func testObjectsSplitAcrossChunksAtEveryByte() {
        let text = "{\"t\":\"delta\",\"text\":\"Caf\u{e9} \u{1F986} duck\"}\n\(sheetLine)\n{\"t\":\"done\"}\n"
        let bytes = Array(text.utf8)
        for chunkSize in [1, 2, 3, 7, 64] {
            var parser = NDJSONStreamParser()
            var events: [CopilotStreamEvent] = []
            var index = 0
            while index < bytes.count {
                let end = min(index + chunkSize, bytes.count)
                events += parser.append(Data(bytes[index..<end]))
                index = end
            }
            events += parser.finish()
            XCTAssertEqual(events.count, 3, "chunk size \(chunkSize)")
            XCTAssertEqual(events.first, .delta("Caf\u{e9} \u{1F986} duck"))
            XCTAssertEqual(events.last, .done)
        }
    }

    func testBlankLinesAndUnknownTypesAreSkippedOrIgnorable() {
        var parser = NDJSONStreamParser()
        let text = "\n\r\n   \n{\"t\":\"progress\",\"x\":1}\n{\"t\":\"delta\",\"text\":\"Hi\"}\r\n\n{\"t\":\"error\",\"message\":\"Broke off\"}\n"
        let events = parser.append(Data(text.utf8))
        XCTAssertEqual(events, [.unknown("progress"), .delta("Hi"), .error("Broke off")])
    }

    func testSheetWithoutFileKeepsText() {
        let event = NDJSONStreamParser.parse(line: Data(#"{"t":"sheet","name":"make_recap","data":{"title":"x"}}"#.utf8))
        guard case let .sheet(_, _, file)? = event else { return XCTFail("expected sheet") }
        XCTAssertNil(file)
    }

    func testLastLineWithoutNewlineAndNoDone() {
        var parser = NDJSONStreamParser()
        XCTAssertEqual(parser.append(Data("{\"t\":\"delta\",\"text\":\"a\"}\n{\"t\":\"del".utf8)), [.delta("a")])
        // Connection ended mid-object: the fragment isn't valid JSON.
        XCTAssertEqual(parser.finish(), [.unknown("")])
        var other = NDJSONStreamParser()
        _ = other.append(Data("{\"t\":\"done\"}".utf8))
        XCTAssertEqual(other.finish(), [.done])
    }
}

final class ChatStateTests: XCTestCase {
    private func message(_ id: String, _ role: String, _ time: String?) -> CopilotMessage {
        CopilotMessage(id: id, role: role, content: "text \(id)", createdAt: time)
    }

    func testNewChatWithoutHistory() {
        let start = CopilotDates.parse("2026-12-25T18:00:00.000Z")!
        var state = CopilotChatState(now: start)
        XCTAssertEqual(state.since, start)
        state.historyArrived([])
        XCTAssertFalse(state.canReview)
        XCTAssertTrue(state.historyLoaded)
    }

    func testReviewThenNewChat() {
        let start = CopilotDates.parse("2026-12-25T18:00:00.000Z")!
        var state = CopilotChatState(now: start)
        state.historyArrived([
            message("1", "user", "2026-12-24T10:00:00.000Z"),
            message("2", "assistant", "2026-12-24T10:00:05Z"),
            message("3", "user", "2026-12-25T18:00:30.000Z"), // asked in this chat
        ])
        XCTAssertTrue(state.canReview)
        XCTAssertEqual(state.earlier.map(\.id), ["1", "2"])

        let shown = state.review()
        XCTAssertEqual(shown.map(\.id), ["1", "2"])
        XCTAssertTrue(state.reviewing)
        XCTAssertNil(state.since, "while reviewing, ask continues the whole conversation")
        XCTAssertFalse(state.canReview)

        let later = start.addingTimeInterval(600)
        state.newChat(now: later)
        XCTAssertFalse(state.reviewing)
        XCTAssertEqual(state.since, later)
        XCTAssertFalse(state.canReview)
        XCTAssertFalse(state.historyLoaded)
    }

    func testUnreadableTimesCountAsEarlier() {
        var state = CopilotChatState(now: Date())
        state.historyArrived([message("1", "user", nil), message("2", "assistant", "garbage")])
        XCTAssertEqual(state.earlier.count, 2)
    }

    func testSinceFormat() {
        let date = CopilotDates.parse("2026-12-25T18:00:00.000Z")!
        XCTAssertEqual(CopilotDates.string(from: date), "2026-12-25T18:00:00.000Z")
    }
}

final class TextTests: XCTestCase {
    func testStripSheetLine() {
        let result = CopilotText.stripSheetLines("Here are your flashcards.\n\n(Sheet made: Brenda flashcards)")
        XCTAssertEqual(result.text, "Here are your flashcards.")
        XCTAssertEqual(result.sheetTitles, ["Brenda flashcards"])
    }

    func testStripSeveralSheetLinesAndTrailingSpace() {
        let result = CopilotText.stripSheetLines("Done!\n(Sheet made: A)\n(Sheet made: B) \n")
        XCTAssertEqual(result.text, "Done!")
        XCTAssertEqual(result.sheetTitles, ["A", "B"])
    }

    func testLeavesOrdinaryText() {
        let text = "Brenda is a duck.\n(She is very proud of her egg.)"
        XCTAssertEqual(CopilotText.stripSheetLines(text).text, text)
        XCTAssertEqual(CopilotText.stripSheetLines(text).sheetTitles, [])
        let middle = "(Sheet made: X)\nMore text"
        XCTAssertEqual(CopilotText.stripSheetLines(middle).text, middle)
    }

    func testCleanQuestion() {
        XCTAssertNil(CopilotText.cleanQuestion("   \n "))
        XCTAssertEqual(CopilotText.cleanQuestion("  Who is Brenda? \n"), "Who is Brenda?")
        XCTAssertEqual(CopilotText.cleanQuestion(String(repeating: "a", count: 2000))?.count, 1500)
    }

    func testFallbackCards() {
        let cards = CopilotSuggestion.fallback(bookTitle: "Brenda's Boring Egg")
        XCTAssertEqual(cards.map(\.label), ["Make me flashcards", "Make me a summary sheet", "Make me a recap quiz"])
        XCTAssertEqual(cards[2].prompt, "Make me a recap of Brenda's Boring Egg so far")
        XCTAssertTrue(cards.allSatisfy(\.isMake))
    }

    func testFailureMapping() {
        XCTAssertEqual(CopilotFailure.from(status: 429, code: "copilot_busy", message: nil), .busy)
        XCTAssertEqual(CopilotFailure.from(status: 502, code: nil, message: nil), .busy)
        XCTAssertEqual(CopilotFailure.from(status: 503, code: "copilot_unavailable", message: nil), .unavailable)
        XCTAssertEqual(CopilotFailure.from(status: 404, code: "not_found", message: nil), .bookNotFound)
        XCTAssertEqual(CopilotFailure.from(status: 404, code: "file_not_found", message: nil), .fileNotFound)
        XCTAssertEqual(CopilotFailure.from(status: 400, code: "invalid_json", message: nil), .general)
        XCTAssertEqual(CopilotFailure.from(status: 401, code: "invalid_client", message: "No"), .invalidClient("No"))
        XCTAssertEqual(CopilotFailure.from(status: 403, code: "account_disabled", message: "Off"), .accountDisabled("Off"))
        XCTAssertEqual(CopilotFailure.busy.message, "Copilot is busy right now. Please try again in a moment.")
        XCTAssertEqual(CopilotFailure.unavailable.message, "Copilot isn't set up yet - ask the site owner to finish setup.")
        XCTAssertTrue(CopilotFailure.busy.canRetry)
        XCTAssertFalse(CopilotFailure.unavailable.canRetry)
    }
}

final class PageImageTests: XCTestCase {
    func testFirstAttemptUnderCap() {
        var calls: [(Int, Double)] = []
        let url = PageImageDataURL.make { edge, quality in
            calls.append((edge, quality))
            return Data(repeating: 0xFF, count: 300_000)
        }
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls[0].0, 1024)
        XCTAssertEqual(calls[0].1, 0.6, accuracy: 0.0001)
        XCTAssertTrue(url!.hasPrefix("data:image/jpeg;base64,"))
        XCTAssertLessThanOrEqual(url!.count, PageImageDataURL.maxCharacters)
    }

    func testShrinksUntilItFits() {
        // Pretend bytes scale with area and quality.
        var tried: [Int] = []
        let url = PageImageDataURL.make { edge, quality in
            tried.append(edge)
            let bytes = Int(Double(edge * edge) * quality * 2.2)
            return Data(repeating: 0x41, count: bytes)
        }
        XCTAssertNotNil(url)
        XCTAssertGreaterThan(tried.count, 1)
        XCTAssertLessThanOrEqual(url!.count, PageImageDataURL.maxCharacters)
    }

    func testGivesUpWhenNothingFits() {
        let url = PageImageDataURL.make { _, _ in Data(repeating: 0, count: 2_000_000) }
        XCTAssertNil(url)
    }

    func testLengthMatchesBase64() {
        for n in [0, 1, 2, 3, 4, 1000, 1_124_982] {
            let actual = PageImageDataURL.prefix.count + Data(repeating: 7, count: n).base64EncodedString().count
            XCTAssertEqual(PageImageDataURL.length(forByteCount: n), actual)
        }
    }
}

// MARK: - File download

final class StubProtocol: URLProtocol {
    struct Reply {
        let status: Int
        let body: Data
        let contentType: String
    }

    nonisolated(unsafe) static var replies: [Reply] = []
    nonisolated(unsafe) static var seenAuthorization: [String?] = []
    nonisolated(unsafe) static var seenURLs: [URL] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.seenAuthorization.append(request.value(forHTTPHeaderField: "Authorization"))
        Self.seenURLs.append(request.url!)
        let reply = Self.replies.isEmpty ? Reply(status: 500, body: Data(), contentType: "text/plain") : Self.replies.removeFirst()
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": reply.contentType])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class FileFetcherTests: XCTestCase {
    private let url = URL(string: "https://library.georgehalltuition.com/api/app/v1/copilot/files/9d1e")!

    private func makeFetcher(tokens: [String]) -> (CopilotFileFetcher, TokenLog) {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let log = TokenLog(tokens: tokens)
        let fetcher = CopilotFileFetcher(session: URLSession(configuration: config)) { failed in
            await log.next(failed: failed)
        }
        return (fetcher, log)
    }

    override func setUp() {
        StubProtocol.replies = []
        StubProtocol.seenAuthorization = []
        StubProtocol.seenURLs = []
    }

    func testSendsBearerTokenAndReturnsPDF() async throws {
        let pdf = Data("%PDF-1.7 sheet".utf8)
        StubProtocol.replies = [.init(status: 200, body: pdf, contentType: "application/pdf")]
        let (fetcher, _) = makeFetcher(tokens: ["token-1"])
        let data = try await fetcher.fetchPDF(url)
        XCTAssertEqual(data, pdf)
        XCTAssertEqual(StubProtocol.seenAuthorization, ["Bearer token-1"])
        XCTAssertEqual(StubProtocol.seenURLs, [url])
    }

    func testFileNotFound() async {
        StubProtocol.replies = [.init(status: 404, body: Data(#"{"error":"file_not_found","message":"Gone"}"#.utf8),
                                      contentType: "application/json")]
        let (fetcher, _) = makeFetcher(tokens: ["t"])
        do {
            _ = try await fetcher.fetchPDF(url)
            XCTFail("expected file_not_found")
        } catch {
            XCTAssertEqual(error as? CopilotFailure, .fileNotFound)
            XCTAssertEqual((error as? CopilotFailure)?.message, "That sheet isn't available any more.")
        }
    }

    func testRefreshesOnceOn401() async throws {
        StubProtocol.replies = [
            .init(status: 401, body: Data(#"{"error":"unauthorized","message":"x"}"#.utf8), contentType: "application/json"),
            .init(status: 200, body: Data("%PDF".utf8), contentType: "application/pdf"),
        ]
        let (fetcher, log) = makeFetcher(tokens: ["old", "new"])
        _ = try await fetcher.fetchPDF(url)
        XCTAssertEqual(StubProtocol.seenAuthorization, ["Bearer old", "Bearer new"])
        let failed = await log.failedTokens
        XCTAssertEqual(failed, ["old"])
    }

    func testSecond401IsUnauthorized() async {
        let body = Data(#"{"error":"unauthorized","message":"x"}"#.utf8)
        StubProtocol.replies = [.init(status: 401, body: body, contentType: "application/json"),
                                .init(status: 401, body: body, contentType: "application/json")]
        let (fetcher, _) = makeFetcher(tokens: ["a", "b"])
        do {
            _ = try await fetcher.fetchPDF(url)
            XCTFail("expected unauthorized")
        } catch {
            XCTAssertEqual(error as? CopilotFailure, .unauthorized)
            XCTAssertEqual(StubProtocol.seenAuthorization.count, 2)
        }
    }
}

actor TokenLog {
    private var tokens: [String]
    private(set) var failedTokens: [String] = []

    init(tokens: [String]) {
        self.tokens = tokens
    }

    func next(failed: String?) -> String {
        if let failed { failedTokens.append(failed) }
        return tokens.count > 1 && failed != nil ? { tokens.removeFirst(); return tokens[0] }() : tokens[0]
    }
}
