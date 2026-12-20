import Foundation

package func repr(_ text: String) -> String {
    quoted(text, bytes: false)
}

package func repr(_ data: Data) -> String {
    "b" + quoted(String(String.UnicodeScalarView(data.map { Unicode.Scalar($0) })), bytes: true)
}

private func quoted(_ text: String, bytes: Bool) -> String {
    let quote: Unicode.Scalar = text.utf8.contains(39) && !text.utf8.contains(34) ? "\"" : "'"
    var result = String(quote)
    for scalar in text.unicodeScalars {
        switch scalar {
        case quote, "\\": result += "\\" + String(scalar)
        case "\t": result += "\\t"
        case "\n": result += "\\n"
        case "\r": result += "\\r"
        case " ": result += " "
        default:
            let nonprinting: Bool
            switch scalar.properties.generalCategory {
            case .control, .format, .surrogate, .privateUse, .unassigned, .spaceSeparator, .lineSeparator, .paragraphSeparator:
                nonprinting = true
            default: nonprinting = bytes && scalar.value >= 127
            }
            if nonprinting {
                let value = scalar.value
                result += String(format: value <= 255 ? "\\x%02x" : value <= 65535 ? "\\u%04x" : "\\U%08x", value)
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
    }
    return result + String(quote)
}
