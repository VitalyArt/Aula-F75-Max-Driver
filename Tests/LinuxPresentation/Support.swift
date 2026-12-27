import Foundation

enum L10n {
    private static let strings: [String: String] = {
        let url = URL(fileURLWithPath: "Sources/AulaLinuxApp/Resources/en.lproj/Localizable.strings")
        guard let data = try? Data(contentsOf: url),
              let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
        else { return [:] }
        return values
    }()

    static func text(_ key: String) -> String {
        key.hasPrefix("guide.") ? strings[key] ?? key : key
    }
}

@_cdecl("aula_linux_localized_string")
func testLocalizedString(_ key: UnsafePointer<CChar>, _ output: UnsafeMutablePointer<CChar>?, _ capacity: Int32) {
    writeCString(L10n.text(String(cString: key)), to: output, capacity: capacity)
}

func writeCString(_ message: String, to buffer: UnsafeMutablePointer<CChar>?, capacity: Int32) {
    guard let buffer, capacity > 0 else { return }
    let bytes = Array(message.utf8.prefix(Int(capacity) - 1))
    for (i, byte) in bytes.enumerated() { buffer[i] = CChar(bitPattern: byte) }
    buffer[bytes.count] = 0
}
