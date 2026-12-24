import Foundation
import Testing
@testable import Runner

@Suite(.serialized)
struct RunnerTests {
  private func fixture(_ run: (CrossChAPPVault, URL) throws -> Void) throws {
    let id = UUID().uuidString
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CrossChAPP-test-" + id)
    let vault = try CrossChAPPVault(directory: directory, keychainService: "CrossChAPP.tests." + id)
    defer { try? vault.clear(); try? vault.clearLogin(); try? FileManager.default.removeItem(at: directory) }
    try run(vault, directory)
  }

  @Test func encryptedStateAndPhotoRoundTrip() throws {
    try fixture { vault, root in
      let state = "synthetic-private-state-0123456789"
      try vault.write(state, photoKeys: ["photo-one"])
      #expect(try vault.read() == state)
      let disk = try Data(contentsOf: root.appendingPathComponent("state.bin"))
      #expect(disk.range(of: Data(state.utf8)) == nil)
      let photo = Data([1, 2, 3, 4])
      try vault.writePhoto("photo-one", bytes: photo)
      #expect(try vault.readPhoto("photo-one") == photo)
      try vault.writePhoto("not-authorized", bytes: photo)
      #expect(try vault.readPhoto("not-authorized") == nil)
      try vault.write("next-state", photoKeys: [])
      #expect(try vault.readPhoto("photo-one") == nil)
    }
  }

  @Test func logoutPreservesOnlyExplicitlySavedLogin() throws {
    try fixture { vault, _ in
      try vault.writeLogin("synthetic-optional-login")
      try vault.write("member-state", photoKeys: [])
      try vault.clear()
      #expect(try vault.read() == nil)
      #expect(try vault.readLogin() == "synthetic-optional-login")
      try vault.clearLogin()
      #expect(try vault.readLogin() == nil)
    }
  }

  @Test func modifiedEncryptedStateFailsClosed() throws {
    try fixture { vault, root in
      try vault.write("synthetic-state", photoKeys: [])
      let url = root.appendingPathComponent("state.bin")
      var bytes = try Data(contentsOf: url); bytes[bytes.count - 1] ^= 1
      try bytes.write(to: url, options: .atomic)
      #expect(throws: (any Error).self) { try vault.read() }
    }
  }

  @Test func contactKeepsNotesUnicodePhotoAndAddress() {
    let name = String(repeating: "ÄÖÜé", count: 40)
    let text = String(decoding: CrossChAPPVCard.encode([
      "name": name, "notes": "Line one\nLine two; comma, slash\\",
      "street": "Straße 1", "city": "Köln", "postalCode": "50000", "country": "DE"
    ], photo: Data([1, 2, 3, 4])), as: UTF8.self)
    let unfolded = text.replacingOccurrences(of: "\r\n ", with: "")
    #expect(unfolded.contains("FN:" + name + "\r\n"))
    #expect(unfolded.contains("NOTE:Line one\\nLine two\\; comma\\, slash\\\\"))
    #expect(unfolded.contains("ADR;TYPE=WORK:;;Straße 1;Köln;;50000;DE"))
    #expect(unfolded.contains("PHOTO;ENCODING=b:AQIDBA=="))
    #expect(text.components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 75 })
  }
}
