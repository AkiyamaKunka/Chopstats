import ImageIO
import UIKit
import UniformTypeIdentifiers
import os
import receive_sharing_intent

/// The page the share sheet opens for Chopstats. It copies the shared photos
/// into the App Group, says so the way the receive_sharing_intent plugin's app
/// side reads it (its UserDefaults keys and its ShareMedia-<bundle id> URL,
/// declared in Runner/Info.plist) and opens the app. It has nothing to show
/// for that, so it stays see-through unless the photos take long or none of
/// them could be copied. Nothing is sent from here: the app asks before a
/// photo goes to the AI service.
///
/// The plugin's own controller is not used. It never answers for a photo that
/// comes as bytes (a screenshot shared from its preview), so its empty page
/// stays up; it writes copies of the same name over each other; and it turns
/// a UIImage into a PNG, often larger than the app takes.
class ShareViewController: UIViewController {
  private var reader: SharedPhotoReader?
  /// How many videos came with the photos. They are not read, only counted.
  private var videos = 0
  private var ended = false

  /// How many seconds a photo is waited for ([SharedPhotoReader]).
  var patience: TimeInterval { 60 }

  override func viewIsAppearing(_ animated: Bool) {
    super.viewIsAppearing(animated)
    // iOS puts the page in a sheet of its own colour: cleared too, so the
    // sending app stays in view. (In viewWillAppear it is not in it yet.)
    var next: UIView? = view
    while let current = next {
      current.backgroundColor = .clear
      current.isOpaque = false
      next = current.superview
    }
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    guard reader == nil else { return }
    let shared = (extensionContext?.inputItems ?? [])
      .compactMap { $0 as? NSExtensionItem }
      .flatMap { $0.attachments ?? [] }
    let photos = shared.filter(SharedPhotoReader.isPhoto)
    videos = shared.filter(SharedPhotoReader.isVideo).count
    let reader = SharedPhotoReader(photos, patience: patience)
    self.reader = reader
    reader.start { [weak self] read in self?.finish(read) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.showProgress() }
  }

  // MARK: - what the user may see

  /// A share that takes longer than a moment says so, with a way out.
  private func showProgress() {
    guard !ended, presentedViewController == nil else { return }
    let card = UIAlertController(
      title: ShareText.copying, message: nil, preferredStyle: .alert)
    card.addAction(UIAlertAction(title: ShareText.cancel, style: .cancel) { [weak self] _ in
      self?.cancel()
    })
    present(card, animated: true)
  }

  private func cancel() {
    guard !ended else { return }
    reader?.cancel()
    end()
  }

  /// No photo reached the app: said here, as the app has nothing to open for.
  private func showFailure(_ read: [SharedPhoto]) {
    guard presentedViewController == nil else {
      // The progress card goes first.
      return dismiss(animated: false) { [weak self] in self?.showFailure(read) }
    }
    let line = UIAlertController(
      title: nil, message: ShareText.failed(read.count, late: read.contains(.late)),
      preferredStyle: .alert)
    line.addAction(UIAlertAction(title: ShareText.ok, style: .default) { [weak self] _ in
      self?.end()
    })
    present(line, animated: true)
  }

  // MARK: - telling the app

  private func finish(_ read: [SharedPhoto]) {
    guard !ended else { return }
    // A button's action runs once its card has slid away. Until then this is
    // what tells that Cancel was tapped: nothing else takes the card away.
    if presentedViewController?.isBeingDismissed == true { return cancel() }
    let shares = appGroup.flatMap {
      FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
    }.map { $0.appendingPathComponent(SharedPhotoReader.shareFolder, isDirectory: true) }
    let files = shares.flatMap { reader?.hand(read, videos: videos, to: $0) } ?? []
    guard !files.isEmpty, let url = appURL, handOver(files) else {
      return showFailure(read)
    }
    openApp(url)
    end()
  }

  /// The App Group the app and this extension share (Info.plist).
  private var appGroup: String? {
    Bundle.main.object(forInfoDictionaryKey: kAppGroupIdKey) as? String
  }

  /// Leaves the list where the plugin's app side looks when the URL opens the
  /// app. It is the plugin's own type: the app stops at a list it can't read.
  func handOver(_ files: [SharedMediaFile]) -> Bool {
    guard let list = try? JSONEncoder().encode(files),
      let defaults = appGroup.flatMap({ UserDefaults(suiteName: $0) })
    else { return false }
    defaults.set(list, forKey: kUserDefaultsKey)
    defaults.removeObject(forKey: kUserDefaultsMessageKey)
    defaults.synchronize()
    return true
  }

  /// The plugin's URL for the app, whose id is this extension's less its last
  /// part.
  private var appURL: URL? {
    let id = (Bundle.main.bundleIdentifier ?? "").split(separator: ".").dropLast()
    return URL(string: "\(kSchemePrefix)-\(id.joined(separator: ".")):share")
  }

