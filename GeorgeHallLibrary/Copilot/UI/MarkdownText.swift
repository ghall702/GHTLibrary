import SwiftUI

/// Renders Copilot's Markdown answers: headings, paragraphs, bulleted and
/// numbered lists, block quotes and rules, with bold, italics, code and links
/// inside lines. Text is selectable.
struct MarkdownText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(MarkdownBlock.parse(text).enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock) -> some View {
        switch block {
        case let .heading(level, content):
            inline(content)
                .font(.system(size: level == 1 ? 18 : level == 2 ? 16 : 15, weight: .semibold))
                .padding(.top, 2)
        case let .paragraph(content):
            inline(content)
        case let .bullets(lines):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(Aurora.muted)
                        inline(line)
                    }
                }
            }
        case let .numbered(lines):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(line.number + ".").monospacedDigit().foregroundStyle(Aurora.muted)
                        inline(line.text)
                    }
                }
            }
        case let .quote(content):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(Aurora.violet.opacity(0.5)).frame(width: 3)
                inline(content).italic().foregroundStyle(Aurora.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .rule:
            Rectangle().fill(Aurora.hairline).frame(height: 1)
        }
    }

    private func inline(_ content: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if let attributed = try? AttributedString(markdown: content, options: options) {
            return Text(attributed)
        }
        return Text(content)
    }
}

enum MarkdownBlock: Equatable {
    case heading(Int, String)
    case paragraph(String)
    case bullets([String])
    case numbered([(number: String, text: String)])
    case quote(String)
    case rule

    static func == (lhs: MarkdownBlock, rhs: MarkdownBlock) -> Bool {
        switch (lhs, rhs) {
        case let (.heading(a, b), .heading(c, d)): a == c && b == d
        case let (.paragraph(a), .paragraph(b)), let (.quote(a), .quote(b)): a == b
        case let (.bullets(a), .bullets(b)): a == b
        case let (.numbered(a), .numbered(b)): a.map(\.text) == b.map(\.text) && a.map(\.number) == b.map(\.number)
        case (.rule, .rule): true
        default: false
        }
    }

    static func parse(_ source: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var bullets: [String] = []
        var numbered: [(String, String)] = []
        var quote: [String] = []

        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] }
            if !bullets.isEmpty { blocks.append(.bullets(bullets)); bullets = [] }
            if !numbered.isEmpty { blocks.append(.numbered(numbered.map { (number: $0.0, text: $0.1) })); numbered = [] }
            if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: "\n"))); quote = [] }
        }

        for rawLine in source.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flush()
                continue
            }
            if line == "---" || line == "***" || line == "___" {
                flush()
                blocks.append(.rule)
                continue
            }
            if line.hasPrefix("#") {
                let hashes = line.prefix { $0 == "#" }.count
                let rest = line.dropFirst(hashes)
                if hashes <= 6, rest.first == " " {
                    flush()
                    blocks.append(.heading(hashes, rest.trimmingCharacters(in: .whitespaces)))
                    continue
                }
            }
            if line.hasPrefix(">") {
                if quote.isEmpty { flush() }
                quote.append(String(line.dropFirst()).trimmingCharacters(in: .whitespaces))
                continue
            }
            if let bullet = bulletText(line) {
                if bullets.isEmpty { flush() }
                bullets.append(bullet)
                continue
            }
            if let item = numberedItem(line) {
                if numbered.isEmpty { flush() }
                numbered.append(item)
                continue
            }
            // A continuation of a list item or quote, or paragraph text.
            if !bullets.isEmpty, rawLine.hasPrefix("  ") {
                bullets[bullets.count - 1] += " " + line
            } else if !numbered.isEmpty, rawLine.hasPrefix("  ") {
                numbered[numbered.count - 1].1 += " " + line
            } else {
                if !bullets.isEmpty || !numbered.isEmpty || !quote.isEmpty { flush() }
                paragraph.append(line)
            }
        }
        flush()
        return blocks
    }

    private static func bulletText(_ line: String) -> String? {
        for marker in ["- ", "* ", "+ ", "• "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count))
        }
        return nil
    }

    private static func numberedItem(_ line: String) -> (String, String)? {
        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 3 else { return nil }
        let rest = line.dropFirst(digits.count)
        guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        return (String(digits), String(rest.dropFirst(2)))
    }
}
