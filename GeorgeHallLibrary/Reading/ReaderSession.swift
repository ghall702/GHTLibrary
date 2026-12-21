import Foundation
import Observation

/// One opening of one book. A fresh random session id is made every time a
/// book is opened; page turns, focus changes and the close are recorded
/// against it.
@Observable
@MainActor
final class ReaderSession {
    let bookID: String
    let sessionID = UUID().uuidString.lowercased()

    private(set) var page = 0
    private(set) var total = 0

    @ObservationIgnored private let recorder: ReadingRecorder
    @ObservationIgnored private let progress: ProgressStore
    @ObservationIgnored private let meta: (title: String, authors: [String], format: BookFormat, cover: URL?)
    @ObservationIgnored private var opened = false
    @ObservationIgnored private var closed = false
    @ObservationIgnored private var visible = true

    init(bookID: String, title: String, authors: [String], format: BookFormat, cover: URL?,
         recorder: ReadingRecorder, progress: ProgressStore) {
        self.bookID = bookID
        self.meta = (title, authors, format, cover)
        self.recorder = recorder
        self.progress = progress
    }

    /// Called by the reader whenever the visible page changes (one-based).
    func pageChanged(page: Int, total: Int, epubSpine: Int? = nil, epubColumn: Int? = nil) {
        guard !closed, page > 0 else { return }
        if !opened {
            opened = true
            recorder.record(book: bookID, session: sessionID, kind: "open", page: page, total: total)
        } else if page != self.page {
            recorder.record(book: bookID, session: sessionID, kind: "page", page: page, total: total)
        }
        self.page = page
        self.total = total
        progress.update(ReadingProgress(
            bookID: bookID, title: meta.title, authors: meta.authors, format: meta.format,
            coverThumbURL: meta.cover, page: page, total: total, lastOpened: Date(),
            epubSpine: epubSpine, epubColumn: epubColumn))
    }

    func setVisible(_ isVisible: Bool) {
        guard opened, !closed, isVisible != visible else { return }
        visible = isVisible
        recorder.record(book: bookID, session: sessionID, kind: isVisible ? "visible" : "hidden",
                        page: page, total: total)
    }

    func close() {
        guard opened, !closed else { return }
        closed = true
        recorder.record(book: bookID, session: sessionID, kind: "close", page: page, total: total)
    }
}