  /// Opens the app at [url]. A share extension has no call for this
  /// (NSExtensionContext.open is for widgets): the application object at the
  /// end of the responder chain takes it, as in the plugin. If iOS ever
  /// refuses, the copies wait in the share folder and the app takes them when
  /// the user is back in it, or at its next start.
  func openApp(_ url: URL) {
    let openURL = sel_registerName("openURL:")
    var responder: UIResponder? = self
    while let current = responder {
      if #available(iOS 18.0, *) {
        (current as? UIApplication)?.open(url)
      } else if current.responds(to: openURL) {
        current.perform(openURL, with: url)
      }
      responder = current.next
    }
  }

  /// The request always ends, once: until then iOS keeps the page up.
  private func end() {
    guard !ended else { return }
    ended = true
    extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
  }
}

/// What the extension says, in the language iOS picked for it (en.lproj,
/// zh-Hans.lproj).
enum ShareText {
  private static let chinese =
    Bundle.main.preferredLocalizations.first?.hasPrefix("zh") ?? false

  static let copying = chinese ? "正在复制到动筷日记…" : "Copying to Chopstats…"
  static let cancel = chinese ? "取消" : "Cancel"
  static let ok = chinese ? "好" : "OK"

  /// [late]: the sender did not hand a photo over in time, as with one that
  /// is still in iCloud.
  static func failed(_ count: Int, late: Bool = false) -> String {
    if late {
      if chinese { return "等了一会儿，照片还是没有传过来。请检查网络，然后再分享一次。" }
      return count > 1
        ? "These photos did not arrive in time. Check your connection, then share them again."
        : "This photo did not arrive in time. Check your connection, then share it again."
    }
    if chinese {
      return count > 1
        ? "动筷日记没能复制这些照片。可以先把它们存到「照片」，再从那里分享。"
        : "动筷日记没能复制这张照片。可以先把它存到「照片」，再从那里分享。"
    }
    return count > 1
      ? "Chopstats could not copy these photos. Save them to Photos and share them from there."
      : "Chopstats could not copy this photo. Save it to Photos and share it from there."
  }
}

/// What one shared photo gave.
enum SharedPhoto: Equatable {
  /// Its copy, in a folder of its own.
  case copied(URL)
  /// Over the size the app takes, so not copied; its file name's extension.
  case tooBig(String)
  case unreadable
  /// The sender had not handed it over when the share ended.
  case late
}

/// Copies shared photos, whatever the sender hands over: a file, bytes or a
/// UIImage. A file and bytes are kept as they are, so the photo keeps its date
/// and its size. The sender is asked for one photo at a time: iOS stops an
/// extension that uses more than about 120 MB, and bytes are in memory whole.
final class SharedPhotoReader {
  /// The App Group's folder for the copies, one folder per photo, as on
  /// Android (iosSharedPhotoFolder in share_intake.dart, which lets the app
  /// take a copy that is still there at its next start).
  static let shareFolder = "shared_photos"

  /// The largest photo the app takes (maxPhotoBytes in core/contracts.dart).
  static let maxBytes = 25 * 1024 * 1024

  /// What iOS still lets this process use, 0 where there is no limit.
  var freeMemory: () -> Int = { os_proc_available_memory() }

  /// A Live Photo is a photo, whatever else it is offered as.
  static func isPhoto(_ item: NSItemProvider) -> Bool {
    item.hasItemConformingToTypeIdentifier(UTType.image.identifier)
  }

  static func isVideo(_ item: NSItemProvider) -> Bool {
    !isPhoto(item) && item.hasItemConformingToTypeIdentifier(UTType.movie.identifier)
  }

  private let photos: [NSItemProvider]
  private let patience: TimeInterval
  /// Copies are made here, out of the app's sight, until all are whole.
  private let staging: URL
  /// What each photo gave, nil without an answer. On the main queue, as all
  /// that follows.
  private var read: [SharedPhoto?]
  /// How many photos the sender was asked for; the last of them is waited for.
  private var asked = 0
  /// Whether the user is in another app.
  private var away = false
  private var done: (([SharedPhoto]) -> Void)?

  /// A photo that has not come after [patience] seconds is waited for no
  /// longer: the next is asked for. It still counts if it comes before the
  /// last one is done with.
  init(
    _ photos: [NSItemProvider], patience: TimeInterval,
    staging: URL = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
  ) {
    self.photos = photos
    self.patience = patience
    self.staging = staging
    read = Array(repeating: nil, count: photos.count)
  }

