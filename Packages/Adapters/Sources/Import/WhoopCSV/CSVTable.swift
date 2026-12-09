import Foundation

/// A parsed CSV file: a header row and data rows. Handles quoted fields, doubled quotes,
/// commas and line breaks inside quotes, CRLF line ends and a leading byte-order mark.
struct CSVTable: Equatable {
    var headers: [String]
    var rows: [[String]]

    init(text: String) {
        var records: [[String]] = []
        var record: [String] = []
        var field = ""
        var inQuotes = false
        var characters = Substring(text).drop { $0 == "\u{FEFF}" }[...]
        func endField() {
            record.append(field)
            field = ""
        }
        func endRecord() {
            endField()
            if record.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                records.append(record)
            }
            record = []
        }
        while let character = characters.popFirst() {
            if inQuotes {
                if character == "\"" {
                    if characters.first == "\"" {
                        field.append("\"")
                        characters.removeFirst()
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(character)
                }
            } else if character == "\"" {
                inQuotes = true
            } else if character == "," {
                endField()
            } else if character.isNewline {
                endRecord()
            } else {
                field.append(character)
            }
        }
        if !field.isEmpty || !record.isEmpty { endRecord() }
        headers = (records.first ?? []).map { $0.trimmingCharacters(in: .whitespaces) }
        rows = Array(records.dropFirst())
    }

    /// Index of the first column whose header contains every one of `words`, ignoring case.
    func column(containing words: String...) -> Int? {
        headers.firstIndex { header in
            let lowered = header.lowercased()
            return words.allSatisfy { lowered.contains($0) }
        }
    }

    /// The trimmed value of a column in a row, or nil when the column or the value is missing.
    func value(_ column: Int?, in row: [String]) -> String? {
        guard let column, row.indices.contains(column) else { return nil }
        let text = row[column].trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    func number(_ column: Int?, in row: [String]) -> Double? {
        value(column, in: row).flatMap(Double.init)
    }
}
