import Foundation

public enum ANSIColor: Sendable, Hashable {
    /// 0–7, plus `bright` for 90–97.
    case basic(Int, bright: Bool)
    /// xterm 256-color palette index.
    case palette(Int)
    case rgb(UInt8, UInt8, UInt8)
}

public struct ANSIStyle: Sendable, Hashable {
    public var foreground: ANSIColor?
    public var bold = false
    public var dim = false
    public var italic = false
    public var underline = false

    public init() {}

    public var isPlain: Bool { self == ANSIStyle() }
}

public struct ANSISpan: Sendable, Hashable {
    public var text: String
    public var style: ANSIStyle
}

/// Parses SGR (color/weight) escape sequences in log output; every other
/// escape sequence (cursor movement, OSC titles, …) is dropped.
public enum ANSIParser {
    public static func parse(_ input: String) -> [ANSISpan] {
        guard input.utf8.contains(0x1B) else {
            return input.isEmpty ? [] : [ANSISpan(text: input, style: ANSIStyle())]
        }

        var spans: [ANSISpan] = []
        var style = ANSIStyle()
        var text = String.UnicodeScalarView()
        let scalars = Array(input.unicodeScalars)
        var index = 0

        func flush() {
            guard !text.isEmpty else { return }
            spans.append(ANSISpan(text: String(text), style: style))
            text = String.UnicodeScalarView()
        }

        while index < scalars.count {
            let scalar = scalars[index]
            guard scalar == "\u{1B}", index + 1 < scalars.count else {
                if scalar != "\u{1B}" { text.append(scalar) }
                index += 1
                continue
            }
            let kind = scalars[index + 1]
            index += 2
            switch kind {
            case "[":
                // CSI: parameters then a final byte in 0x40...0x7E.
                var parameters = ""
                while index < scalars.count, !(0x40...0x7E).contains(scalars[index].value) {
                    parameters.unicodeScalars.append(scalars[index])
                    index += 1
                }
                guard index < scalars.count else { break }
                let final = scalars[index]
                index += 1
                if final == "m" {
                    flush()
                    apply(parameters, to: &style)
                }
            case "]":
                // OSC: runs to BEL or ESC \.
                while index < scalars.count {
                    if scalars[index] == "\u{07}" { index += 1; break }
                    if scalars[index] == "\u{1B}", index + 1 < scalars.count, scalars[index + 1] == "\\" { index += 2; break }
                    index += 1
                }
            default:
                break
            }
        }
        flush()
        return spans
    }

    public static func strip(_ input: String) -> String {
        guard input.utf8.contains(0x1B) else { return input }
        return parse(input).map(\.text).joined()
    }

    static func apply(_ parameters: String, to style: inout ANSIStyle) {
        let codes = parameters.isEmpty ? [0] : parameters.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        var i = 0
        while i < codes.count {
            let code = codes[i]
            switch code {
            case 0: style = ANSIStyle()
            case 1: style.bold = true
            case 2: style.dim = true
            case 3: style.italic = true
            case 4: style.underline = true
            case 22: style.bold = false; style.dim = false
            case 23: style.italic = false
            case 24: style.underline = false
            case 30...37: style.foreground = .basic(code - 30, bright: false)
            case 90...97: style.foreground = .basic(code - 90, bright: true)
            case 39: style.foreground = nil
            case 38, 48:
                // Extended color; backgrounds (48) are parsed and ignored.
                var color: ANSIColor?
                if i + 2 < codes.count, codes[i + 1] == 5 {
                    color = .palette(codes[i + 2])
                    i += 2
                } else if i + 4 < codes.count, codes[i + 1] == 2 {
                    color = .rgb(UInt8(clamping: codes[i + 2]), UInt8(clamping: codes[i + 3]), UInt8(clamping: codes[i + 4]))
                    i += 4
                }
                if code == 38 { style.foreground = color }
            default:
                break
            }
            i += 1
        }
    }
}