  /// Reads every photo. [done] comes once, on the main queue, with what each
  /// gave, in their order; not after [cancel].
  func start(_ done: @escaping ([SharedPhoto]) -> Void) {
    self.done = done
    for (change, away) in [
      (Notification.Name.NSExtensionHostDidEnterBackground, true),
      (.NSExtensionHostWillEnterForeground, false),
    ] {
      NotificationCenter.default.addObserver(forName: change, object: nil, queue: .main) {
        [weak self] _ in self?.away = away
      }
    }
    readNext()
  }

  func cancel() {
    done = nil
    clearStaging()
  }

  private func readNext() {
    guard let done else { return }
    guard asked < photos.count else {
      self.done = nil
      return done(read.map { $0 ?? .late })
    }
    let index = asked
    // After one that did not come the others get less time, or ten that never
    // come would take ten minutes. Those the sender has ready come at once.
    wait(for: index, steps: read.prefix(index).contains(nil) ? 10 : 60)
    asked += 1
    copy(photos[index]) { [weak self] photo in
      DispatchQueue.main.async {
        guard let self, self.done != nil else { return Self.discard(photo) }
        self.read[index] = photo
        if self.asked == index + 1 { self.readNext() }
      }
    }
  }

  /// Goes on without photo [index] when it has not come after so many
  /// [steps], 60 of them to [patience]. The time the user is in another app
  /// does not count: iOS stops the sender then. It may stop this process too,
  /// while the clock goes on; with a wait in steps that is one step at most.
  private func wait(for index: Int, steps: Int) {
    DispatchQueue.main.asyncAfter(deadline: .now() + patience / 60) { [weak self] in
      guard let self, self.done != nil, self.asked == index + 1 else { return }
      let left = self.away ? steps : steps - 1
      if left > 0 { self.wait(for: index, steps: left) } else { self.readNext() }
    }
  }

  /// Deletes a copy that came after the share had ended.
  private static func discard(_ photo: SharedPhoto) {
    guard case .copied(let copy) = photo else { return }
    let folder = copy.deletingLastPathComponent()
    try? FileManager.default.removeItem(at: folder)
    // [staging], which was gone already, when nothing else is in it.
    rmdir(folder.deletingLastPathComponent().path)
  }

  /// [then] comes on the queue the sender's answer comes on, never the main
  /// one for a real share: a large photo is written there.
  private func copy(_ photo: NSItemProvider, then: @escaping (SharedPhoto) -> Void) {
    let image = UTType.image.identifier
    photo.loadItem(forTypeIdentifier: image) { item, _ in
      if let copied = autoreleasepool(invoking: { self.keep(item, of: photo) }) {
        return then(copied)
      }
      // Nothing, or no kind of item known here: iOS may still make a file
      // of it.
      photo.loadFileRepresentation(forTypeIdentifier: image) { file, _ in
        then(autoreleasepool { file.flatMap { self.keep(file: $0, of: photo) } } ?? .unreadable)
      }
    }
  }

  private func keep(_ item: NSSecureCoding?, of photo: NSItemProvider) -> SharedPhoto? {
    if let file = item as? URL { return keep(file: file, of: photo) }
    if let bytes = item as? Data { return keep(bytes: bytes, of: photo) }
    if let image = item as? UIImage { return keep(image: image, of: photo) }
    return nil
  }

  private func keep(file: URL, of photo: NSItemProvider) -> SharedPhoto? {
    // Never a web address, nor a folder.
    guard file.isFileURL,
      let about = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
      about.isRegularFile == true, let size = about.fileSize, size > 0
    else { return nil }
    let content = CGImageSourceCreateWithURL(file as CFURL, nil)
    guard let name = Self.name(file.lastPathComponent, of: photo, content: content)
    else { return nil }
    if size > Self.maxBytes { return .tooBig(name.pathExtension.lowercased()) }
    return write(name) { try FileManager.default.copyItem(at: file, to: $0) }
  }

  private func keep(bytes: Data, of photo: NSItemProvider) -> SharedPhoto? {
    let content = CGImageSourceCreateWithData(bytes as CFData, nil)
    guard !bytes.isEmpty, let name = Self.name(photo.suggestedName, of: photo, content: content)
    else { return nil }
    if bytes.count > Self.maxBytes { return .tooBig(name.pathExtension.lowercased()) }
    return write(name) { try bytes.write(to: $0) }
  }

  /// A UIImage has no bytes of its own to keep: written as a JPEG.
  private func keep(image: UIImage, of photo: NSItemProvider) -> SharedPhoto? {
    // Another app's comes as a PNG inside, which is decoded whole: 4 bytes a
    // pixel, and the JPEG on top. One that does not fit is given up: iOS would
    // stop the extension over it, and nothing would be said.
    let pixels = image.size.width * image.size.height * image.scale * image.scale
    let free = freeMemory()
    if free > 0, Int(pixels) * 5 > free { return .unreadable }
    guard let bytes = image.jpegData(compressionQuality: 0.9) else { return nil }
    let name = (Self.clean(photo.suggestedName) as NSString).deletingPathExtension
    return write("\(name).jpg" as NSString) { try bytes.write(to: $0) }
  }

