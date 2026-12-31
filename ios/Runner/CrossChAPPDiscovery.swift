import CryptoKit
import Darwin
import Flutter
import Foundation
import UIKit
import UserNotifications

/// Foreground server discovery uses the shared Dart client. Unimplemented radio
/// transports report unsupported, never authenticated peers or invented positions.
final class CrossChAPPDiscovery {
  private let center = UNUserNotificationCenter.current()
  private let identifier = "crosschapp-nearby-found"
  private var account: String?
  private var token: String?
  private var seen: [String: UInt64] = [:]
  private var seenAccount: String?
  var foreground = true
  private(set) var blocked = false
  private var root: URL?
  private(set) var minimumSeconds: UInt64 = 600

  init() {
    do {
      var folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
        appropriateFor: nil, create: true).appendingPathComponent("CrossChAPP-settings-v1", isDirectory: true)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700, .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
      var values = URLResourceValues(); values.isExcludedFromBackup = true
      try folder.setResourceValues(values); root = folder
      if let url = Bundle.main.url(forResource: "crosschapp-config", withExtension: "json"),
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
        let config = json["nearby_notifications"] as? [String: Any],
        let seconds = config["minimum_interval_seconds"] as? Int, (60...86400).contains(seconds) {
        minimumSeconds = UInt64(seconds)
      }
    } catch { root = nil }
  }

  @discardableResult func setSession(_ raw: String?) -> Bool {
    let previous = account
    account = nil; token = nil
    if let raw = raw, let bytes = raw.data(using: .utf8),
      let state = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
      state["version"] as? Int == 1, state["server"] as? String == "https://it.roederstein.de",
      let session = state["session"] as? [String: Any], let id = session["account_id"] as? String,
      id.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil,
      let secret = session["token"] as? String,
      secret.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil {
      account = id; token = secret
    }
    blocked = (try? read("settings.json")["blocked"] as? String) == fingerprint()
    if account == nil || previous != account { cancel(); seen = [:]; seenAccount = nil }
    return account != nil
  }

  private func fingerprint() -> String? {
    token.map { SHA256.hash(data: Data($0.utf8)).map { String(format: "%02x", $0) }.joined() }
  }
  private func read(_ name: String) throws -> [String: Any] {
    guard let root = root else { throw CrossChAPPError.unavailable }
    let url = root.appendingPathComponent(name)
    guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
    guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 131072,
      let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else { throw CrossChAPPError.invalid }
    return json
  }
  private func write(_ value: [String: Any], name: String) throws {
    guard let root = root else { throw CrossChAPPError.unavailable }
    let bytes = try JSONSerialization.data(withJSONObject: value)
    guard bytes.count <= 131072 else { throw CrossChAPPError.invalid }
    let file = root.appendingPathComponent(name)
    try bytes.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
  }

  private func choices(_ id: String) throws -> [String: Any] {
    let root = try read("settings.json")
    let accounts = root["accounts"] as? [String: [String: Any]] ?? [:]
    var value = accounts[id] ?? ["available": true, "server": false, "wifi": false, "bluetooth": false,
      "lan": false, "aware": false, "mesh": false, "google": false, "notifications": false, "betaTest": false, "strategy": "automatic"]
    let acknowledged = (root["privacyAcknowledgements"] as? [String: [String: Any]])?[id]
    if !validPrivacy(id, acknowledged) || value["betaConsentVersion"] as? String != privacyPolicyId {
      value["betaTest"] = false; value["betaConsentVersion"] = ""
    }
    return value
  }
  private let privacyPolicyId = "crosschapp-privacy-2026-12-31-v1"
  private func validPrivacy(_ id: String, _ receipt: [String: Any]?) -> Bool {
    guard let r = receipt else { return false }
    return r["account_id"] as? String == id && r["policy_id"] as? String == privacyPolicyId &&
      r["purpose"] as? String == "notice" && r["enabled"] as? Bool == true &&
      (r["document_sha256"] as? String)?.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil &&
      (r["confirmed_at"] as? String)?.hasSuffix("Z") == true && r["language"] is String
  }
  private func cancel() {
    center.removePendingNotificationRequests(withIdentifiers: [identifier])
    center.removeDeliveredNotifications(withIdentifiers: [identifier])
  }

  func translations(_ arguments: Any?, result: @escaping FlutterResult) {
    do {
      guard let args = arguments as? [String: Any], let title = args["title"] as? String,
        let text = args["text"] as? String, title.count <= 8192, text.count <= 8192 else { throw CrossChAPPError.invalid }
      var values: [String: Any] = ["title": title, "text": text]
      if let title = args["foundTitle"] as? String, let text = args["foundText"] as? String {
        guard title.count <= 8192, text.count <= 8192 else { throw CrossChAPPError.invalid }
        values["foundTitle"] = title; values["foundText"] = text
      }
      try write(values, name: "translations.json"); result(nil)
    } catch { result(FlutterError(code: "translation_invalid", message: nil, details: nil)) }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult, presenter: () -> UIViewController?) {
    do {
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "privacyAcknowledged":
        guard let id = args["accountId"] as? String, args["policyId"] as? String == privacyPolicyId else { throw CrossChAPPError.invalid }
        let root = try read("settings.json")
        result(validPrivacy(id, (root["privacyAcknowledgements"] as? [String: [String: Any]])?[id]))
      case "acknowledgePrivacy":
        guard let id = args["accountId"] as? String, id.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil,
          let receipt = args["receipt"] as? [String: Any], receipt.count == 7, validPrivacy(id, receipt) else { throw CrossChAPPError.invalid }
        var root = try read("settings.json")
        var receipts = root["privacyAcknowledgements"] as? [String: [String: Any]] ?? [:]
        guard receipts[id] != nil || receipts.count < 100 else { throw CrossChAPPError.invalid }
        receipts[id] = receipt; root["privacyAcknowledgements"] = receipts
        try write(root, name: "settings.json"); result(nil)
      case "load":
        guard let id = args["accountId"] as? String, id.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil else { throw CrossChAPPError.invalid }
        result(try choices(id))
      case "save":
        guard let id = account, args["accountId"] as? String == id else { throw CrossChAPPError.invalid }
        var saved: [String: Any] = [:]
        for field in ["available", "server", "notifications", "betaTest"] { saved[field] = args[field] as? Bool == true }
        for field in ["wifi", "bluetooth", "lan", "aware", "mesh", "google"] { saved[field] = false }
        saved["strategy"] = args["strategy"] as? String == "automatic" ? "automatic" : "parallel"
        var root = try read("settings.json")
        saved["betaConsentVersion"] = args["betaConsentVersion"] as? String ?? ""
        if saved["betaTest"] as? Bool == true {
          guard saved["betaConsentVersion"] as? String == privacyPolicyId,
            validPrivacy(id, (root["privacyAcknowledgements"] as? [String: [String: Any]])?[id]) else { throw CrossChAPPError.invalid }
        }
        var accounts = root["accounts"] as? [String: [String: Any]] ?? [:]
        guard accounts[id] != nil || accounts.count < 100 else { throw CrossChAPPError.invalid }
        accounts[id] = saved; root["accounts"] = accounts
        try write(root, name: "settings.json")
        if saved["notifications"] as? Bool != true { cancel() }
        if saved["notifications"] as? Bool == true && saved["server"] as? Bool == true {
          center.getNotificationSettings { [weak self] settings in
            guard let self = self else { return }
            if settings.authorizationStatus == .notDetermined {
              self.center.requestAuthorization(options: [.alert, .sound]) { _, _ in DispatchQueue.main.async { result(nil) } }
            } else { DispatchQueue.main.async { result(nil) } }
          }
        } else { result(nil) }
      case "reconcile":
        center.getNotificationSettings { [weak self] settings in
          DispatchQueue.main.async {
            guard let self = self else { return }
            let permitted = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional || settings.authorizationStatus == .ephemeral
            result(["running": false, "serverRunning": false, "peers": [],
              "wifiStatus": "unsupported", "bluetoothStatus": "unsupported", "lanStatus": "unsupported",
              "awareStatus": "unsupported", "meshStatus": "unsupported", "googleStatus": "unsupported",
              "supportedChannels": ["server"], "backgroundSearchSupported": false,
              "foundNotificationsSupported": true, "foundNotificationsPermitted": permitted,
              "foundNotificationMinimumSeconds": self.minimumSeconds])
          }
        }
      case "suspend":
        if let fingerprint = fingerprint() {
          var state = try read("settings.json"); state["blocked"] = fingerprint
          try write(state, name: "settings.json"); blocked = true
        }
        cancel(); result(nil)
      case "foundPeople":
        guard let account = account, args["accountId"] as? String == account,
          let people = args["people"] as? [String], people.count <= 500,
          people.allSatisfy({ $0.range(of: "^[A-Za-z0-9:_-]{1,160}$", options: .regularExpression) != nil }) else { throw CrossChAPPError.invalid }
        try offer(Set(people), account: account); result(nil)
      case "radius":
        guard let value = args["value"] as? Int, [500, 1000, 5000].contains(value) else { throw CrossChAPPError.invalid }
        var state = try read("settings.json"); state["radius"] = value; try write(state, name: "settings.json"); result(nil)
      case "markPublish", "markSearch": result(nil)
      case "openAppSettings":
        guard let url = URL(string: UIApplication.openSettingsURLString) else { result(false); return }
        UIApplication.shared.open(url, options: [:]) { result($0) }
      case "diagnostics":
        // Technical capabilities only; no supplied markers/coordinates or session values.
        guard let host = presenter(), host.presentedViewController == nil else { throw CrossChAPPError.unavailable }
        let data = try JSONSerialization.data(withJSONObject: ["schema_version": 1,
          "platform": "ios", "local_radio_implemented": false, "background_search_implemented": false,
          "minimum_notification_seconds": minimumSeconds], options: [.prettyPrinted, .sortedKeys])
        let share = UIActivityViewController(activityItems: [String(decoding: data, as: UTF8.self)], applicationActivities: nil)
        share.popoverPresentationController?.sourceView = host.view
        host.present(share, animated: true) { result(nil) }
      case "profile", "photo": result(FlutterError(code: "peer_unavailable", message: nil, details: nil))
      default: result(FlutterMethodNotImplemented)
      }
    } catch { result(FlutterError(code: "member_search_unavailable", message: nil, details: nil)) }
  }

  private func offer(_ people: Set<String>, account: String) throws {
    let settings = try choices(account)
    guard foreground, !blocked, settings["available"] as? Bool == true,
      settings["server"] as? Bool == true, settings["notifications"] as? Bool == true else { return }
    let now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1_000_000
    guard now > 0 else { return }
    if seenAccount != account { seen = [:]; seenAccount = account }
    let retention = max(600_000, minimumSeconds * 1000)
    seen = seen.filter { now >= $0.value && now - $0.value <= retention }
    let fresh = people.filter { seen[$0] == nil }
    people.forEach { seen[$0] = now }
    while seen.count > 4096 { if let oldest = seen.min(by: { $0.value < $1.value })?.key { seen.removeValue(forKey: oldest) } }
    guard !fresh.isEmpty else { return }
    let saved = try read("notification-cooldown.json")
    if let previous = saved["elapsed_ms"] as? UInt64 {
      // Unknown reboot: conservatively use elapsed-since-boot when uptime decreased.
      let elapsed = now >= previous ? now - previous : now
      guard elapsed >= minimumSeconds * 1000 else { return }
    }
    let translated = try read("translations.json")
    guard let title = translated["foundTitle"] as? String, !title.isEmpty,
      let text = translated["foundText"] as? String, !text.isEmpty else { return }
    do { try write(["elapsed_ms": now], name: "notification-cooldown.json") }
    catch { fresh.forEach { seen.removeValue(forKey: $0) }; throw error }
    let content = UNMutableNotificationContent(); content.title = title; content.body = text; content.sound = .default
    center.removeDeliveredNotifications(withIdentifiers: [identifier])
    center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
  }
}
