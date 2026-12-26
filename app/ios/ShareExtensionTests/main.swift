// What the share extension makes of a share, checked as a plain Mac program:
// scripts/test_share_extension.sh builds ShareViewController.swift with it for
// Mac Catalyst (the same UIKit, no simulator) and runs it. The photos are made
// here and offered in each of the ways an app can offer one.
import ImageIO
import UIKit
import UniformTypeIdentifiers
import receive_sharing_intent

let files = FileManager.default
let scratch = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let anyImage = UTType.image.identifier

// MARK: - helpers

var failures = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) {
  if !ok { failures += 1 }
  if !ok { print("  FAILED (line \(line)): \(what())") }
}

func spin(_ seconds: Double = 30, until done: () -> Bool) {
  let end = Date().addingTimeInterval(seconds)
  while !done(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
}

func folder(_ name: String) -> URL {
  let made = scratch.appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
  try! files.createDirectory(at: made, withIntermediateDirectories: true)
  return made
}

func picture(_ colour: UIColor, _ width: Int = 900, _ height: Int = 700) -> UIImage {
  let format = UIGraphicsImageRendererFormat()
  format.scale = 1
  format.opaque = true
  let size = CGSize(width: width, height: height)
  return UIGraphicsImageRenderer(size: size, format: format).image {
    colour.setFill()
    $0.fill(CGRect(origin: .zero, size: size))
  }
}

func file(_ bytes: Data, _ name: String) -> URL {
  let made = folder("source").appendingPathComponent(name)
  try! bytes.write(to: made)
  return made
}

/// A photo offered as a file, [after] so many seconds.
func offered(_ file: URL, after: Double = 0) -> NSItemProvider {
  let photo = NSItemProvider()
  let type = UTType(filenameExtension: file.pathExtension)!
  photo.registerFileRepresentation(
    forTypeIdentifier: type.identifier, fileOptions: [], visibility: .all
  ) { answer in
    DispatchQueue.global().asyncAfter(deadline: .now() + after) { answer(file, false, nil) }
    return nil
  }
  return photo
}

func colour(_ path: String) -> String {
  guard let image = UIImage(contentsOfFile: path)?.cgImage else { return "none" }
  var pixel = [UInt8](repeating: 0, count: 4)
  let context = CGContext(
    data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
  return pixel[0] > 150 ? "red" : pixel[1] > 150 ? "green" : pixel[2] > 150 ? "blue" : "other"
}

/// One entry of the list the plugin's app side reads.
struct Handed: Decodable {
  let path: String, mimeType: String?, type: String
  /// The path as the plugin hands it on to Dart.
  var file: String { path.replacingOccurrences(of: "file://", with: "") }
  var name: String { (file as NSString).lastPathComponent }
}

func handed(_ list: [SharedMediaFile]) -> [Handed] {
  try! JSONDecoder().decode([Handed].self, from: JSONEncoder().encode(list))
}

func read(
  _ photos: [NSItemProvider], patience: Double = 60, freeMemory: Int = 0
) -> (SharedPhotoReader, [SharedPhoto]) {
  let reader = SharedPhotoReader(photos, patience: patience, staging: folder("staging"))
  reader.freeMemory = { freeMemory }
  var got: [SharedPhoto]?
  var answers = 0
  reader.start { got = $0; answers += 1 }
  spin { got != nil }
  spin(0.05) { false }
  check(answers == 1, "one answer for a share, not \(answers)")
  return (reader, got ?? [])
}

/// What the app is told of a share of [photos].
func share(_ photos: [NSItemProvider], patience: Double = 60, to shares: URL? = nil) -> [Handed] {
  let (reader, got) = read(photos, patience: patience)
  return handed(reader.hand(got, to: shares ?? folder("group").appendingPathComponent("shared_photos")))
}

/// The most memory this process has used, in MB, as iOS counts it.
func peak() -> Int {
  var info = task_vm_info_data_t()
  var count = mach_msg_type_number_t(
    MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
  _ = withUnsafeMutablePointer(to: &info) {
    $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
      task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
    }
  }
  return Int(info.ledger_phys_footprint_peak / 1_048_576)
}

// MARK: - memory: a process of its own each, as the peak never goes down

/// A photo that comes as a UIImage from another process: made here, the
/// provider would turn it into a PNG and back in this one's memory.
final class ReceivedImage: NSItemProvider {
  var image = UIImage()
  override func loadItem(
    forTypeIdentifier type: String, options: [AnyHashable: Any]? = nil,
    completionHandler: NSItemProvider.CompletionHandler? = nil
  ) {
    DispatchQueue.global().async { completionHandler?(self.image, nil) }
  }
}

let big = scratch.appendingPathComponent("IMG_0048.jpg")
switch CommandLine.arguments.dropFirst(2).first {
case "chinese":
  let said = [
    ShareText.copying, ShareText.cancel, ShareText.ok, ShareText.failed(1), ShareText.failed(2),
    ShareText.failed(1, late: true),
  ]
  print(said.joined(separator: " | "))
  check(
    said.allSatisfy { $0.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } },
    "all of it in Chinese on a Chinese iPhone")
  exit(failures == 0 ? 0 : 1)
case "make-48mp":
  try! picture(.red, 8064, 6048).jpegData(compressionQuality: 0.9)!.write(to: big)
  exit(0)
case let kind? where kind.hasPrefix("48mp-"):
  let before = peak()
  let photo: NSItemProvider
  switch kind {
  case "48mp-file": photo = offered(big)
  case "48mp-bytes":
    photo = NSItemProvider(item: try! Data(contentsOf: big) as NSData, typeIdentifier: anyImage)
  default:
    let received = ReceivedImage()
    received.image = UIImage(contentsOfFile: big.path)!
    photo = received
  }
  let got = share([photo])
  let used = peak() - before
  let size = got.first.flatMap { UIImage(contentsOfFile: $0.file)?.size } ?? .zero
  print("\(kind): \(Int(size.width)) x \(Int(size.height)), \(used) MB more memory at the most")
  check(got.map(\.type) == ["image"], "the 48 MP photo arrives")
  check(used < 80, "\(used) MB is too much for an extension")
  exit(failures == 0 ? 0 : 1)
default: break
}

// MARK: - every way to offer a photo

let red = picture(.red), jpeg = red.jpegData(compressionQuality: 0.9)!, png = red.pngData()!
let camera = "IMG_20261221_120000.JPG"

func bytes(_ data: Data, _ type: UTType, _ name: String? = nil) -> NSItemProvider {
  let photo = NSItemProvider(item: data as NSData, typeIdentifier: type.identifier)
  photo.suggestedName = name
  return photo
}

// The first three are what the share sheet of iOS 26 and 27 makes of what an app
// shares, each only as "public.image".
let kinds: [(String, NSItemProvider, name: String, kept: Data?)] = [
  (
    "a file (Photos, Files)",
    NSItemProvider(item: file(jpeg, camera) as NSURL, typeIdentifier: anyImage), camera, jpeg
  ),
  ("bytes (a screenshot's preview)", bytes(png, .image), "photo.png", png),
  ("a UIImage", NSItemProvider(item: red, typeIdentifier: anyImage), "photo.jpg", nil),
  ("a UIImage object", NSItemProvider(object: red), "photo", nil),
  ("a file made when asked for", offered(file(jpeg, camera)), camera, jpeg),
  ("bytes with a name", bytes(jpeg, .jpeg, "Lunch 12/21"), "Lunch 12 21.jpeg", jpeg),
  ("bytes with a full name", bytes(jpeg, .jpeg, camera), camera, jpeg),
  (
    "bytes made when asked for",
    {
      let photo = NSItemProvider()
      photo.registerDataRepresentation(
        forTypeIdentifier: UTType.jpeg.identifier, visibility: .all
      ) { answer in
        answer(jpeg, nil)
        return nil
      }
      return photo
    }(), "photo.jpeg", jpeg
  ),
]
for (kind, photo, name, kept) in kinds {
  print("- \(kind)")
  let got = share([photo])
  check(got.count == 1 && got[0].type == "image", "one photo, not \(got)")
  guard let one = got.first else { continue }
  check(colour(one.file) == "red", "the photo itself, not \(colour(one.file))")
  check(one.path.hasPrefix("file:///"), "a path the plugin takes: \(one.path)")
  if let kept {
    check(files.contents(atPath: one.file) == kept, "the bytes as they are")
    check(one.name == name, "named \(name), not \(one.name)")
  } else {
    check(one.name.hasPrefix(name), "named \(name), not \(one.name)")
    let size = files.contents(atPath: one.file)?.count ?? 0
    print("  \(one.name), \(size) bytes (its PNG: \(png.count))")
  }
  check(one.mimeType?.hasPrefix("image/") == true, "a type: \(one.mimeType ?? "none")")
}

// MARK: - several

print("- three photos of one name, the first of them late")
do {
  let shots = [UIColor.red, .green, .blue].map { picture($0).jpegData(compressionQuality: 0.9)! }
  let shares = folder("group").appendingPathComponent("shared_photos")
  let got = share(
    zip(shots, [0.4, 0, 0]).map { offered(file($0, "FullSizeRender.jpg"), after: $1) }, to: shares)
  check(got.map { colour($0.file) } == ["red", "green", "blue"], "all three, in order: \(got)")
  check(got.allSatisfy { $0.name == "FullSizeRender.jpg" }, "each under its own name")
  check(
    (try? files.contentsOfDirectory(atPath: shares.path))?.count == 3, "each in its own folder")
}

print("- some that can't be read, some too big")
do {
  let broken = NSItemProvider()
  broken.registerDataRepresentation(forTypeIdentifier: UTType.jpeg.identifier, visibility: .all) {
    $0(nil, CocoaError(.fileReadUnknown))
    return nil
  }
  let huge = jpeg + Data(count: SharedPhotoReader.maxBytes)
  let got = share([
    bytes(png, .png), broken, bytes(huge, .jpeg), offered(file(huge, "IMG_1.DNG")),
    offered(file(jpeg, camera)),
  ])
  check(
    got.map(\.file).map { $0.hasPrefix("/chopstats-refused/") ? $0 : "a photo" } == [
      "a photo", "/chopstats-refused/unreadable", "/chopstats-refused/too_big/jpeg",
      "/chopstats-refused/too_big/dng", "a photo",
    ], "what became of each, in order: \(got)")
  let refused = got.filter { $0.mimeType == "application/x-chopstats-refused" }
  check(refused.map(\.type) == ["file", "file", "file"], "the refused ones are no photos")
}

print("- a video among the photos")
do {
  let video = NSItemProvider()
  video.registerDataRepresentation(
    forTypeIdentifier: UTType.quickTimeMovie.identifier, visibility: .all
  ) {
    $0(Data([1]), nil)
    return nil
  }
  let livePhoto = bytes(jpeg, .jpeg)
  livePhoto.registerDataRepresentation(
    forTypeIdentifier: UTType.quickTimeMovie.identifier, visibility: .all
  ) {
    $0(Data([1]), nil)
    return nil
  }
  let link = NSItemProvider(object: NSURL(string: "https://example.com")!)
  let shared = [bytes(png, .png), video, livePhoto, link]
  check(shared.map(SharedPhotoReader.isPhoto) == [true, false, true, false], "the photos")
  check(shared.map(SharedPhotoReader.isVideo) == [false, true, false, false], "the video")
  let (reader, got) = read(shared.filter(SharedPhotoReader.isPhoto))
  let list = handed(reader.hand(got, videos: 1, to: folder("group")))
  check(list.map(\.type) == ["image", "image", "file"], "both photos, then the video: \(list)")
  check(list.last?.file == "/chopstats-refused/video", "only counted: \(list)")
  let (none, unread) = read([bytes(Data(), .png)])
  check(none.hand(unread, videos: 1, to: folder("group")).isEmpty, "no photo to open the app for")
}

print("- nothing that can be read")
do {
  let nothing: [(String, NSItemProvider)] = [
    ("no bytes", bytes(Data(), .png)),
    ("an empty file", offered(file(Data(), "IMG_1.jpg"))),
    ("a folder", NSItemProvider(item: folder("a") as NSURL, typeIdentifier: anyImage)),
    (
      "a web address",
      NSItemProvider(item: NSURL(string: "https://example.com/a.jpg")!, typeIdentifier: anyImage)
    ),
    ("text", NSItemProvider(item: "a.jpg" as NSString, typeIdentifier: anyImage)),
  ]
  for (what, photo) in nothing {
    let got = share([photo])
    check(got.isEmpty, "\(what) is no photo: \(got)")
  }
  check(share([]).isEmpty, "a share with no photo")
}

print("- a UIImage too large for the memory left")
do {
  let image = NSItemProvider(item: red, typeIdentifier: anyImage)
  check(read([image], freeMemory: 900 * 700 * 5 - 1).1 == [.unreadable], "given up")
  check(read([image], freeMemory: 900 * 700 * 5).1 != [.unreadable], "one that fits is read")
}

// MARK: - slow senders

/// A photo whose sender does [answering] when it is asked for it, with the
/// answer to give. By itself it never answers.
func asked(_ answering: @escaping (@escaping (Data) -> Void) -> Void = { _ in }) -> NSItemProvider {
  let photo = NSItemProvider()
  photo.registerDataRepresentation(forTypeIdentifier: UTType.jpeg.identifier, visibility: .all) {
    answer in
    answering { answer($0, nil) }
    return nil
  }
  return photo
}

/// How many files are left in [folder], with all that is in it.
func left(in folder: URL) -> Int {
  let all = files.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
  return (all?.allObjects as? [URL] ?? []).filter {
    (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
  }.count
}

print("- photos that never come, the others ready")
do {
  let got = share([asked(), bytes(png, .png), asked(), bytes(png, .png)], patience: 4)
  check(got.map(\.type) == ["file", "image", "file", "image"], "those that are ready arrive: \(got)")
  let started = Date()
  check(share((0..<10).map { _ in asked() }, patience: 1).isEmpty, "none of ten")
  let took = Date().timeIntervalSince(started)
  check(took > 1 && took < 8, "ten that never come do not take ten waits: \(took) s")
}

print("- a photo that comes while a later one is waited for")
do {
  let lock = NSLock()
  var answerFirst: ((Data) -> Void)?
  let first = asked { answer in lock.withLock { answerFirst = answer } }
  let second = asked { answer in
    lock.withLock { answerFirst }?(jpeg)
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { answer(jpeg) }
  }
  let got = share([first, second], patience: 4)
  check(got.map(\.type) == ["image", "image"], "it still counts: \(got)")
}

print("- the user in another app for longer than a photo is waited for")
do {
  // iOS stops this process with the sender's.
  let slow = asked { answer in
    let wake = "sleep 3; kill -CONT \(getpid())"
    var arguments = ["/bin/sh", "-c", wake].map { strdup($0) } + [nil]
    var waker = pid_t()
    check(posix_spawn(&waker, "/bin/sh", nil, nil, &arguments, nil) == 0, "something to wake it")
    kill(getpid(), SIGSTOP)
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { answer(jpeg) }
  }
  let started = Date()
  let got = share([slow, bytes(png, .png)], patience: 2)
  check(Date().timeIntervalSince(started) >= 3, "it was away")
  check(got.map(\.type) == ["image", "image"], "no photo is given up over it: \(got)")
}
do {
  // Only the sender's is stopped, and iOS says that the user is away.
  var answer: ((Data) -> Void)?
  let slow = asked { given in DispatchQueue.main.async { answer = given } }
  let reader = SharedPhotoReader([slow], patience: 1, staging: folder("staging"))
  var got: [SharedPhoto]?
  reader.start { got = $0 }
  NotificationCenter.default.post(name: .NSExtensionHostDidEnterBackground, object: nil)
  spin(3) { got != nil }
  check(got == nil, "it is waited for as long as the user is away")
  NotificationCenter.default.post(name: .NSExtensionHostWillEnterForeground, object: nil)
  answer?(jpeg)
  spin { got != nil }
  if case .copied? = got?.first {} else { check(false, "and arrives: \(got ?? [])") }
}

print("- a photo that comes after the share has ended")
for cancelled in [true, false] {
  let staging = folder("staging")
  var answerLate: ((Data) -> Void)?
  let late = asked { answer in DispatchQueue.main.async { answerLate = answer } }
  let reader = SharedPhotoReader([bytes(png, .png), late], patience: 1, staging: staging)
  var got: [SharedPhoto]?
  reader.start { got = $0 }
  spin { answerLate != nil }
  if cancelled {
    reader.cancel()
  } else {
    spin { got != nil }
    check(reader.hand(got ?? [], to: folder("group")).count == 2, "handed over without it")
  }
  answerLate?(jpeg)
  spin(0.5) { false }
  check(left(in: staging) == 0, "no copy of it stays behind")
  check(!files.fileExists(atPath: staging.path), "nor its folder")
  check((got == nil) == cancelled, "nothing is said after Cancel")
}

// MARK: - the folder the app takes them from

print("- the share folder")
do {
  let shares = folder("group").appendingPathComponent("shared_photos")
  let done = shares.appendingPathComponent("done"), waiting = shares.appendingPathComponent("waiting")
  for old in [done, waiting] { try! files.createDirectory(at: old, withIntermediateDirectories: true) }
  try! jpeg.write(to: waiting.appendingPathComponent("IMG_1.jpg"))
  let taken = file(jpeg, camera)
  try! files.setAttributes(
    [.modificationDate: Date(timeIntervalSinceNow: -90 * 86400)], ofItemAtPath: taken.path)
  let (reader, got) = read([offered(taken), NSItemProvider(contentsOf: taken)!])
  check(!files.fileExists(atPath: shares.appendingPathComponent(camera).path), "nothing before all are whole")
  let list = handed(reader.hand(got, to: shares))
  check(!files.fileExists(atPath: done.path), "the folder of a photo the app is done with goes")
  check(files.fileExists(atPath: waiting.path), "a photo still waiting stays")
  for one in list {
    let time = try! files.attributesOfItem(atPath: one.file)[.modificationDate] as! Date
    check(abs(time.timeIntervalSinceNow) < 60, "dated when it was shared, not \(time)")
  }
  check(
    try! shares.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true,
    "no part of the phone's backup")
  if case .copied(let copy) = got[0] {
    let staging = copy.deletingLastPathComponent().deletingLastPathComponent()
    check(!files.fileExists(atPath: staging.path), "nothing left where the copies were made")
  }
}

print("- file names")
for (sent, name) in [
  ("../../Library/a.jpg", "Library a.jpg"), (".hidden.jpg", "hidden.jpg"), ("", "photo"),
  ("a\nb\u{0}.png", "a b .png"), ("50%.jpg", "50%.jpg"), ("午餐.heic", "午餐.heic"),
] {
  check(SharedPhotoReader.clean(sent) == name, "\(sent) is \(SharedPhotoReader.clean(sent))")
}
for long in [String(repeating: "午餐", count: 120) + ".jpg", String(repeating: "a", count: 400)] {
  let name = SharedPhotoReader.clean(long)
  check(name.utf8.count <= 200 && name.hasSuffix(long.suffix(4)), "cut to fit: \(name)")
}

// MARK: - the page

final class Context: NSExtensionContext {
  var items: [Any] = []
  var ended = 0
  override var inputItems: [Any] { items }
  override func completeRequest(returningItems: [Any]?, completionHandler: ((Bool) -> Void)? = nil) {
    ended += 1
  }
  override func cancelRequest(withError error: Error) { ended += 1 }
}

let group = folder("group")
extension FileManager {
  @objc func testContainer(_ id: String) -> URL? { id == "group.example" ? group : nil }
}
method_exchangeImplementations(
  class_getInstanceMethod(
    FileManager.self,
    #selector(FileManager.containerURL(forSecurityApplicationGroupIdentifier:)))!,
  class_getInstanceMethod(FileManager.self, #selector(FileManager.testContainer(_:)))!)

/// What UIKit has on the page while an alert slides away.
final class Leaving: UIViewController {
  override var isBeingDismissed: Bool { true }
}

/// The page with a request of its own and no window: what it would show and
/// hand over is kept here. Its alerts behave as UIKit's do: one at a time, and
/// the action of a tapped button runs once the alert has slid away.
final class Page: ShareViewController {
  let context = Context()
  let sheet = UIView()
  /// All it has shown, and what is on it now.
  var alerts: [UIAlertController] = []
  var shown: UIViewController?
  var list: [Handed]?
  var opened: [String] = []
  private let seconds: TimeInterval
  override var patience: TimeInterval { seconds }
  override var extensionContext: NSExtensionContext? { context }
  override var presentedViewController: UIViewController? { shown }
  override func present(
    _ page: UIViewController, animated: Bool, completion: (() -> Void)? = nil
  ) {
    guard shown == nil else { return check(false, "one alert at a time") }
    shown = page
    alerts.append(page as! UIAlertController)
  }
  override func dismiss(animated: Bool, completion: (() -> Void)? = nil) {
    shown = Leaving()
    DispatchQueue.main.asyncAfter(deadline: .now() + (animated ? 0.3 : 0)) {
      self.shown = nil
      completion?()
    }
  }
  override func handOver(_ files: [SharedMediaFile]) -> Bool {
    list = handed(files)
    return true
  }
  override func openApp(_ url: URL) { opened.append(url.absoluteString) }

  init(_ items: [[NSItemProvider]], patience: TimeInterval = 60) {
    seconds = patience
    super.init(nibName: nil, bundle: nil)
    sheet.backgroundColor = .white
    context.items = items.map {
      let item = NSExtensionItem()
      item.attachments = $0
      return item
    }
    sheet.addSubview(view)
    viewIsAppearing(false)
    viewDidAppear(false)
  }
  required init?(coder: NSCoder) { fatalError() }

  /// Taps the one button of the alert on it and gives what the alert said.
  /// [meanwhile] happens while it slides away.
  @discardableResult
  func tap(meanwhile: () -> Void = {}) -> String {
    guard let alert = shown as? UIAlertController else { return "nothing" }
    typealias Handler = @convention(block) (UIAlertAction) -> Void
    let action = alert.actions[0]
    let handler = action.value(forKey: "handler") as AnyObject
    dismiss(animated: true) { unsafeBitCast(handler, to: Handler.self)(action) }
    meanwhile()
    spin { self.shown == nil }
    return "\(alert.title ?? alert.message ?? "") [\(action.title ?? "")]"
  }
}

print("- the page: a photo")
do {
  let page = Page([[bytes(png, .png)], [offered(file(jpeg, camera))]])
  check(
    page.view.backgroundColor == .clear && page.sheet.backgroundColor == .clear,
    "the sending app stays in view")
  spin { page.context.ended > 0 }
  check(page.list?.map(\.type) == ["image", "image"], "both items' photos: \(page.list ?? [])")
  check(page.opened == ["ShareMedia-org.example.app:share"], "the app opens: \(page.opened)")
  check(page.context.ended == 1, "the request ends, once")
  spin(1.2) { false }
  check(page.alerts.isEmpty, "with nothing to say")
}

print("- the page: no photo it can read")
for count in [1, 2] {
  let page = Page([(0..<count).map { _ in bytes(Data(), .png) }])
  spin { page.shown != nil }
  check(page.opened.isEmpty && page.context.ended == 0, "it stays until the line is read")
  let said = page.tap()
  print("  \(said)")
  check(said == "\(ShareText.failed(count)) [\(ShareText.ok)]", "it says so")
  check(page.context.ended == 1, "OK ends the request")
}

print("- the page: photos that never come")
for count in [1, 2] {
  let page = Page([(0..<count).map { _ in asked() }], patience: 1.5)
  spin { page.alerts.count == 2 }
  check(page.alerts.first?.title == ShareText.copying, "the card, then the line in its place")
  let said = page.tap()
  print("  \(said)")
  check(said == "\(ShareText.failed(count, late: true)) [\(ShareText.ok)]", "it says so")
  check(page.context.ended == 1, "OK ends the request")
}

print("- the page: Cancel")
for lastMoment in [false, true] {
  var answer: ((Data) -> Void)?
  let page = Page([[bytes(png, .png), asked { given in DispatchQueue.main.async { answer = given } }]])
  spin { page.shown != nil && answer != nil }
  let said = page.tap {
    // The last photo comes while the card slides away.
    if lastMoment { answer?(jpeg) }
  }
  print("  \(said)")
  check(said == "\(ShareText.copying) [\(ShareText.cancel)]", "it says what it does")
  check(page.context.ended == 1, "Cancel ends the request")
  if !lastMoment { answer?(jpeg) }
  spin(0.5) { false }
  check(page.opened.isEmpty && page.list == nil, "and nothing is shared")
  check(page.context.ended == 1, "the request ends once")
}

print(failures == 0 ? "All checks passed." : "\(failures) checks failed.")
exit(failures == 0 ? 0 : 1)