  /// A copy of its own in [staging], or nil when it can't be written.
  private func write(_ name: NSString, _ make: (URL) throws -> Void) -> SharedPhoto? {
    let folder = staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let copy = folder.appendingPathComponent(name as String)
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try make(copy)
      return .copied(copy)
    } catch {
      try? FileManager.default.removeItem(at: folder)
      return nil
    }
  }

  /// The name a copy gets: the sender's, whose date the app may read, with
  /// the extension of what the photo is when that has none a photo has, as
  /// the app takes a copy by its name. Nil for what is no photo.
  private static func name(
    _ sent: String?, of photo: NSItemProvider, content: CGImageSource?
  ) -> NSString? {
    let name = clean(sent)
    let ext = (name as NSString).pathExtension
    if !ext.isEmpty, UTType(filenameExtension: ext)?.conforms(to: .image) == true {
      return name as NSString
    }
    let types = [content.flatMap(CGImageSourceGetType) as String?] + photo.registeredTypeIdentifiers
    let made = types.lazy.compactMap { $0.flatMap { UTType($0) } }.filter { $0.conforms(to: .image) }
      .compactMap(\.preferredFilenameExtension).first
    return made.map { "\(name).\($0)" as NSString }
  }

  /// [sent] as a file name can be: no folder in it, not hidden, and short
  /// enough (255 bytes) with an extension still to come.
  static func clean(_ sent: String?) -> String {
    let parts = (sent ?? "").components(
      separatedBy: CharacterSet(charactersIn: "/").union(.controlCharacters))
    var name = String(parts.joined(separator: " ").drop { $0 == "." || $0 == " " })
    let ext = (name as NSString).pathExtension
    if name.utf8.count > 200 {
      name = (name as NSString).deletingPathExtension
      while name.utf8.count > 180 { name.removeLast() }
      if !ext.isEmpty, ext.utf8.count <= 16 { name += ".\(ext)" }
    }
    return name.isEmpty ? "photo" : name
  }

  // MARK: - handing over

  /// Moves the copies [read] names into [shares], each in its folder, and
  /// gives the list for the app, in order. A photo that has no copy is in it
  /// too, as Android says it (androidRefusedShareType in share_intake.dart),
  /// so the app can say how many were left out, and so are the [videos] that
  /// came with them. Empty when no photo could be read at all.
  func hand(_ read: [SharedPhoto], videos: Int = 0, to shares: URL) -> [SharedMediaFile] {
    defer { clearStaging() }
    let files = FileManager.default
    // Folders whose photo the app is done with (it deletes the file only).
    for old in (try? files.contentsOfDirectory(atPath: shares.path)) ?? [] {
      rmdir(shares.appendingPathComponent(old).path)
    }
    try? files.createDirectory(at: shares, withIntermediateDirectories: true)
    // A copy waiting for its turn is no part of the phone's backup.
    var folder = shares
    var noBackup = URLResourceValues()
    noBackup.isExcludedFromBackup = true
    try? folder.setResourceValues(noBackup)

    let moved = read.map { photo -> SharedPhoto in
      guard case .copied(let copy) = photo else { return photo }
      // The time a copy was shared, not the one its file came with: the app
      // goes by it for a copy left from an earlier run.
      utimes(copy.path, nil)
      let from = copy.deletingLastPathComponent()
      let to = shares.appendingPathComponent(from.lastPathComponent, isDirectory: true)
      do { try files.moveItem(at: from, to: to) } catch { return .unreadable }
      return .copied(to.appendingPathComponent(copy.lastPathComponent))
    }
    if moved.allSatisfy({ $0 == .unreadable || $0 == .late }) { return [] }
    let handed = moved.map { photo -> SharedMediaFile in
      switch photo {
      case .copied(let copy):
        // The path as it is, not percent-encoded: the app takes it so.
        return SharedMediaFile(
          path: "file://\(copy.path)",
          mimeType: UTType(filenameExtension: copy.pathExtension)?.preferredMIMEType,
          type: .image)
      case .tooBig(let ext): return Self.refused("too_big/\(ext)")
      case .unreadable, .late: return Self.refused("unreadable")
      }
    }
    return handed + (0..<videos).map { _ in Self.refused("video") }
  }

  private static func refused(_ why: String) -> SharedMediaFile {
    SharedMediaFile(
      path: "file:///chopstats-refused/\(why)", mimeType: "application/x-chopstats-refused",
      type: .file)
  }

  private func clearStaging() {
    try? FileManager.default.removeItem(at: staging)
  }
}
