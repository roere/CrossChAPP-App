import CoreLocation
import Darwin
import Flutter
import UIKit

/// Keeps the existing technical channel names compatible with the shared Dart app.
final class CrossChAPPPlatform: NSObject, FlutterStreamHandler, CLLocationManagerDelegate, UIDocumentPickerDelegate {
  private let storage = DispatchQueue(label: "de.koenigsforst.crosschapp.storage")
  private var vault: CrossChAPPVault?
  private let location = CLLocationManager()
  private var channels: [FlutterMethodChannel] = []
  private var events: FlutterEventChannel?
  private var sink: FlutterEventSink?
  private var permissionResult: FlutterResult?
  private var observers: [NSObjectProtocol] = []
  private var hasSession = false
  private let discovery = CrossChAPPDiscovery()
  private let presenter: () -> UIViewController?
  private var chapterDocument: (url: URL, result: FlutterResult)?

  init(messenger: FlutterBinaryMessenger, presenter: @escaping () -> UIViewController?) {
    self.presenter = presenter
    super.init()
    location.delegate = self
    location.desiredAccuracy = kCLLocationAccuracyBest
    location.distanceFilter = kCLDistanceFilterNone
    register("members", messenger: messenger, handler: members)
    register("location", messenger: messenger, handler: locationCall)
    register("updates", messenger: messenger, handler: updates)
    register("contacts", messenger: messenger, handler: contacts)
    register("translations", messenger: messenger) { [weak self] call, result in
      guard call.method == "notification" else { result(FlutterMethodNotImplemented); return }
      self?.discovery.translations(call.arguments, result: result)
    }
    register("member_search", messenger: messenger) { [weak self] call, result in
      self?.discovery.handle(call, result: result, presenter: presenter)
    }
    register("local_bluetooth", messenger: messenger) { call, result in
      if call.method == "status" { result("unsupported") }
      else if call.method == "stop" { result(nil) }
      else { result(FlutterError(code: "unsupported", message: nil, details: nil)) }
    }
    let positions = FlutterEventChannel(name: "de.koenigsforst.bni_app/positions", binaryMessenger: messenger)
    positions.setStreamHandler(self); events = positions
    observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
      object: nil, queue: .main) { [weak self] _ in
        self?.location.stopUpdatingLocation(); self?.discovery.foreground = false
      })
    observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
      object: nil, queue: .main) { [weak self] _ in
        self?.discovery.foreground = true; self?.startLocationIfAllowed()
      })
  }

  private func register(_ suffix: String, messenger: FlutterBinaryMessenger,
    handler: @escaping FlutterMethodCallHandler) {
    let channel = FlutterMethodChannel(name: "de.koenigsforst.bni_app/" + suffix, binaryMessenger: messenger)
    channel.setMethodCallHandler(handler); channels.append(channel)
  }

  private func members(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let methods = ["read", "write", "clear", "readPhoto", "writePhoto", "readLogin", "writeLogin", "clearLogin", "encounters"]
    guard methods.contains(call.method) else { result(FlutterMethodNotImplemented); return }
    let args = call.arguments as? [String: Any] ?? [:]
    if call.method == "clear" { hasSession = false; discovery.setSession(nil) }
    storage.async { [weak self] in
      guard let self = self else { return }
      do {
        if self.vault == nil { self.vault = try CrossChAPPVault() }
        guard let vault = self.vault else { throw CrossChAPPError.unavailable }
        var value: Any?; var sessionValue: String?; var sessionChanged = false
        switch call.method {
        case "encounters":
          guard let account = args["account"] as? String, let operation = args["operation"] as? String else { throw CrossChAPPError.invalid }
          let saved = try vault.read()
          let json = saved.flatMap { $0.data(using: .utf8) }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
          let currentAccount = (json?["session"] as? [String: Any])?["account_id"] as? String
          value = try vault.encounters(account: account, operation: operation, arguments: args, currentAccount: currentAccount)
        case "read": sessionValue = try vault.read(); value = sessionValue; sessionChanged = true
        case "write":
          guard let state = args["value"] as? String, let keys = args["photoKeys"] as? [String] else { throw CrossChAPPError.invalid }
          try vault.write(state, photoKeys: keys); sessionValue = state; sessionChanged = true
        case "clear": try vault.clear(); sessionChanged = true
        case "readPhoto":
          guard let key = args["key"] as? String else { throw CrossChAPPError.invalid }
          value = try vault.readPhoto(key).map { FlutterStandardTypedData(bytes: $0) }
        case "writePhoto":
          guard let key = args["key"] as? String, let bytes = args["bytes"] as? FlutterStandardTypedData else { throw CrossChAPPError.invalid }
          try vault.writePhoto(key, bytes: bytes.data)
        case "readLogin": value = try vault.readLogin()
        case "writeLogin":
          guard let value = args["value"] as? String else { throw CrossChAPPError.invalid }
          try vault.writeLogin(value)
        case "clearLogin": try vault.clearLogin()
        default: throw CrossChAPPError.invalid
        }
        DispatchQueue.main.async {
          if sessionChanged { self.hasSession = self.discovery.setSession(sessionValue) }
          result(value)
        }
      } catch {
        DispatchQueue.main.async { result(FlutterError(code: "member_storage_unavailable", message: nil, details: nil)) }
      }
    }
  }

  private func access() -> String {
    guard CLLocationManager.locationServicesEnabled() else { return "disabled" }
    switch location.authorizationStatus {
    case .authorizedAlways, .authorizedWhenInUse: return "granted"
    case .denied, .restricted: return "deniedForever"
    case .notDetermined: return "denied"
    @unknown default: return "unavailable"
    }
  }
  private func startLocationIfAllowed() {
    if sink != nil && access() == "granted" && UIApplication.shared.applicationState == .active {
      location.startUpdatingLocation()
    }
  }
  private func locationCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "status": result(access())
    case "elapsedRealtimeNanos": result(NSNumber(value: clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)))
    case "requestPermission":
      if location.authorizationStatus != .notDetermined { result(access()); return }
      guard permissionResult == nil else { result(FlutterError(code: "request_pending", message: nil, details: nil)); return }
      permissionResult = result; location.requestWhenInUseAuthorization()
    case "openAppSettings", "openLocationSettings": open(UIApplication.openSettingsURLString, result: result)
    case "openAttribution": open("https://www.openstreetmap.org/copyright", result: result)
    default: result(FlutterMethodNotImplemented)
    }
  }
  private func open(_ address: String, result: @escaping FlutterResult) {
    guard let url = URL(string: address) else { result(false); return }
    UIApplication.shared.open(url, options: [:]) { result($0) }
  }
  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    if access() == "granted" { startLocationIfAllowed() }
    else { events(FlutterError(code: access(), message: nil, details: nil)) }
    return nil
  }
  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    location.stopUpdatingLocation(); sink = nil; return nil
  }
  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    permissionResult?(access()); permissionResult = nil; startLocationIfAllowed()
  }
  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    let wallNow = Date().timeIntervalSince1970
    let monotonicNow = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
    for fix in locations {
      let age = wallNow - fix.timestamp.timeIntervalSince1970
      guard CLLocationCoordinate2DIsValid(fix.coordinate), fix.horizontalAccuracy.isFinite,
        fix.horizontalAccuracy >= 0, age >= 0, age <= 120 else { continue }
      let ageNanos = UInt64(ceil(age * 1_000_000_000))
      guard monotonicNow > ageNanos else { continue }
      sink?(["latitude": fix.coordinate.latitude, "longitude": fix.coordinate.longitude,
        "accuracy": fix.horizontalAccuracy, "timestamp": Int64(fix.timestamp.timeIntervalSince1970 * 1000),
        "elapsedRealtimeNanos": NSNumber(value: monotonicNow - ageNanos)])
    }
  }
  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    if (error as? CLError)?.code == .denied { sink?(FlutterError(code: access(), message: nil, details: nil)) }
  }

  private func updates(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "installedVersion":
      guard let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
        let number = Int(build), number > 0 else { result(nil); return }
      result(["versionName": name, "versionCode": number])
    case "loadDownloadAddress": result(args["defaultAddress"] as? String)
    case "installedPublication", "check", "cached", "configure", "dismiss": result(nil)
    case "saveDownloadAddress": result(FlutterError(code: "unsupported", message: nil, details: nil))
    case "openUpdate": result(false)
    default: result(FlutterMethodNotImplemented)
    }
  }

  private func contacts(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard hasSession && !discovery.blocked else { result(false); return }
    let args = call.arguments as? [String: Any] ?? [:]
    if ["saveContactVcard", "shareContactVcard"].contains(call.method) {
      guard Set(args.keys) == ["document"], let value = args["document"] as? String,
        let document = value.data(using: .utf8), document.count <= 1024 * 1024,
        value.hasPrefix("BEGIN:VCARD\r\nVERSION:3.0\r\n"), value.hasSuffix("END:VCARD\r\n"), !value.contains("\0"),
        let host = presenter(), host.presentedViewController == nil, chapterDocument == nil else {
        result(FlutterError(code: "contact_save_unavailable", message: nil, details: nil)); return
      }
      do {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CrossChAPP-contact-import", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = folder.appendingPathComponent(UUID().uuidString + ".vcf")
        try document.write(to: file, options: [.atomic, .completeFileProtection])
        if call.method == "shareContactVcard" {
          let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
          share.popoverPresentationController?.sourceView = host.view
          share.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: file) }
          host.present(share, animated: true) { result("opened") }
        } else {
          chapterDocument = (file, result)
          let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
          picker.delegate = self
          host.present(picker, animated: true)
        }
      } catch { result(FlutterError(code: "contact_save_unavailable", message: nil, details: nil)) }
      return
    }
    if call.method == "exportChapter" { exportChapter(args, result: result); return }
    if ["email", "whatsapp", "signal"].contains(call.method) {
      let field = call.method == "email" ? "email" : "phone"
      guard Set(args.keys) == [field], let raw = args[field] as? String,
        raw.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { result(false); return }
      let address = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      let url: URL?
      if call.method == "email" {
        guard address.count <= 254,
          address.range(of: #"^[^@\s<>,;:]+@[^@\s<>,;:]+$"#, options: .regularExpression) != nil else { result(false); return }
        var components = URLComponents()
        components.scheme = "mailto"
        // Encode ?, # and % as mailbox data, never as additional recipients/headers.
        components.percentEncodedPath = address.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@._+-")) ?? ""
        url = components.url
      } else {
        guard address.range(of: #"^\+[1-9][0-9]{5,14}$"#, options: .regularExpression) != nil else { result(false); return }
        url = call.method == "whatsapp"
          ? URL(string: "https://wa.me/" + String(address.dropFirst()))
          : URL(string: "https://signal.me/#p/" + address)
      }
      guard let url else { result(false); return }
      // Chat destinations are opened only by an installed app, never a web fallback.
      let options: [UIApplication.OpenExternalURLOptionsKey: Any] = call.method == "email" ? [:] : [.universalLinksOnly: true]
      UIApplication.shared.open(url, options: options) { result($0) }; return
    }
    if call.method == "dial" {
      guard Set(args.keys) == ["phone"], let phone = args["phone"] as? String,
        !phone.isEmpty, phone.count <= 512, phone.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
        phone.rangeOfCharacter(from: .decimalDigits) != nil else { result(false); return }
      // Only dialable characters enter the telephone URL; no arbitrary URL schemes.
      let number = phone.filter { "+0123456789()- .".contains($0) }
      guard let url = URL(string: "tel:" + number.replacingOccurrences(of: " ", with: "")) else { result(false); return }
      UIApplication.shared.open(url, options: [:]) { result($0) }; return
    }
    guard call.method == "insert" else { result(FlutterMethodNotImplemented); return }
    let fields = Set(["name", "company", "phone", "email", "website", "profileUrl", "street", "postalCode", "city", "country", "notes", "photo"])
    guard Set(args.keys).isSubset(of: fields), let name = args["name"] as? String, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      args.filter({ $0.key != "photo" }).values.allSatisfy({ $0 is NSNull || ($0 as? String).map { $0.utf8.count <= 32768 && !$0.contains("\0") } == true }),
      let host = presenter(), host.presentedViewController == nil else { result(false); return }
    do {
      var photo: Data?
      if let image = args["photo"] as? FlutterStandardTypedData {
        guard image.data.count <= 2 * 1024 * 1024 else { throw CrossChAPPError.invalid }
        if let decoded = UIImage(data: image.data), decoded.size.width <= 4096, decoded.size.height <= 4096 { photo = image.data }
      }
      let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CrossChAPP-contact-import", isDirectory: true)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
      for old in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).dropLast(15) { try? FileManager.default.removeItem(at: old) }
      let file = folder.appendingPathComponent(UUID().uuidString + ".vcf")
      let fields = args.compactMapValues { $0 as? String }
      try CrossChAPPVCard.encode(fields, photo: photo).write(to: file, options: [.atomic, .completeFileProtection])
      let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
      share.popoverPresentationController?.sourceView = host.view
      share.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: file) }
      host.present(share, animated: true) { result(true) }
    } catch { result(FlutterError(code: "contact_import_unavailable", message: nil, details: nil)) }
  }

  private func exportChapter(_ args: [String: Any], result: @escaping FlutterResult) {
    let names = Set(["name", "company", "phone", "email", "website", "profileUrl", "street", "postalCode", "city", "country", "notes", "photo"])
    guard Set(args.keys) == ["chapterName", "mode", "contacts"],
      let chapter = args["chapterName"] as? String, !chapter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      chapter.utf8.count <= 512, chapter.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
      let mode = args["mode"] as? String, ["import", "save"].contains(mode),
      let contacts = args["contacts"] as? [[String: Any]], !contacts.isEmpty, contacts.count <= 2000,
      let host = presenter(), host.presentedViewController == nil, chapterDocument == nil else {
      result(FlutterError(code: "chapter_export_unavailable", message: nil, details: nil)); return
    }
    do {
      var document = Data()
      for contact in contacts {
        guard Set(contact.keys).isSubset(of: names), let name = contact["name"] as? String,
          !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          contact.filter({ $0.key != "photo" }).values.allSatisfy({
            $0 is NSNull || ($0 as? String).map { $0.utf8.count <= 32768 && !$0.contains("\0") } == true
          }) else { throw CrossChAPPError.invalid }
        var photo: Data?
        if let image = contact["photo"] as? FlutterStandardTypedData {
          guard image.data.count <= 2 * 1024 * 1024 else { throw CrossChAPPError.invalid }
          if let decoded = UIImage(data: image.data), decoded.size.width <= 4096, decoded.size.height <= 4096 { photo = image.data }
        } else if let value = contact["photo"], !(value is NSNull) { throw CrossChAPPError.invalid }
        let card = CrossChAPPVCard.encode(contact.compactMapValues { $0 as? String }, photo: photo)
        guard document.count + card.count <= 16 * 1024 * 1024 else { throw CrossChAPPError.invalid }
        document.append(card)
      }
      let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CrossChAPP-contact-import", isDirectory: true)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      let file = folder.appendingPathComponent(UUID().uuidString + ".vcf")
      try document.write(to: file, options: [.atomic, .completeFileProtection])
      if mode == "save" {
        chapterDocument = (file, result)
        let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
        picker.delegate = self
        host.present(picker, animated: true)
      } else {
        let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        share.popoverPresentationController?.sourceView = host.view
        share.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: file) }
        host.present(share, animated: true) { result("opened") }
      }
    } catch { result(FlutterError(code: "chapter_export_unavailable", message: nil, details: nil)) }
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    finishChapterDocument(urls.isEmpty ? "cancelled" : "saved")
  }
  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finishChapterDocument("cancelled")
  }
  private func finishChapterDocument(_ value: String) {
    guard let pending = chapterDocument else { return }
    chapterDocument = nil
    try? FileManager.default.removeItem(at: pending.url)
    pending.result(value)
  }

  deinit {
    if let pending = chapterDocument {
      try? FileManager.default.removeItem(at: pending.url)
      pending.result(FlutterError(code: "closed", message: nil, details: nil))
    }
    observers.forEach(NotificationCenter.default.removeObserver)
    channels.forEach { $0.setMethodCallHandler(nil) }; events?.setStreamHandler(nil)
    location.stopUpdatingLocation()
  }
}
