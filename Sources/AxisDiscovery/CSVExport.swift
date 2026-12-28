import Foundation

/// The device list as a CSV file for Numbers and Excel. Holds nothing about logins.
enum CSVExport {
    static let header = ["Name", "IP Address", "Model", "Type", "Serial", "MAC Address", "Firmware", "Found via"]

    /// Excel splits a CSV file at ";" where the comma is the decimal separator, and at "," elsewhere.
    /// Excel for Mac goes by the language's own region: with English (US) and the region set to Sweden it splits at ",".
    static func separator(for locale: Locale) -> Unicode.Scalar {
        var used = locale
        if let region = locale.language.region, region != locale.region {
            var components = Locale.Components(locale: locale)
            components.region = nil
            used = Locale(components: components)
        }
        return used.decimalSeparator == "," ? ";" : ","
    }

    /// Devices in the given order. UTF-8 with a byte order mark, without which Excel garbles non-English letters.
    static func data(for devices: [Device], locale: Locale = .current) -> Data {
        let separator = separator(for: locale)
        let rows = [header] + devices.map { device in
            [device.name, device.ip, device.model, device.deviceType,
             device.serial, device.mac, device.firmware, device.sourceText]
        }
        let text = rows.map { row in
            row.map { quoted(harmless($0, separator: separator)) }.joined(separator: String(separator)) + "\r\n"
        }.joined()
        return Data(("\u{FEFF}" + text).utf8)
    }

    /// Always quoted, so that separators and line breaks stay inside their cell.
    private static func quoted(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\"", with: "\"\"", options: .literal) + "\""
    }

    /// Values come from the network. An apostrophe in front stops a spreadsheet from running one as a formula.
    /// The same goes for the text after a tab, or after the separator that this file does not use:
    /// a spreadsheet set up for that one may start a new cell there.
    private static func harmless(_ value: String, separator: Unicode.Scalar) -> String {
        let other: Unicode.Scalar = separator == "," ? ";" : ","
        // The full-width forms count as formula signs in some language versions of Excel.
        let signs: Set<Unicode.Scalar> = ["=", "+", "-", "@", "\u{FF1D}", "\u{FF0B}", "\u{FF0D}", "\u{FF20}"]
        var result = String.UnicodeScalarView()
        var atCellStart = true
        for (index, scalar) in value.unicodeScalars.enumerated() {
            if atCellStart, signs.contains(scalar) {
                result.append("'")
            } else if index == 0, scalar == "\t" || scalar == "\r" || scalar == "\n" {
                result.append("'")
            }
            result.append(scalar)
            if scalar == other || scalar == "\t" {
                atCellStart = true
            } else if !scalar.properties.isWhitespace {
                atCellStart = false
            }
        }
        return String(result)
    }
}
