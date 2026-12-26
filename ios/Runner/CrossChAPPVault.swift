import CryptoKit
import Foundation
import Security

enum CrossChAPPError: Error { case invalid, unavailable }

/// Device-bound keys, authenticated encryption and no plaintext fallback.
/// All callers use the platform bridge's single storage queue.
final class CrossChAPPVault {
  private let root: URL
  private var allowed: Set<String> = []
  private var loaded = false
  private let service: String

  init(directory: URL? = nil, keychainService: String = "de.koenigsforst.crosschapp.vault.v1") throws {
    service = keychainService
    if let directory = directory { root = directory }
    else {
      root = try FileManager.default.url(for: .applicationSupportDirectory,
        in: .userDomainMask, appropriateFor: nil, create: true)
        .appendingPathComponent("CrossChAPP-private-v1", isDirectory: true)
    }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700, .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
    var folder = root
    var values = URLResourceValues(); values.isExcludedFromBackup = true
    try folder.setResourceValues(values)
  }

  private func query(_ name: String) -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: service, kSecAttrAccount as String: name,
     kSecAttrSynchronizable as String: false]
  }

  private func key(_ name: String) throws -> SymmetricKey {
    var request = query(name)
    request[kSecReturnData as String] = true
    request[kSecMatchLimit as String] = kSecMatchLimitOne
    var value: CFTypeRef?
    let status = SecItemCopyMatching(request as CFDictionary, &value)
    if status == errSecSuccess, let bytes = value as? Data, bytes.count == 32 {
      return SymmetricKey(data: bytes)
    }
    guard status == errSecItemNotFound else { throw CrossChAPPError.unavailable }
    let fresh = SymmetricKey(size: .bits256)
    var item = query(name)
    item[kSecValueData as String] = fresh.withUnsafeBytes { Data($0) }
    item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
      throw CrossChAPPError.unavailable
    }
    return fresh
  }

  private func removeKey(_ name: String) throws {
    let status = SecItemDelete(query(name) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw CrossChAPPError.unavailable
    }
  }

  private func file(_ name: String) -> URL { root.appendingPathComponent(name) }
  private func encrypted(_ name: String, keyName: String, limit: Int) throws -> Data? {
    let url = file(name)
    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
    guard size <= limit + 28 else { throw CrossChAPPError.invalid }
    let sealed = try AES.GCM.SealedBox(combined: Data(contentsOf: url))
    return try AES.GCM.open(sealed, using: key(keyName), authenticating: Data(name.utf8))
  }

  private func writeEncrypted(_ data: Data, name: String, keyName: String) throws {
    let sealed = try AES.GCM.seal(data, using: key(keyName), authenticating: Data(name.utf8))
    guard let bytes = sealed.combined else { throw CrossChAPPError.unavailable }
    try bytes.write(to: file(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file(name).path)
  }

  func read() throws -> String? {
    loaded = true; allowed = []
    guard let data = try encrypted("state.bin", keyName: "members", limit: 8 * 1024 * 1024) else { return nil }
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let value = object["value"] as? String, let keys = object["photoKeys"] as? [String],
      keys.count <= 10000, keys.allSatisfy({ $0.utf8.count <= 65536 }) else { throw CrossChAPPError.invalid }
    allowed = Set(keys)
    return value
  }

  func write(_ value: String, photoKeys: [String]) throws {
    guard value.utf8.count <= 6 * 1024 * 1024, photoKeys.count <= 10000,
      photoKeys.allSatisfy({ $0.utf8.count <= 65536 }) else { throw CrossChAPPError.invalid }
    let data = try JSONSerialization.data(withJSONObject: ["value": value, "photoKeys": photoKeys])
    guard data.count <= 8 * 1024 * 1024 else { throw CrossChAPPError.invalid }
    try writeEncrypted(data, name: "state.bin", keyName: "members")
    allowed = Set(photoKeys); loaded = true
    let names = Set(allowed.map(photoName))
    for url in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
      where url.lastPathComponent.hasPrefix("p_") && !names.contains(url.lastPathComponent) {
      try FileManager.default.removeItem(at: url)
    }
  }

  func clear() throws {
    // Destroy the member key first; saved optional login has its own key.
    try removeKey("members"); allowed = []; loaded = true
    for url in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
      where url.lastPathComponent == "state.bin" || url.lastPathComponent == "encounters.bin" || url.lastPathComponent.hasPrefix("p_") {
      try FileManager.default.removeItem(at: url)
    }
  }

  private func photoName(_ value: String) -> String {
    "p_" + SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined() + ".bin"
  }

  func readPhoto(_ name: String) throws -> Data? {
    if !loaded { _ = try read() }
    guard allowed.contains(name) else { return nil }
    return try encrypted(photoName(name), keyName: "members", limit: 2 * 1024 * 1024)
  }

  func writePhoto(_ name: String, bytes: Data) throws {
    if !loaded { _ = try read() }
    guard allowed.contains(name) else { return }
    guard bytes.count <= 2 * 1024 * 1024 else { throw CrossChAPPError.invalid }
    let current = photoName(name)
    try writeEncrypted(bytes, name: current, keyName: "members")
    let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.fileSizeKey])
      .filter { $0.lastPathComponent.hasPrefix("p_") }
    var size = try files.reduce(0) { try $0 + ($1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
    for url in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where size > 64 * 1024 * 1024 && url.lastPathComponent != current {
      let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
      try FileManager.default.removeItem(at: url); size -= bytes
    }
  }

  /// Account-bound local encounter journal. Android additionally records through
  /// its existing foreground discovery service; iOS uses foreground observations.
  func encounters(account: String, operation: String, arguments: [String: Any], currentAccount: String?) throws -> String {
    guard operation == "clear" || currentAccount == account else { throw CrossChAPPError.invalid }
    let raw = try encrypted("encounters.bin", keyName: "members", limit: 6 * 1024 * 1024)
    var state = raw.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    if operation == "clear", let savedAccount = state["account"] as? String, savedAccount != account,
      let raw = raw, let value = String(data: raw, encoding: .utf8) { return value }
    if state["account"] as? String != account {
      state = ["account": account, "enabled": false, "retention_days": 10,
        "repeat_after_absence_minutes": 10, "maximum_people": 1000, "entries": [String: Any]()]
    }
    var entries = state["entries"] as? [String: [String: Any]] ?? [:]
    let now = Int64(Date().timeIntervalSince1970 * 1000)
    if operation == "configure" {
      for (key, maximum) in [("retention_days", 365), ("repeat_after_absence_minutes", 1440), ("maximum_people", 2000)] {
        guard let n = arguments[key] as? Int, n >= 1, n <= maximum else { throw CrossChAPPError.invalid }
        state[key] = n
      }
      state["enabled"] = arguments["enabled"] as? Bool == true
      if state["enabled"] as? Bool != true { entries = [:] }
    }
    if operation == "clear" { state["enabled"] = false; entries = [:] }
    let cutoff = now - Int64(state["retention_days"] as? Int ?? 10) * 86400000
    entries = entries.filter { let seen = ($0.value["lastSeen"] as? NSNumber)?.int64Value ?? 0; return seen >= cutoff && seen <= now + 10000 }
    if state["enabled"] as? Bool == true {
      switch operation {
      case "observe":
        guard let rows = arguments["people"] as? [[String: Any]], rows.count <= 1000 else { throw CrossChAPPError.invalid }
        for row in rows {
          let id = row["memberId"] as? String, peer = row["peerId"] as? String
          guard id != nil || peer != nil, let name = row["name"] as? String, !name.isEmpty, name.count <= 8192,
            let chapter = row["chapterId"] as? String, chapter.count <= 128,
            let chapterName = row["chapterName"] as? String, chapterName.count <= 1024 else { throw CrossChAPPError.invalid }
          if let id = id, id.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) == nil { throw CrossChAPPError.invalid }
          if let peer = peer, peer.range(of: "^[a-f0-9]{64}$", options: .regularExpression) == nil { throw CrossChAPPError.invalid }
          let key = id.map { "member:" + $0 } ?? ("peer:" + (peer ?? ""))
          let oldKey = entries.first { (_, e) in (id != nil && e["memberId"] as? String == id) || (peer != nil && e["peerId"] as? String == peer) }?.key
          var entry = oldKey.flatMap { entries.removeValue(forKey: $0) } ?? ["seenAt": 0]
          let last = (entry["lastSeen"] as? NSNumber)?.int64Value ?? 0
          let repeatMeeting = entry["metAt"] == nil || now - last >= Int64(state["repeat_after_absence_minutes"] as? Int ?? 10) * 60000
          entry["key"] = key; entry["memberId"] = id as Any? ?? NSNull(); entry["peerId"] = peer as Any? ?? NSNull()
          entry["name"] = name; entry["chapterId"] = chapter; entry["chapterName"] = chapterName
          if repeatMeeting { entry["metAt"] = now }
          entry["lastSeen"] = repeatMeeting || now - last >= 30000 ? now : last
          entries[key] = entry
        }
      case "ack":
        guard let rows = arguments["entries"] as? [[String: Any]], rows.count <= 2000 else { throw CrossChAPPError.invalid }
        for row in rows {
          if let key = row["key"] as? String, let met = row["metAt"] as? NSNumber,
            let entry = entries[key], (entry["metAt"] as? NSNumber) == met { entries[key]?["seenAt"] = met }
        }
      case "profile":
        if let key = arguments["key"] as? String, let profile = arguments["profile"] as? [String: Any],
          let entry = entries[key], profile["id"] as? String == entry["memberId"] as? String {
          guard try JSONSerialization.data(withJSONObject: profile).count <= 512 * 1024 else { throw CrossChAPPError.invalid }
          entries[key]?["profile"] = profile
        }
      case "forgetProfile":
        if let key = arguments["key"] as? String { entries[key]?.removeValue(forKey: "profile") }
      case "read", "configure", "clear": break
      default: throw CrossChAPPError.invalid
      }
    }
    while entries.count > (state["maximum_people"] as? Int ?? 1000) {
      guard let key = entries.min(by: { (($0.value["lastSeen"] as? NSNumber)?.int64Value ?? 0) < (($1.value["lastSeen"] as? NSNumber)?.int64Value ?? 0) })?.key else { break }
      entries.removeValue(forKey: key)
    }
    state["entries"] = entries
    var data = try JSONSerialization.data(withJSONObject: state, options: [.sortedKeys])
    if data.count > 5 * 1024 * 1024 {
      for key in Array(entries.keys) { entries[key]?.removeValue(forKey: "profile") }
      state["entries"] = entries; data = try JSONSerialization.data(withJSONObject: state, options: [.sortedKeys])
    }
    guard data.count <= 6 * 1024 * 1024, let value = String(data: data, encoding: .utf8) else { throw CrossChAPPError.invalid }
    if data != raw { try writeEncrypted(data, name: "encounters.bin", keyName: "members") }
    return value
  }

  func readLogin() throws -> String? {
    guard let bytes = try encrypted("login.bin", keyName: "login", limit: 128 * 1024) else { return nil }
    guard let value = String(data: bytes, encoding: .utf8) else { throw CrossChAPPError.invalid }
    return value
  }
  func writeLogin(_ value: String) throws {
    guard value.utf8.count <= 128 * 1024 else { throw CrossChAPPError.invalid }
    try writeEncrypted(Data(value.utf8), name: "login.bin", keyName: "login")
  }
  func clearLogin() throws {
    try removeKey("login")
    if FileManager.default.fileExists(atPath: file("login.bin").path) { try FileManager.default.removeItem(at: file("login.bin")) }
  }
}
