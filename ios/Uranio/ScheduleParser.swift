import Foundation

/// Lee un horario pegado como texto:
///   Lunes
///   7:00 - 7:50 Materia (A-101) - Profesor
///   9:30 - 10:00 RECESO
enum ScheduleParser {
    private static let days = ["lunes": 1, "martes": 2, "miercoles": 3, "jueves": 4, "viernes": 5]
    private static let range = #"(\d{1,2}):(\d{2})\s*-\s*(\d{1,2}):(\d{2})"#

    static func parse(_ text: String) -> (blocks: [ClassBlock], warnings: [String]) {
        var blocks: [ClassBlock] = []
        var warnings: [String] = []
        var day = 0

        for line in lines(of: text) {
            let folded = line.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
                .trimmingCharacters(in: CharacterSet(charactersIn: ": "))
            if let found = days[folded] {
                day = found
                continue
            }
            if day == 0 {
                warnings.append("Falta el día antes de «\(line)».")
                continue
            }

            var times: [String]
            var rest = ""
            if let match = groups("^receso\\s+" + range + "$", line) {
                times = Array(match[1...4])
                rest = "receso"
            } else if let match = groups("^" + range + "\\s*(.*)$", line) {
                times = Array(match[1...4])
                rest = match[5].trimmingCharacters(in: .whitespaces)
            } else {
                warnings.append("No entendí «\(line)».")
                continue
            }

            let start = "\(Int(times[0]) ?? 0):\(times[1])"
            let end = "\(Int(times[2]) ?? 0):\(times[3])"
            if ClassBlock.minutes(end) <= ClassBlock.minutes(start) {
                warnings.append("La hora final no es posterior en «\(line)».")
                continue
            }

            var block = ClassBlock(day: day, order: blocks.filter { $0.day == day }.count, start: start, end: end)
            if rest.lowercased().contains("receso") {
                block.isBreak = true
            } else {
                var subject = rest
                // Último « - »: el nombre de la materia puede llevar otro.
                if let separator = rest.range(of: " - ", options: .backwards) {
                    subject = String(rest[..<separator.lowerBound])
                    block.teacher = String(rest[separator.upperBound...]).trimmingCharacters(in: .whitespaces)
                }
                (block.subject, block.room) = splitRoom(subject.trimmingCharacters(in: .whitespaces))
                if block.subject.isEmpty {
                    warnings.append("Falta la materia en «\(line)».")
                    continue
                }
            }
            blocks.append(block)
        }
        return (blocks, warnings)
    }

    /// Separa también el texto pegado sin saltos de línea.
    private static func lines(of text: String) -> [String] {
        var normalized = text.replacingOccurrences(of: "\r", with: "")
        for dash in ["‑", "–", "—", "−"] {
            normalized = normalized.replacingOccurrences(of: dash, with: "-")
        }
        normalized = normalized.replacingOccurrences(of: "(" + range.replacingOccurrences(of: "(", with: "(?:") + ")",
                                                     with: "\n$1", options: .regularExpression)
        var result: [String] = []
        for raw in normalized.components(separatedBy: "\n") {
            let line = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if line.isEmpty { continue }
            let bare = groups("^" + range + "$", line) != nil
            if bare, let last = result.last, last.lowercased().hasSuffix("receso") {
                result[result.count - 1] = last + " " + line
            } else {
                result.append(line)
            }
        }
        return result
    }

    /// Salón al final: «(A-101)», «Aula 204», «Lab. 1». Exige un número.
    private static func splitRoom(_ subject: String) -> (String, String) {
        if let match = groups(#"^(.*?)\s*\(([^()]*\d[^()]*)\)$"#, subject) {
            return (match[1], match[2])
        }
        if let match = groups(#"^(.*?)\s*\b(aula|sal[oó]n|lab|laboratorio)\b\.?\s+(.*\d.*)$"#, subject) {
            return (match[1], "\(match[2]) \(match[3])")
        }
        return (subject, "")
    }

    private static func groups(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        var result: [String] = []
        for index in 0..<match.numberOfRanges {
            if let range = Range(match.range(at: index), in: text) {
                result.append(String(text[range]))
            } else {
                result.append("")
            }
        }
        return result
    }
}
