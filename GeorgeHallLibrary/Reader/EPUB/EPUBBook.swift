import Foundation

/// An EPUB opened from memory: its zip, the reading order (spine) and the
/// MIME types from the manifest.
final class EPUBBook: @unchecked Sendable {
    struct SpineItem {
        let path: String
        let mediaType: String
        let size: Int
    }

    enum EPUBError: LocalizedError {
        case invalid

        var errorDescription: String? { "This book couldn't be opened." }
    }

    static let scheme = "ghlbook"

    let archive: ZipArchive
    let title: String?
    let spine: [SpineItem]
    private let mediaTypes: [String: String]

    private init(archive: ZipArchive, title: String?, spine: [SpineItem], mediaTypes: [String: String]) {
        self.archive = archive
        self.title = title
        self.spine = spine
        self.mediaTypes = mediaTypes
    }

    static func parse(_ data: Data) throws -> EPUBBook {
        let archive = try ZipArchive(data: data)

        guard let containerData = try archive.data(for: "META-INF/container.xml") else { throw EPUBError.invalid }
        let container = SimpleXML.parse(containerData)
        guard let opfPath = container.first(where: { $0.name == "rootfile" })?.attributes["full-path"],
              let opfData = try archive.data(for: opfPath)
        else { throw EPUBError.invalid }

        let opfDir = (opfPath as NSString).deletingLastPathComponent
        let opf = SimpleXML.parse(opfData)

        var manifest: [String: (path: String, type: String)] = [:]
        var mediaTypes: [String: String] = [:]
        for item in opf where item.name == "item" {
            guard let id = item.attributes["id"], let href = item.attributes["href"] else { continue }
            let path = resolve(href, relativeTo: opfDir)
            let type = item.attributes["media-type"] ?? mimeType(forPath: path)
            manifest[id] = (path, type)
            mediaTypes[path] = type
        }

        var spine: [SpineItem] = []
        for ref in opf where ref.name == "itemref" {
            guard let idref = ref.attributes["idref"], let item = manifest[idref] else { continue }
            if ref.attributes["linear"] == "no" { continue }
            let size = archive.entries[item.path]?.uncompressedSize ?? 4000
            spine.append(SpineItem(path: item.path, mediaType: item.type, size: size))
        }
        guard !spine.isEmpty else { throw EPUBError.invalid }

        let title = opf.first(where: { $0.name == "title" })?.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return EPUBBook(archive: archive, title: title, spine: spine, mediaTypes: mediaTypes)
    }

    func url(forSpine index: Int) -> URL {
        Self.url(forPath: spine[index].path)
    }

    static func url(forPath path: String) -> URL {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "?#")
        let encoded = path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
        return URL(string: "\(scheme)://book/\(encoded)")!
    }

    /// The zip path for a `ghlbook://book/...` URL.
    static func path(for url: URL) -> String {
        var path = url.path
        if path.hasPrefix("/") { path.removeFirst() }
        return path
    }

    func spineIndex(forPath path: String) -> Int? {
        spine.firstIndex { $0.path == path }
    }

    func mimeType(forPath path: String) -> String {
        mediaTypes[path] ?? Self.mimeType(forPath: path)
    }

    static func mimeType(forPath path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "xhtml", "xht": "application/xhtml+xml"
        case "html", "htm": "text/html"
        case "css": "text/css"
        case "js": "application/javascript"
        case "jpg", "jpeg": "image/jpeg"
        case "png": "image/png"
        case "gif": "image/gif"
        case "svg": "image/svg+xml"
        case "webp": "image/webp"
        case "ttf": "font/ttf"
        case "otf": "font/otf"
        case "woff": "font/woff"
        case "woff2": "font/woff2"
        case "mp3": "audio/mpeg"
        case "mp4", "m4v": "video/mp4"
        case "xml", "opf": "application/xml"
        case "ncx": "application/x-dtbncx+xml"
        default: "application/octet-stream"
        }
    }

    /// Resolves an href against a folder inside the zip, handling `..` and
    /// percent-encoding, and dropping any `#fragment`.
    static func resolve(_ href: String, relativeTo base: String) -> String {
        let clean = href.components(separatedBy: "#")[0]
        let decoded = clean.removingPercentEncoding ?? clean
        let joined = base.isEmpty ? decoded : base + "/" + decoded
        var parts: [String] = []
        for part in joined.split(separator: "/", omittingEmptySubsequences: true) {
            if part == "." { continue }
            if part == ".." { if !parts.isEmpty { parts.removeLast() }; continue }
            parts.append(String(part))
        }
        return parts.joined(separator: "/")
    }
}

/// A flat list of XML elements with attributes and text. Enough for
/// container.xml and the OPF package file.
enum SimpleXML {
    struct Element {
        let name: String
        let attributes: [String: String]
        var text: String
    }

    static func parse(_ data: Data) -> [Element] {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        parser.parse()
        return delegate.elements
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var elements: [Element] = []
        private var stack: [Int] = []

        private func local(_ name: String) -> String {
            name.split(separator: ":").last.map(String.init) ?? name
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            var attributes: [String: String] = [:]
            for (key, value) in attributeDict { attributes[local(key)] = value }
            elements.append(Element(name: local(elementName), attributes: attributes, text: ""))
            stack.append(elements.count - 1)
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if let i = stack.last { elements[i].text += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?) {
            _ = stack.popLast()
        }
    }
}
