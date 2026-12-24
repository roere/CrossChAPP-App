import Foundation

/// A selected contact only; the system recipient handles confirmation/import.
/// Notes stay in the document without requesting access to the user's contacts.
enum CrossChAPPVCard {
  private static func escaped(_ value: String) -> String {
    value.replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
      .replacingOccurrences(of: "\n", with: "\\n")
      .replacingOccurrences(of: ";", with: "\\;")
      .replacingOccurrences(of: ",", with: "\\,")
  }
  static func encode(_ fields: [String: String], photo: Data?) -> Data {
    var lines = ["BEGIN:VCARD", "VERSION:3.0", "FN:" + escaped(fields["name"] ?? ""),
      "N:;" + escaped(fields["name"] ?? "") + ";;;"]
    for (field, property) in [("company", "ORG"), ("phone", "TEL;TYPE=WORK,VOICE"),
      ("email", "EMAIL;TYPE=WORK"), ("website", "URL"), ("profileUrl", "URL"), ("notes", "NOTE")] {
      if let value = fields[field], !value.isEmpty { lines.append(property + ":" + escaped(value)) }
    }
    let address = ["", "", fields["street"] ?? "", fields["city"] ?? "", "", fields["postalCode"] ?? "", fields["country"] ?? ""]
    if address.contains(where: { !$0.isEmpty }) { lines.append("ADR;TYPE=WORK:" + address.map(escaped).joined(separator: ";")) }
    if let photo = photo, !photo.isEmpty { lines.append("PHOTO;ENCODING=b:" + photo.base64EncodedString()) }
    lines.append("END:VCARD")
    var output = ""
    for line in lines {
      var column = 0
      for scalar in line.unicodeScalars {
        let value = String(scalar); let size = value.utf8.count
        if column + size > 75 { output += "\r\n "; column = 1 }
        output += value; column += size
      }
      output += "\r\n"
    }
    return Data(output.utf8)
  }
}
