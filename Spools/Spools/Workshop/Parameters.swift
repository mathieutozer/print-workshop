//
//  Parameters.swift
//  Workshop
//
//  A design's tweakable parameters, read from its Python: a constant at
//  the top level of a file whose comment says tweak,
//
//      WALL_T = 2.4      # wall thickness · tweak 1.6..4 step 0.2
//
//  shows in the inspector by its comment, with a slider when it has a
//  range. Changing it rewrites only that number in the file, keeping the
//  rest of the line, and the design builds again. A project with no
//  tweaks marked shows design.py's plain constants instead, folded away.
//

import Foundation

nonisolated struct Parameter: Identifiable, Equatable, Hashable, Sendable {
    enum Value: Equatable, Hashable, Sendable {
        case number(Double, decimals: Int)
        case integer(Int)
        case flag(Bool)
        case text(String)

        /// As Python writes it.
        var python: String {
            switch self {
            case .number(let value, let decimals): String(format: "%.\(max(1, decimals))f", value)
            case .integer(let value): String(value)
            case .flag(let value): value ? "True" : "False"
            case .text(let value): "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
            }
        }

        var number: Double? {
            switch self {
            case .number(let value, _): value
            case .integer(let value): Double(value)
            default: nil
            }
        }

        var json: Any {
            switch self {
            case .number(let value, _): value
            case .integer(let value): value
            case .flag(let value): value
            case .text(let value): value
            }
        }
    }

    var file: URL
    var name: String
    var line: Int
    var value: Value
    /// The comment, without the tweak marker: what it is.
    var about: String
    /// Marked tweak in its comment.
    var marked: Bool
    var range: ClosedRange<Double>?
    var step: Double?

    var id: String { file.lastPathComponent + ":" + name }

    /// The words to show for it: its comment, or its name made readable.
    var title: String {
        about.isEmpty ? name.replacingOccurrences(of: "_", with: " ").capitalized : about.prefix(1).uppercased() + about.dropFirst()
    }

    /// The value for a new number, rounded to the step and kept in the range, written the way the file had it.
    func with(_ number: Double) -> Value {
        var number = number
        if let step, step > 0 { number = (number / step).rounded() * step }
        if let range { number = min(max(number, range.lowerBound), range.upperBound) }
        switch value {
        case .integer: return .integer(Int(number.rounded()))
        case .number(_, let decimals):
            // As many decimals as the file wrote, and more only when the new number needs them.
            let places = max(decimals, step.map { Self.decimals(of: String($0)) } ?? 4)
            let scale = pow(10, Double(places))
            let rounded = (number * scale).rounded() / scale
            let needed = Self.decimals(of: String(format: "%.\(places)f", rounded).replacingOccurrences(of: "0+$", with: "", options: .regularExpression))
            return .number(rounded, decimals: max(decimals, needed))
        default: return value
        }
    }

    static func decimals(of text: String) -> Int {
        guard let dot = text.firstIndex(of: ".") else { return 0 }
        return text[text.index(after: dot)...].prefix { $0.isNumber }.count
    }
}

