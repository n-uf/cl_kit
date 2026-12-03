// ClaudeAuth · Waiting on you, "ask": what a request shows the person before Allow. Foundation only, pure value types.
//
// The danger is a view that is shorter or tidier than what runs: `ls` then a second line `rm -rf ~/x` behind a line break, a
// right-to-left override that reorders what is read, a zero-width character inside a name, a control character that moves
// a terminal's cursor. So the text is made safe to draw, and says when it isn't the whole story:
//   - a line break is never drawn as a space: the first line is the summary, and the rest is counted ("⏎ 3 more lines");
//   - every control character, bidi control, invisible or format character, non-ASCII space and unassigned or private-use
//     character is replaced by its code in the form ⟦U+202E⟧, so it is seen and can't act;
//   - a summary is cut at `Display.maxSummary` characters, with "…".
// The rule for the app (README): it never offers Allow on a view that isn't the whole text. When `needsFullView` is true
// (a second line, an escaped character, a cut), the whole of `full` must be viewable before Allow is enabled; a summary alone
// is never enough.

import Foundation

extension Waiting.Ask {
    /// A text as a person is shown it.
    public struct Display: Equatable {
        /// One line: the first line, escaped and cut at `maxSummary`, then " ⏎ N more lines" when there are more.
        public var summary: String
        /// All of it, every line, each escaped; lines are separated by real line breaks. Never cut.
        public var full: String
        /// Lines after the first (a final empty line doesn't count).
        public var moreLines: Int
        /// Something was replaced by a code (a control, bidi, invisible or format character, an odd space).
        public var escaped: Bool
        /// The first line was longer than `maxSummary`.
        public var isCut: Bool

        /// The summary alone isn't the whole text: the full text must be viewable before Allow.
        public var needsFullView: Bool { moreLines > 0 || escaped || isCut }

        public static let maxSummary = 160

        /// The text made safe to show. An empty text is an empty summary.
        public static func make(_ text: String) -> Display {
            var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            if lines.count > 1, lines.last == "" { lines.removeLast() }
            var escaped = false
            let safe = lines.map { line -> String in
                let r = escape(line)
                escaped = escaped || r.changed
                return r.text
            }
            let first = safe.first ?? ""
            let cut = first.count > maxSummary
            var summary = cut ? String(first.prefix(maxSummary)) + "…" : first
            let more = Swift.max(lines.count - 1, 0)
            if more > 0 { summary += " ⏎ \(more) more line\(more == 1 ? "" : "s")" }
            return Display(summary: summary, full: safe.joined(separator: "\n"), moreLines: more, escaped: escaped, isCut: cut)
        }

        /// One line with each character that can't be trusted to show what it is replaced by `⟦U+XXXX⟧`.
        public static func escape(_ line: String) -> (text: String, changed: Bool) {
            var out = ""
            var changed = false
            for u in line.unicodeScalars {
                if hidden(u) {
                    out += "⟦U+" + String(format: "%04X", u.value) + "⟧"
                    changed = true
                } else {
                    out.unicodeScalars.append(u)
                }
            }
            return (out, changed)
        }

        /// A scalar that is not plainly drawn: not a printable ASCII character, a letter, mark, number, symbol or
        /// punctuation of any script, or the ordinary space.
        static func hidden(_ u: Unicode.Scalar) -> Bool {
            if u == " " { return false }
            if u.value < 0x20 || u.value == 0x7F { return true }
            switch u.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .spaceSeparator, .surrogate, .privateUse, .unassigned:
                return true
            default: break
            }
            switch u.value {
            case 0x034F, 0x061C, 0x115F, 0x1160, 0x17B4, 0x17B5, 0x180B...0x180F, 0x200B...0x200F, 0x202A...0x202E, 0x2060...0x206F,
                 0x2800, 0x3164, 0xFE00...0xFE0F, 0xFEFF, 0xFFA0, 0xE0000...0xE0FFF:
                return true
            default:
                return false
            }
        }
    }
}

extension Waiting.Ask.Request {
    /// What the tool is about to do, as one thing to read: a command, else the file, url, path or pattern, else the input
    /// whole. Shown with `Display`'s rules; see its note for when the whole text must be viewable.
    public var displayText: Waiting.Ask.Display {
        let o = toolInputObject
        for key in ["command", "file_path", "url", "path", "pattern"] {
            if let s = o?[key] as? String { return .make(s) }
        }
        return .make(toolInput)
    }

    /// The tool's whole input, every field, pretty-printed with sorted keys, under the same rules: what Allow is for.
    public var inputText: Waiting.Ask.Display {
        guard let o = toolInputObject,
              let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
            return .make(toolInput)
        }
        return .make(String(decoding: d, as: UTF8.self))
    }
}
