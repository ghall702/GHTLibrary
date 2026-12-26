import CoreGraphics
import Foundation
import SwiftUI

/// Reads the path data of an SVG `d` attribute: M L H V C S Q T Z, in either case.
enum SVGPath {
    private static let cache = PathCache()

    static func path(_ d: String) -> Path {
        if let p = cache[d] { return p }
        let p = Path(parse(d))
        cache[d] = p
        return p
    }

    private enum Token { case command(Character), number(CGFloat) }

    private static func tokens(_ d: String) -> [Token] {
        var out: [Token] = []
        let chars = Array(d)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch.isLetter, ch != "e", ch != "E" {
                out.append(.command(ch)); i += 1
            } else if ch.isNumber || ch == "-" || ch == "+" || ch == "." {
                var j = i
                var text = ""
                if chars[j] == "-" || chars[j] == "+" { text.append(chars[j]); j += 1 }
                var dot = false
                while j < chars.count {
                    let c = chars[j]
                    if c.isNumber { text.append(c) } else if c == ".", !dot { dot = true; text.append(c) } else if c == "e" || c == "E" {
                        text.append(c); j += 1
                        if j < chars.count, chars[j] == "-" || chars[j] == "+" { text.append(chars[j]); j += 1 }
                        continue
                    } else { break }
                    j += 1
                }
                out.append(.number(CGFloat(Double(text) ?? 0)))
                i = max(j, i + 1)
            } else {
                i += 1
            }
        }
        return out
    }

    private static func parse(_ d: String) -> CGPath {
        let path = CGMutablePath()
        let list = tokens(d)
        var i = 0
        var command: Character = "M"
        var current = CGPoint.zero, start = CGPoint.zero
        var lastCubic: CGPoint?, lastQuad: CGPoint?

        func number() -> CGFloat? {
            guard i < list.count, case let .number(n) = list[i] else { return nil }
            i += 1
            return n
        }
        func hasNumber() -> Bool {
            if i < list.count, case .number = list[i] { return true }
            return false
        }

        while i < list.count {
            if case let .command(c) = list[i] { command = c; i += 1 }
            let relative = command.isLowercase
            let base = relative ? current : .zero
            func point() -> CGPoint? {
                guard let x = number(), let y = number() else { return nil }
                return CGPoint(x: base.x + x, y: base.y + y)
            }
            var cubic: CGPoint?, quad: CGPoint?
            switch command.uppercased().first! {
            case "M":
                guard let p = point() else { i += 1; continue }
                path.move(to: p); current = p; start = p
                command = relative ? "l" : "L"
            case "L":
                guard let p = point() else { i += 1; continue }
                path.addLine(to: p); current = p
            case "H":
                guard let x = number() else { i += 1; continue }
                current = CGPoint(x: relative ? current.x + x : x, y: current.y); path.addLine(to: current)
            case "V":
                guard let y = number() else { i += 1; continue }
                current = CGPoint(x: current.x, y: relative ? current.y + y : y); path.addLine(to: current)
            case "C":
                guard let c1 = point(), let c2 = point(), let p = point() else { i += 1; continue }
                path.addCurve(to: p, control1: c1, control2: c2); current = p; cubic = c2
            case "S":
                guard let c2 = point(), let p = point() else { i += 1; continue }
                let c1 = lastCubic.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                path.addCurve(to: p, control1: c1, control2: c2); current = p; cubic = c2
            case "Q":
                guard let c = point(), let p = point() else { i += 1; continue }
                path.addQuadCurve(to: p, control: c); current = p; quad = c
            case "T":
                guard let p = point() else { i += 1; continue }
                let c = lastQuad.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                path.addQuadCurve(to: p, control: c); current = p; quad = c
            case "Z":
                path.closeSubpath(); current = start
                if hasNumber() { command = "L" }
            default:
                i += 1
            }
            lastCubic = cubic
            lastQuad = quad
        }
        return path
    }
}

private final class PathCache: @unchecked Sendable {
    private let lock = NSLock()
    private var paths: [String: Path] = [:]

    subscript(key: String) -> Path? {
        get { lock.lock(); defer { lock.unlock() }; return paths[key] }
        set { lock.lock(); paths[key] = newValue; lock.unlock() }
    }
}