nonisolated enum ParameterReader {
    /// NAME = literal  # comment, at the top level.
    private static let assignment = try! NSRegularExpression(
        pattern: #"^([A-Za-z_][A-Za-z0-9_]*)(\s*=\s*)(-?\d+\.\d*|-?\d*\.\d+|-?\d+|True|False|"[^"\n]*"|'[^'\n]*')(\s*)(#.*)?$"#)
    private static let marker = try! NSRegularExpression(
        pattern: #"(?:^|[\s·,;(\[])tweak(?:\s*:)?(?:\s+(-?\d*\.?\d+)\s*(?:\.\.|…|to)\s*(-?\d*\.?\d+))?(?:\s+step\s+(\d*\.?\d+))?"#,
        options: [.caseInsensitive])

    /// Every top-level literal constant in the file, marked or not.
    static func readFile(_ file: URL) -> [Parameter] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        var found: [Parameter] = []
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            guard let first = line.first, first.isLetter || first == "_" else { continue }
            let ns = line as NSString
            guard let match = assignment.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
            let name = ns.substring(with: match.range(at: 1))
            let literal = ns.substring(with: match.range(at: 3))
            let comment = match.range(at: 5).location == NSNotFound ? "" : String(ns.substring(with: match.range(at: 5)).dropFirst())
            guard let value = value(literal) else { continue }
            var parameter = Parameter(file: file, name: name, line: index, value: value, about: comment.trimmingCharacters(in: .whitespaces),
                                      marked: false)
            let cns = comment as NSString
            if let tweak = marker.firstMatch(in: comment, range: NSRange(location: 0, length: cns.length)) {
                parameter.marked = true
                func number(_ i: Int) -> Double? {
                    tweak.range(at: i).location == NSNotFound ? nil : Double(cns.substring(with: tweak.range(at: i)))
                }
                if let low = number(1), let high = number(2), low < high { parameter.range = low...high }
                parameter.step = number(3)
                parameter.about = cns.replacingCharacters(in: tweak.range, with: "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: " ·,;-–—").union(.whitespaces))
            }
            found.append(parameter)
        }
        return found
    }

    static func value(_ literal: String) -> Parameter.Value? {
        if literal == "True" { return .flag(true) }
        if literal == "False" { return .flag(false) }
        if literal.hasPrefix("\"") || literal.hasPrefix("'") { return .text(String(literal.dropFirst().dropLast())) }
        if literal.contains("."), let number = Double(literal) { return .number(number, decimals: Parameter.decimals(of: literal)) }
        if let integer = Int(literal) { return .integer(integer) }
        return nil
    }

    /// The project's parameters: the marked ones in any of its Python files; if none are marked,
    /// design.py's (or the first design file's) plain constants.
    static func read(project url: URL) -> [Parameter] {
        let files = ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "py" && !$0.lastPathComponent.hasPrefix("blender_") }
            .filter { !["slice.py", "print.py", "render.py", "send.py", "bambu.py"].contains($0.lastPathComponent) }
            .sorted { rank($0) < rank($1) }
        let all = files.map(readFile)
        let marked = all.flatMap { $0.filter(\.marked) }
        if !marked.isEmpty { return marked }
        return all.first.map { $0.filter { $0.name == $0.name.uppercased() } } ?? []
    }

    /// design.py first, then the rest by name.
    private static func rank(_ file: URL) -> String {
        file.lastPathComponent == "design.py" ? "0" : file.lastPathComponent == "case.py" ? "1" : "2" + file.lastPathComponent
    }

    struct Failure: LocalizedError {
        var errorDescription: String?
    }

    /// Writes the new value over the old literal on its line, the rest of the line as it was.
    /// It checks the line still says what was read, so a file changed since isn't written over blindly.
    static func write(_ parameter: Parameter, _ value: Parameter.Value) throws {
        let text = try String(contentsOf: parameter.file, encoding: .utf8)
        var lines = text.components(separatedBy: "\n")
        let index = lines.indices.contains(parameter.line) && lines[parameter.line].hasPrefix(parameter.name)
            ? parameter.line : lines.firstIndex { $0.hasPrefix(parameter.name + " ") || $0.hasPrefix(parameter.name + "=") }
        guard let index else { throw Failure(errorDescription: "\(parameter.name) isn't in \(parameter.file.lastPathComponent) any more") }
        let line = lines[index] as NSString
        guard let match = assignment.firstMatch(in: lines[index], range: NSRange(location: 0, length: line.length)),
              line.substring(with: match.range(at: 1)) == parameter.name else {
            throw Failure(errorDescription: "\(parameter.name) in \(parameter.file.lastPathComponent) isn't a plain value any more")
        }
        let old = line.substring(with: match.range(at: 3))
        var replaced = line.replacingCharacters(in: match.range(at: 3), with: value.python)
        // Keep the comment where it was when the number's width changes.
        let shift = value.python.count - old.count
        if match.range(at: 5).location != NSNotFound, match.range(at: 4).length > 0 {
            let spaces = max(1, match.range(at: 4).length - shift)
            let start = replaced.index(replaced.startIndex, offsetBy: match.range(at: 3).location + value.python.count)
            let end = replaced.index(start, offsetBy: match.range(at: 4).length)
            replaced.replaceSubrange(start..<end, with: String(repeating: " ", count: spaces))
        }
        lines[index] = replaced
        try lines.joined(separator: "\n").write(to: parameter.file, atomically: true, encoding: .utf8)
    }
}
