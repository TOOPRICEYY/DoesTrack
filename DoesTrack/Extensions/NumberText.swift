import Foundation

/// Reads and writes the numbers people type. `Double(_:)` alone rejects the
/// comma used as a decimal separator in many regions, and grouped text such
/// as "5,000" cannot be read back.
enum NumberText {
    /// Nil when the text isn't a number, or is ambiguous enough that guessing
    /// could change a dose by a factor of 1,000.
    static func parse(_ text: String, locale: Locale = .current) -> Double? {
        var cleaned = ""
        for character in text where !character.isWhitespace {
            if let digit = character.wholeNumberValue, character.isNumber {
                cleaned += String(digit)
            } else if character == "\u{066B}" {
                cleaned += ","
            } else if ",.-".contains(character) {
                cleaned.append(character)
            } else {
                return nil
            }
        }

        let hasComma = cleaned.contains(",")
        let hasPeriod = cleaned.contains(".")

        if hasComma && hasPeriod {
            // The last separator is the decimal one: "1,250.5" or "1.250,5".
            let decimal: Character = cleaned.lastIndex(of: ",")! > cleaned.lastIndex(of: ".")! ? "," : "."
            let grouping: Character = decimal == "," ? "." : ","
            guard cleaned.range(of: "^-?[1-9][0-9]{0,2}(\\\(grouping)[0-9]{3})+\\\(decimal)[0-9]+$", options: .regularExpression) != nil else { return nil }
            cleaned.removeAll { $0 == grouping }
        } else if hasComma || hasPeriod {
            let separator = hasComma ? "," : "."
            let localeDecimal = (locale.decimalSeparator ?? ".") == "." ? "." : ","
            if separator != localeDecimal,
               cleaned.range(of: "^-?[1-9][0-9]{0,2}(\\\(separator)[0-9]{3})+$", options: .regularExpression) != nil {
                // "5,000" is five thousand in the US. "5.000" in a comma
                // region could be meant either way, so it isn't accepted.
                guard separator == "," else { return nil }
                cleaned.removeAll { $0 == "," }
            }
        }

        guard let value = Double(cleaned.replacingOccurrences(of: ",", with: ".")), value.isFinite else { return nil }
        return value
    }

    /// Text for an editable field: no grouping, so it always parses back.
    static func field(_ value: Double, maxFractionDigits: Int = 4, locale: Locale = .current) -> String {
        let text = stored(value, maxFractionDigits: maxFractionDigits)
        return (locale.decimalSeparator ?? ".") == "." ? text : text.replacingOccurrences(of: ".", with: ",")
    }

    /// Region-independent text for saved data.
    static func stored(_ value: Double, maxFractionDigits: Int = 4) -> String {
        value.formatted(
            .number.precision(.fractionLength(0...maxFractionDigits)).grouping(.never).locale(Locale(identifier: "en_US_POSIX"))
        )
    }
}
