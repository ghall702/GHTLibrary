import XCTest
@testable import Links

final class BookLinkTests: XCTestCase {
    private func slug(_ text: String) -> String? { BookLink.slug(from: text) }

    func testAcceptsBookLinks() {
        XCTAssertEqual(slug("ghlibrary://book/the-gruffalo"), "the-gruffalo")
        XCTAssertEqual(slug("ghlibrary://book/the-gruffalo/"), "the-gruffalo")
        XCTAssertEqual(slug("ghlibrary://book/Big_Mud.2~v3"), "Big_Mud.2~v3")
        XCTAssertEqual(slug("ghlibrary://book/3c4bc57d-caaa-4eb3-a59f-4c9bbd0883ba"), "3c4bc57d-caaa-4eb3-a59f-4c9bbd0883ba")
        XCTAssertEqual(slug("GHLibrary://BOOK/abc"), "abc")
        XCTAssertEqual(slug("ghlibrary://book/" + String(repeating: "a", count: 200)), String(repeating: "a", count: 200))
    }

    func testRefusesTheSignInCallback() {
        XCTAssertNil(slug("ghlibrary://oauth/callback"))
        XCTAssertNil(slug("ghlibrary://oauth/callback?code=abc&state=xyz"))
    }

    func testRefusesOtherShapes() {
        let bad = [
            "", "ghlibrary://book", "ghlibrary://book/", "ghlibrary://book//", "ghlibrary://book//abc",
            "ghlibrary://book/a/b", "ghlibrary://book/abc//", "ghlibrary://books/abc", "ghlibrary://shelf/abc",
            "https://book/abc", "https://library.georgehalltuition.com/books/abc", "ghlibrary:book/abc", "ghlibrary:/book/abc",
            "ghlibrary://book/.", "ghlibrary://book/..", "ghlibrary://book/...", "ghlibrary://book/-_~.",
            "ghlibrary://book/a%2Fb", "ghlibrary://book/%2E%2E", "ghlibrary://book/a%20b", "ghlibrary://book/caf%C3%A9",
            "ghlibrary://book/abc?x=1", "ghlibrary://book/abc#top", "ghlibrary://user@book/abc", "ghlibrary://book:80/abc",
            "ghlibrary://book/a+b", "ghlibrary://book/a;b", "ghlibrary://book/a'b",
            "ghlibrary://book/" + String(repeating: "a", count: 201),
        ]
        for text in bad { XCTAssertNil(slug(text), text) }
    }

    func testURLForm() {
        XCTAssertEqual(BookLink.slug(from: URL(string: "ghlibrary://book/forces-and-motion")!), "forces-and-motion")
        XCTAssertNil(BookLink.slug(from: URL(string: "ghlibrary://oauth/callback")!))
    }
}
