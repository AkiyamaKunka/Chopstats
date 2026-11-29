import BackgroundTasks
import CryptoKit
import CoreLocation
import CoreVideo
import Flutter
import ImageIO
import MapKit
import Photos
import UIKit
import UniformTypeIdentifiers
import UserNotifications
import Vision
import XCTest

@testable import Runner

/// The native ImageIO downscaler (Runner/ImageIOPlugin.swift) — the only
/// decoder the iOS background engine has for HEIC, where dart:ui never
/// finishes because the engine's GPU is off (2026-10-18).
///
/// Every input is built here from a CGImage, so the test runs on any
/// simulator without fixtures: a landscape image whose stored TOP-LEFT
/// quadrant is red, written with EXIF orientation 6 (display = stored
/// rotated 90 degrees clockwise), a GPS block, an EXIF capture time and a
/// camera make/model. A correct output is a JPEG, displayed upright as
/// portrait (width and height swapped), with the red quadrant now at the
/// TOP-RIGHT, its long side capped, and none of that metadata.
class ImageIODownscaleTests: XCTestCase {

  // MARK: - fixtures

  /// width x height pixels, opaque; the top-left quadrant (in stored
  /// pixel space, row 0 = top) is pure red, the rest pure blue.
  private func makeImage(width: Int, height: Int) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8,
      bytesPerRow: 0, space: space,
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    // CoreGraphics' origin is bottom-left: the stored top-left quadrant is
    // the upper half of y.
    ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    ctx.fill(
      CGRect(x: 0, y: height / 2, width: width / 2, height: height - height / 2))
    return ctx.makeImage()!
  }

  /// The metadata a camera photo carries and an upload must never: GPS,
  /// capture time, camera make/model — plus the orientation to bake.
  private var cameraProperties: [CFString: Any] {
    [
      kCGImagePropertyOrientation: 6,
      kCGImagePropertyGPSDictionary: [
        kCGImagePropertyGPSLatitude: 12.3456,
        kCGImagePropertyGPSLatitudeRef: "N",
        kCGImagePropertyGPSLongitude: 65.4321,
        kCGImagePropertyGPSLongitudeRef: "E",
        kCGImagePropertyGPSAltitude: 100.0,
      ] as [CFString: Any],
      kCGImagePropertyExifDictionary: [
        kCGImagePropertyExifDateTimeOriginal: "2026:10:18 12:34:56",
        kCGImagePropertyExifDateTimeDigitized: "2026:10:18 12:34:56",
      ] as [CFString: Any],
      kCGImagePropertyTIFFDictionary: [
        kCGImagePropertyTIFFMake: "Apple",
        kCGImagePropertyTIFFModel: "iPhone",
        kCGImagePropertyTIFFDateTime: "2026:10:18 12:34:56",
      ] as [CFString: Any],
    ]
  }

  private func encode(
    _ image: CGImage, as type: UTType, properties: [CFString: Any]
  ) throws -> Data {
    let out = NSMutableData()
    guard
      let dest = CGImageDestinationCreateWithData(
        out as CFMutableData, type.identifier as CFString, 1, nil)
    else {
      throw XCTSkip("this runtime cannot encode \(type.identifier)")
    }
    var props = properties
    props[kCGImageDestinationLossyCompressionQuality] = 0.9
    CGImageDestinationAddImage(dest, image, props as CFDictionary)
    XCTAssertTrue(CGImageDestinationFinalize(dest), "encode \(type.identifier)")
    return out as Data
  }

  private func properties(of data: Data) -> [CFString: Any] {
    guard let src = CGImageSourceCreateWithData(data as CFData, nil),
      let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
    else { return [:] }
    return props
  }

  private func typeIdentifier(of data: Data) -> String? {
    guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return CGImageSourceGetType(src) as String?
  }

  private func pixelSize(_ props: [CFString: Any]) -> (w: Int, h: Int) {
    (
      (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? -1,
      (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? -1
    )
  }

  /// RGBA of the decoded [data] at (x, y), y measured from the TOP.
  private func pixel(of data: Data, x: Int, y: Int) -> (r: Int, g: Int, b: Int) {
    let src = CGImageSourceCreateWithData(data as CFData, nil)!
    let image = CGImageSourceCreateImageAtIndex(src, 0, nil)!
    let w = image.width
    let h = image.height
    var buf = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(
      data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    // A bitmap context's memory is top row first.
    let i = (y * w + x) * 4
    return (Int(buf[i]), Int(buf[i + 1]), Int(buf[i + 2]))
  }

  private func isRed(_ p: (r: Int, g: Int, b: Int)) -> Bool {
    p.r > 200 && p.g < 60 && p.b < 60
  }

  private func isBlue(_ p: (r: Int, g: Int, b: Int)) -> Bool {
    p.b > 200 && p.r < 60 && p.g < 60
  }

  /// Everything an upload must satisfy, for an orientation-6 source of
  /// stored size [srcW] x [srcH] (landscape) downscaled to [maxPx].
  private func assertUploadJpeg(
    _ out: Data?, srcW: Int, srcH: Int, maxPx: Int,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    guard let out else {
      XCTFail("downscaler returned nil", file: file, line: line)
      return
    }
    // JPEG magic.
    XCTAssertGreaterThan(out.count, 4, file: file, line: line)
    XCTAssertEqual(out[out.startIndex], 0xFF, file: file, line: line)
    XCTAssertEqual(out[out.startIndex + 1], 0xD8, file: file, line: line)
    XCTAssertEqual(typeIdentifier(of: out), UTType.jpeg.identifier, file: file, line: line)

    let props = properties(of: out)
    let (w, h) = pixelSize(props)
    // Long side capped, never upscaled.
    let expectedLong = min(maxPx, max(srcW, srcH))
    XCTAssertEqual(max(w, h), expectedLong, "long side", file: file, line: line)
    XCTAssertLessThanOrEqual(max(w, h), maxPx, file: file, line: line)
    // Orientation 6 baked into the pixels: the landscape source is now a
    // portrait image, aspect kept (to within a pixel of rounding).
    XCTAssertGreaterThan(h, w, "orientation 6 must swap width/height", file: file, line: line)
    let expectedShort = Double(expectedLong) * Double(min(srcW, srcH)) / Double(max(srcW, srcH))
    XCTAssertEqual(Double(w), expectedShort, accuracy: 1.5, "aspect", file: file, line: line)
    // ...and no orientation tag left to apply a second time.
    let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
    XCTAssertEqual(orientation, 1, "orientation tag", file: file, line: line)
    // The stored top-left (red) displays at the top-right after a 90 degree
    // clockwise turn; the top-left of the output is stored bottom-left (blue).
    XCTAssertTrue(
      isRed(pixel(of: out, x: w - 1 - w / 8, y: h / 8)),
      "top-right must be the stored top-left quadrant (red)", file: file, line: line)
    XCTAssertTrue(
      isBlue(pixel(of: out, x: w / 8, y: h / 8)),
      "top-left must be the stored bottom-left quadrant (blue)", file: file, line: line)

    // No source metadata.
    XCTAssertNil(props[kCGImagePropertyGPSDictionary], "GPS leaked", file: file, line: line)
    let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
    XCTAssertNil(
      exif[kCGImagePropertyExifDateTimeOriginal], "EXIF DateTimeOriginal leaked",
      file: file, line: line)
    XCTAssertNil(
      exif[kCGImagePropertyExifDateTimeDigitized], "EXIF DateTimeDigitized leaked",
      file: file, line: line)
    let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
    XCTAssertNil(tiff[kCGImagePropertyTIFFMake], "camera make leaked", file: file, line: line)
    XCTAssertNil(tiff[kCGImagePropertyTIFFModel], "camera model leaked", file: file, line: line)
    XCTAssertNil(tiff[kCGImagePropertyTIFFDateTime], "TIFF time leaked", file: file, line: line)
  }

  /// Guards the fixture itself: the input really carries what the output
  /// must not, or the "no GPS" assertions would prove nothing.
  private func assertCarriesCameraMetadata(
    _ data: Data, type: UTType, file: StaticString = #filePath, line: UInt = #line
  ) {
    XCTAssertEqual(typeIdentifier(of: data), type.identifier, file: file, line: line)
    let props = properties(of: data)
    XCTAssertEqual(
      (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue, 6, file: file, line: line)
    XCTAssertNotNil(props[kCGImagePropertyGPSDictionary], "fixture GPS", file: file, line: line)
    let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
    XCTAssertNotNil(
      exif[kCGImagePropertyExifDateTimeOriginal], "fixture capture time", file: file, line: line)
  }

  // MARK: - HEIC (every iPhone camera photo)

  func testHeicWithOrientation6AndGpsBecomesUprightJpegWithoutMetadata() throws {
    let heic = try encode(
      makeImage(width: 2000, height: 1500), as: .heic, properties: cameraProperties)
    assertCarriesCameraMetadata(heic, type: .heic)

    // The analysis size the Dart side asks for (kAnalysisLongSidePx, q85).
    let out = imageIODownscaleJpeg(heic, maxPx: 1568, quality: 85)
    assertUploadJpeg(out, srcW: 2000, srcH: 1500, maxPx: 1568)
  }

  func testHeicThumbnailSize() throws {
    let heic = try encode(
      makeImage(width: 2000, height: 1500), as: .heic, properties: cameraProperties)
    // The history thumbnail size (kThumbLongSidePx, q70).
    let out = imageIODownscaleJpeg(heic, maxPx: 160, quality: 70)
    assertUploadJpeg(out, srcW: 2000, srcH: 1500, maxPx: 160)
  }

  // MARK: - JPEG

  func testJpegWithOrientation6AndGpsBecomesUprightJpegWithoutMetadata() throws {
    let jpeg = try encode(
      makeImage(width: 1600, height: 1200), as: .jpeg, properties: cameraProperties)
    assertCarriesCameraMetadata(jpeg, type: .jpeg)

    let out = imageIODownscaleJpeg(jpeg, maxPx: 1568, quality: 85)
    assertUploadJpeg(out, srcW: 1600, srcH: 1200, maxPx: 1568)
  }

  func testSmallJpegIsNeverUpscaled() throws {
    let jpeg = try encode(
      makeImage(width: 400, height: 300), as: .jpeg, properties: cameraProperties)
    let out = imageIODownscaleJpeg(jpeg, maxPx: 1568, quality: 85)
    // Long side stays 400 (expectedLong = min(maxPx, 400)).
    assertUploadJpeg(out, srcW: 400, srcH: 300, maxPx: 1568)
  }

  // MARK: - PNG (screenshots; since run 7 every iOS photo tries ImageIO first)

  /// A portrait screenshot-sized PNG: capped to the analysis size, aspect
  /// kept, colours kept (top half red, bottom half blue), a JPEG.
  func testPngScreenshotBecomesCappedJpeg() throws {
    let w = 1179, h = 2556
    let ctx = CGContext(
      data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    ctx.fill(CGRect(x: 0, y: h / 2, width: w, height: h - h / 2))  // top half
    let png = try encode(ctx.makeImage()!, as: .png, properties: [:])
    XCTAssertEqual(typeIdentifier(of: png), UTType.png.identifier)

    let out = try XCTUnwrap(imageIODownscaleJpeg(png, maxPx: 1568, quality: 85))
    XCTAssertEqual(typeIdentifier(of: out), UTType.jpeg.identifier)
    let (ow, oh) = pixelSize(properties(of: out))
    XCTAssertEqual(oh, 1568, "long side capped")
    XCTAssertEqual(Double(ow), 1568.0 * Double(w) / Double(h), accuracy: 1.5, "aspect")
    XCTAssertTrue(isRed(pixel(of: out, x: ow / 2, y: oh / 8)), "top stays red")
    XCTAssertTrue(isBlue(pixel(of: out, x: ow / 2, y: oh - 1 - oh / 8)), "bottom stays blue")

    let thumb = try XCTUnwrap(imageIODownscaleJpeg(png, maxPx: 160, quality: 70))
    XCTAssertEqual(pixelSize(properties(of: thumb)).h, 160, "thumbnail size")
  }

  /// A Display-P3 PNG with transparency (a subject-lift cut-out, an app's
  /// UIGraphicsImageRenderer save): its transparent areas come out WHITE,
  /// as pure Dart and the sRGB path make them. The P3-to-sRGB redraw used
  /// a zero-filled context, so they came out black (run-7 review DP1).
  func testDisplayP3PngTransparencyBecomesWhite() throws {
    let size = 200
    let ctx = CGContext(
      data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.displayP3)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))
    ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
    ctx.fill(CGRect(x: 50, y: 50, width: 100, height: 100))
    let png = try encode(ctx.makeImage()!, as: .png, properties: [:])

    let out = try XCTUnwrap(imageIODownscaleJpeg(png, maxPx: 1568, quality: 85))
    let corner = pixel(of: out, x: 10, y: 10)
    XCTAssertTrue(
      corner.r > 240 && corner.g > 240 && corner.b > 240, "transparent corner \(corner)")
    let centre = pixel(of: out, x: size / 2, y: size / 2)
    XCTAssertTrue(
      centre.r < 20 && centre.g < 20 && centre.b < 20, "opaque black square \(centre)")
  }

  // MARK: - colour (every iPhone camera HEIC is Display P3)

  /// The centre pixel's RAW values — drawn into the image's own colour
  /// space, so nothing is colour-matched — and that space's name.
  private func rawCentre(of data: Data) -> (space: String?, rgb: (r: Int, g: Int, b: Int)) {
    let src = CGImageSourceCreateWithData(data as CFData, nil)!
    let image = CGImageSourceCreateImageAtIndex(src, 0, nil)!
    let space = image.colorSpace!
    let w = image.width
    let h = image.height
    var buf = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(
      data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let i = ((h / 2) * w + w / 2) * 4
    return (space.name as String?, (Int(buf[i]), Int(buf[i + 1]), Int(buf[i + 2])))
  }

  /// A P3 upload keeps P3 values behind a P3 profile, and whatever drops
  /// the profile (the owner's server re-encodes with PIL, which does) reads
  /// them as sRGB: washed-out colour. The engine codec ImageIO replaced
  /// handed over sRGB pixels; the downscaler must too.
  func testDisplayP3HeicBecomesSRGBPixels() throws {
    let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
    let ctx = CGContext(
      data: nil, width: 2000, height: 1500, bitsPerComponent: 8, bytesPerRow: 0,
      space: p3, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    // Pure sRGB red, which CoreGraphics stores in P3 as about (234, 51, 35).
    ctx.setFillColor(
      CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [1, 0, 0, 1])!)
    ctx.fill(CGRect(x: 0, y: 0, width: 2000, height: 1500))
    let heic = try encode(ctx.makeImage()!, as: .heic, properties: [:])

    // The fixture really is P3, its raw red visibly not sRGB red.
    let source = rawCentre(of: heic)
    XCTAssertEqual(source.space, CGColorSpace.displayP3 as String, "fixture colour space")
    XCTAssertGreaterThan(source.rgb.g, 35, "fixture raw green \(source.rgb)")

    let out = try XCTUnwrap(imageIODownscaleJpeg(heic, maxPx: 1568, quality: 85))
    let result = rawCentre(of: out)
    XCTAssertEqual(result.space, CGColorSpace.sRGB as String, "output colour space")
    let profile = properties(of: out)[kCGImagePropertyProfileName] as? String ?? ""
    XCTAssertTrue(profile.hasPrefix("sRGB"), "output profile \(profile)")
    // The raw values themselves are sRGB red: right even with the profile
    // thrown away.
    XCTAssertTrue(
      result.rgb.r > 240 && result.rgb.g < 25 && result.rgb.b < 25,
      "raw output pixel \(result.rgb)")
  }

  // MARK: - failures answer nil, never crash

  func testUnusableInputsReturnNil() {
    XCTAssertNil(imageIODownscaleJpeg(Data(), maxPx: 1568, quality: 85), "empty")
    XCTAssertNil(
      imageIODownscaleJpeg(Data((0..<4096).map { UInt8($0 & 0xFF) }), maxPx: 1568, quality: 85),
      "garbage")
    // A JPEG header with nothing after it.
    XCTAssertNil(
      imageIODownscaleJpeg(Data([0xFF, 0xD8, 0xFF, 0xE0]), maxPx: 1568, quality: 85),
      "truncated")
  }

  func testNonPositiveMaxPxReturnsNil() throws {
    let jpeg = try encode(makeImage(width: 400, height: 300), as: .jpeg, properties: [:])
    XCTAssertNil(imageIODownscaleJpeg(jpeg, maxPx: 0, quality: 85))
    XCTAssertNil(imageIODownscaleJpeg(jpeg, maxPx: -1, quality: 85))
  }

  // MARK: - the channel contract the Dart side calls

  /// lib/services/analyzer/platform_decode.dart downscaleViaImageIO sends
  /// {bytes, maxPx, quality} on 'dev.calorietracker/imageio' and expects a
  /// Uint8List (FlutterStandardTypedData) or nil.
  func testChannelNameMatchesDart() {
    XCTAssertEqual(ImageIOPlugin.channelName, "dev.calorietracker/imageio")
  }

  func testHandleDownscaleJpegRepliesWithTypedDataOnMain() throws {
    let heic = try encode(
      makeImage(width: 2000, height: 1500), as: .heic, properties: cameraProperties)
    let call = FlutterMethodCall(
      methodName: "downscaleJpeg",
      arguments: [
        "bytes": FlutterStandardTypedData(bytes: heic),
        "maxPx": 1568,
        "quality": 85,
      ])
    let replied = expectation(description: "reply")
    var reply: Any?
    var onMain = false
    ImageIOPlugin().handle(call) { value in
      reply = value
      onMain = Thread.isMainThread
      replied.fulfill()
    }
    wait(for: [replied], timeout: 15)
    XCTAssertTrue(onMain, "channel replies belong on the platform thread")
    guard let typed = reply as? FlutterStandardTypedData else {
      XCTFail("expected FlutterStandardTypedData, got \(String(describing: reply))")
      return
    }
    assertUploadJpeg(typed.data, srcW: 2000, srcH: 1500, maxPx: 1568)
  }

  func testHandleRepliesNilForBadArgumentsAndGarbage() {
    let cases: [Any?] = [
      nil,
      ["bytes": FlutterStandardTypedData(bytes: Data([1, 2, 3])), "maxPx": 1568, "quality": 85],
      ["maxPx": 1568, "quality": 85],  // no bytes
      ["bytes": FlutterStandardTypedData(bytes: Data([1])), "quality": 85],  // no maxPx
    ]
    for (i, args) in cases.enumerated() {
      let replied = expectation(description: "reply \(i)")
      var reply: Any? = "unset"
      ImageIOPlugin().handle(FlutterMethodCall(methodName: "downscaleJpeg", arguments: args)) {
        reply = $0
        replied.fulfill()
      }
      wait(for: [replied], timeout: 15)
      XCTAssertNil(reply, "case \(i) must reply nil")
    }
  }

  func testUnknownMethodIsNotImplemented() {
    let replied = expectation(description: "reply")
    var reply: Any?
    ImageIOPlugin().handle(FlutterMethodCall(methodName: "nope", arguments: nil)) {
      reply = $0
      replied.fulfill()
    }
    wait(for: [replied], timeout: 5)
    XCTAssertTrue((reply as AnyObject?) === FlutterMethodNotImplemented)
  }
}

/// The on-device food check (ImageIOPlugin.swift foodScore, design G3):
/// the label table against the classifier's own identifiers, where the
/// request runs, and every way a check ends. Inference itself is mocked
/// except in one test, which skips where the runtime has no inference
/// context (some simulators).
class ImageIOFoodScoreTests: XCTestCase {

  /// app/lib/services/photo/food_prefilter.dart, read from the source tree:
  /// the ONE label table (the Dart side sends it with every call).
  private func dartFoodLabels(file: StaticString = #filePath, line: UInt = #line) throws
    -> [String]
  {
    let app = URL(fileURLWithPath: "\(#filePath)")
      .deletingLastPathComponent()  // RunnerTests
      .deletingLastPathComponent()  // ios
      .deletingLastPathComponent()  // app
    let dart = app.appendingPathComponent("lib/services/photo/food_prefilter.dart")
    let source = try String(contentsOf: dart, encoding: .utf8)
    guard let start = source.range(of: "const List<String> kFoodLabels = ["),
      let end = source.range(of: "];", range: start.upperBound..<source.endIndex)
    else {
      XCTFail("no kFoodLabels table in \(dart.path)", file: file, line: line)
      return []
    }
    let body = String(source[start.upperBound..<end.lowerBound])
    let regex = try NSRegularExpression(pattern: "'([a-z_]+)'")
    return regex.matches(in: body, range: NSRange(body.startIndex..., in: body)).compactMap {
      Range($0.range(at: 1), in: body).map { String(body[$0]) }
    }
  }

  /// A width x height JPEG of one colour (orange unless [gray] is given).
  private func jpeg(width: Int = 640, height: Int = 480, gray: CGFloat? = nil) -> Data {
    let ctx = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    if let gray {
      ctx.setFillColor(red: gray, green: gray, blue: gray, alpha: 1)
    } else {
      ctx.setFillColor(red: 0.9, green: 0.5, blue: 0.1, alpha: 1)
    }
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let out = NSMutableData()
    let dest = CGImageDestinationCreateWithData(
      out as CFMutableData, "public.jpeg" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    XCTAssertTrue(CGImageDestinationFinalize(dest))
    return out as Data
  }

  private let labels: Set<String> = ["food", "pizza", "plate"]

  // MARK: - the label table

  func testEveryFoodLabelIsAClassTheClassifierKnows() throws {
    let table = try dartFoodLabels()
    XCTAssertGreaterThan(table.count, 100, "the table was not read whole")
    XCTAssertEqual(table.first, "food")
    XCTAssertEqual(Set(table).count, table.count, "duplicates")
    let known = Set(try VNClassifyImageRequest().supportedIdentifiers())
    XCTAssertFalse(known.isEmpty)
    let unknown = table.filter { !known.contains($0) }
    XCTAssertEqual(unknown, [], "not classes VNClassifyImageRequest knows")
  }

  // MARK: - where the request runs

  func testComputeChoice() {
    XCTAssertEqual(imageIOFoodComputeChoice(cpuOnEveryStage: true, background: false), .cpu)
    XCTAssertEqual(imageIOFoodComputeChoice(cpuOnEveryStage: true, background: true), .cpu)
    XCTAssertEqual(
      imageIOFoodComputeChoice(cpuOnEveryStage: false, background: false), .defaultDevices)
    XCTAssertEqual(
      imageIOFoodComputeChoice(cpuOnEveryStage: false, background: true), .deferGPU)
  }

  /// The real request lists a CPU device for every stage (iOS 17+), so the
  /// background run can classify at all; and after imageIOUseCPU every
  /// stage is set to it.
  func testTheClassifierCanRunOnTheCPU() throws {
    let request = VNClassifyImageRequest()
    XCTAssertTrue(imageIOCPUOnEveryStage(request))
    imageIOUseCPU(request)
    if #available(iOS 17.0, *) {
      let stages = try request.supportedComputeStageDevices
      XCTAssertFalse(stages.isEmpty)
      for stage in stages.keys {
        guard let device = request.computeDevice(for: stage) else {
          XCTFail("stage \(stage) has no device set")
          continue
        }
        if case .cpu = device {
        } else {
          XCTFail("stage \(stage) runs on \(device), not the CPU")
        }
      }
    } else {
      XCTAssertTrue(request.usesCPUOnly)
    }
  }

  /// [b, g, r] of the pixel at (x, y) of a 32BGRA [buffer] (its fourth
  /// byte is skipped: the buffer is opaque).
  private func bgr(_ buffer: CVPixelBuffer, x: Int, y: Int) -> [UInt8] {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else { return [] }
    let row = base.advanced(by: y * CVPixelBufferGetBytesPerRow(buffer))
    let pixel = row.advanced(by: x * 4).assumingMemoryBound(to: UInt8.self)
    return (0..<3).map { pixel[$0] }
  }

  /// What Vision is shown: the image itself, drawn on the CPU into plain
  /// memory. No IOSurface, and never the CGImage, whose scaling Vision does
  /// with a GPU command buffer even with every stage on the CPU: where iOS
  /// refuses that work (a background app) the request still runs, on a
  /// black frame or the previous image's.
  func testTheVisionInputIsTheImageDrawnOnTheCPU() throws {
    let thumb = try XCTUnwrap(imageIOThumbnail(jpeg(), maxPx: 360))
    let buffer = try XCTUnwrap(imageIOVisionInput(thumb))
    XCTAssertEqual(CVPixelBufferGetWidth(buffer), thumb.width)
    XCTAssertEqual(CVPixelBufferGetHeight(buffer), thumb.height)
    XCTAssertEqual(CVPixelBufferGetPixelFormatType(buffer), kCVPixelFormatType_32BGRA)
    XCTAssertNil(CVPixelBufferGetIOSurface(buffer), "plain memory, nothing a GPU owns")
    // The JPEG's orange (0.9, 0.5, 0.1), within JPEG rounding.
    let centre = bgr(buffer, x: thumb.width / 2, y: thumb.height / 2)
    XCTAssertEqual(centre.count, 3)
    for (got, want) in zip(centre, [26, 128, 230] as [Int]) {
      XCTAssertEqual(Int(got), want, accuracy: 6, "BGR \(centre)")
    }
  }

  func testTheVisionInputLaysTransparencyOverWhite() throws {
    let ctx = try XCTUnwrap(
      CGContext(
        data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.clear(CGRect(x: 0, y: 0, width: 8, height: 8))
    let buffer = try XCTUnwrap(imageIOVisionInput(try XCTUnwrap(ctx.makeImage())))
    XCTAssertEqual(bgr(buffer, x: 4, y: 4), [255, 255, 255])
  }

  // MARK: - every way a check ends

  func testScoreIsTheBestFoodLabelAndTopTheBestFive() {
    let score = imageIOFoodScoreOf(
      [
        ("outdoor", 0.9), ("sky", 0.8), ("plate", 0.3), ("food", 0.25), ("tree", 0.2),
        ("road", 0.1), ("pizza", 0.05),
      ], labels: labels)
    XCTAssertEqual(score.status, "ok")
    XCTAssertEqual(score.score!, 0.3, accuracy: 1e-6)
    XCTAssertEqual(score.top.map(\.id), ["outdoor", "sky", "plate", "food", "tree"])
    let none = imageIOFoodScoreOf([("sky", 0.9)], labels: labels)
    XCTAssertEqual(none.score, 0, "no food class scored")
    let clamped = imageIOFoodScoreOf([("food", 1.5), ("sky", -1)], labels: labels)
    XCTAssertEqual(clamped.score, 1)
    XCTAssertEqual(clamped.top.map(\.conf), [1, 0])
  }

  func testMockedClassifierAnswers() {
    var sawBackground: [Bool] = []
    let ok = imageIOFoodScore(jpeg(), maxPx: 360, labels: labels, background: true) {
      image, background in
      sawBackground.append(background)
      XCTAssertLessThanOrEqual(max(image.width, image.height), 360, "the thumbnail")
      return .observations([("pizza", 0.7), ("plate", 0.2)])
    }
    XCTAssertEqual(ok.status, "ok")
    XCTAssertEqual(ok.score!, 0.7, accuracy: 1e-6)
    XCTAssertEqual(sawBackground, [true])

    let deferred = imageIOFoodScore(jpeg(), maxPx: 360, labels: labels, background: true) {
      _, _ in .deferGPU
    }
    XCTAssertEqual(deferred, .deferredGPU)

    let unsupported = imageIOFoodScore(jpeg(), maxPx: 360, labels: labels, background: false) {
      _, _ in
      throw NSError(domain: VNErrorDomain, code: VNErrorCode.unsupportedRevision.rawValue)
    }
    XCTAssertEqual(unsupported, .unsupported)

    let failed = imageIOFoodScore(jpeg(), maxPx: 360, labels: labels, background: false) {
      _, _ in
      throw NSError(domain: VNErrorDomain, code: VNErrorCode.internalError.rawValue)
    }
    XCTAssertEqual(failed, .error)
  }

  func testATimeoutIsAnError() {
    let queue = DispatchQueue(label: "test.vision.slow")
    let started = Date()
    let slow = imageIOFoodScore(
      jpeg(), maxPx: 360, labels: labels, background: false, timeout: 0.2, queue: queue
    ) { _, _ in
      Thread.sleep(forTimeInterval: 1.5)
      return .observations([("food", 0.9)])
    }
    XCTAssertEqual(slow, .error)
    XCTAssertLessThan(Date().timeIntervalSince(started), 1.0, "it did not wait the sleep out")
    // A check queued behind the stuck one times out too, instead of piling
    // up more work.
    let behind = imageIOFoodScore(
      jpeg(), maxPx: 360, labels: labels, background: false, timeout: 0.2, queue: queue
    ) { _, _ in .observations([("food", 0.9)]) }
    XCTAssertEqual(behind, .error)
  }

  func testUnusableInputsAreErrorsWithoutClassifying() {
    var calls = 0
    let classify: ImageIOClassifier = { _, _ in
      calls += 1
      return .observations([("food", 0.9)])
    }
    XCTAssertEqual(
      imageIOFoodScore(Data([1, 2, 3]), maxPx: 360, labels: labels, background: false,
        classify: classify), .error)
    XCTAssertEqual(
      imageIOFoodScore(Data(), maxPx: 360, labels: labels, background: false,
        classify: classify), .error)
    XCTAssertEqual(
      imageIOFoodScore(jpeg(), maxPx: 360, labels: [], background: false, classify: classify),
      .error)
    XCTAssertEqual(
      imageIOFoodScore(jpeg(), maxPx: 0, labels: labels, background: false, classify: classify),
      .error)
    XCTAssertEqual(calls, 0)
  }

  /// The real classifier on this runtime: a reply of real classes, or a
  /// skip where the runtime cannot run inference at all — or is blind
  /// ([ImageIOBlindCheck]; the iOS 26.2 simulator's is).
  func testRealClassifierOnThisRuntime() throws {
    guard let thumb = imageIOThumbnail(jpeg(), maxPx: 360) else {
      return XCTFail("thumbnail")
    }
    let answer: ImageIOClassification
    do {
      answer = try imageIOVisionClassify(thumb, background: false)
    } catch {
      if imageIOFoodUnsupported(error) {
        throw XCTSkip("this runtime's classifier cannot run, or is blind: \(error)")
      }
      throw XCTSkip("no inference context on this runtime: \(error)")
    }
    guard case .observations(let observations) = answer else {
      return XCTFail("the foreground never defers")
    }
    XCTAssertFalse(observations.isEmpty)
    for (_, conf) in observations {
      XCTAssertTrue((0...1).contains(conf))
    }
  }

  // MARK: - the blind check

  /// kFoodThreshold, read from food_prefilter.dart like the label table.
  private func dartFoodThreshold() throws -> Double {
    let app = URL(fileURLWithPath: "\(#filePath)")
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let source = try String(
      contentsOf: app.appendingPathComponent("lib/services/photo/food_prefilter.dart"),
      encoding: .utf8)
    let regex = try NSRegularExpression(
      pattern: "const double kFoodThreshold = ([0-9.]+);")
    guard
      let match = regex.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)),
      let range = Range(match.range(at: 1), in: source),
      let value = Double(source[range])
    else {
      XCTFail("no kFoodThreshold in food_prefilter.dart")
      return 0
    }
    return value
  }

  /// A drawn plate of food, as JPEG: a cream table, a white plate with a
  /// rim, and round pieces of food in four colours — the shape of
  /// app/test_live/fixtures/plate.jpg, drawn here so the check needs no
  /// file and runs on a device as well. On a Mac's classifier it scores
  /// plate / tableware 0.29 from the CPU-drawn input (2026-11-11; 0.36 when
  /// Vision was handed the CGImage): over kFoodThreshold (0.10) by more
  /// than twice.
  private func drawnPlateJpeg(width: Int = 1200, height: Int = 900) throws -> Data {
    let ctx = try XCTUnwrap(
      CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let w = CGFloat(width)
    let h = CGFloat(height)
    func fill(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) {
      ctx.setFillColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }
    fill(236, 228, 216)  // the table
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    let plate = CGRect(x: w * 0.21, y: h * 0.17, width: w * 0.58, height: h * 0.66)
    fill(200, 200, 200)  // the rim's edge
    ctx.fillEllipse(in: plate)
    fill(249, 249, 248)
    ctx.fillEllipse(in: plate.insetBy(dx: 5, dy: 5))
    ctx.setStrokeColor(red: 0.88, green: 0.88, blue: 0.88, alpha: 1)
    ctx.setLineWidth(3)
    ctx.strokeEllipse(in: plate.insetBy(dx: w * 0.065, dy: h * 0.087))
    // The food: a fixed scatter (a small LCG: every run draws the same).
    let colours: [(CGFloat, CGFloat, CGFloat)] = [
      (228, 200, 92), (216, 120, 60), (90, 145, 60), (160, 90, 40),
    ]
    var seed: UInt64 = 20_261_024
    func next() -> CGFloat {
      seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return CGFloat(seed >> 33) / CGFloat(UInt64(1) << 31)
    }
    for i in 0..<48 {
      let (r, g, b) = colours[i % colours.count]
      fill(r, g, b)
      let radius = 14 + next() * 26
      let x = w * (0.34 + next() * 0.32)
      let y = h * (0.36 + next() * 0.30)
      ctx.fillEllipse(
        in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }
    let out = NSMutableData()
    let dest = try XCTUnwrap(
      CGImageDestinationCreateWithData(out as CFMutableData, "public.jpeg" as CFString, 1, nil))
    CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()), nil)
    XCTAssertTrue(CGImageDestinationFinalize(dest))
    return out as Data
  }

  /// The mean grey of [image] (0 black … 1 white), drawn into 8x8.
  private func meanGray(_ image: CGImage) -> Float {
    var pixels = [UInt8](repeating: 0, count: 8 * 8 * 4)
    pixels.withUnsafeMutableBytes { buffer in
      let ctx = CGContext(
        data: buffer.baseAddress, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
      ctx?.draw(image, in: CGRect(x: 0, y: 0, width: 8, height: 8))
    }
    var sum = 0
    for (i, value) in pixels.enumerated() where i % 4 != 3 { sum += Int(value) }
    return Float(sum) / Float(8 * 8 * 3 * 255)
  }

  func testSameAnswer() {
    let night: [(String, Float)] = [("outdoor", 0.49), ("night_sky", 0.49), ("moon", 0.18)]
    XCTAssertTrue(imageIOSameAnswer(night, night))
    XCTAssertTrue(
      imageIOSameAnswer(night, [("night_sky", 0.47), ("outdoor", 0.52), ("moon", 0.16)]),
      "the simulator's two calls differ by ~0.004: still the same answer")
    XCTAssertFalse(
      imageIOSameAnswer(night, [("outdoor", 0.49), ("night_sky", 0.49), ("moon", 0.10)]))
    XCTAssertFalse(
      imageIOSameAnswer(night, [("outdoor", 0.49), ("night_sky", 0.49)]),
      "a class one left out counts as 0")
    XCTAssertTrue(
      imageIOSameAnswer([("moon", 0.03)], []), "a missing class near 0 is the same")
    XCTAssertTrue(imageIOSameAnswer([], []), "two empty answers say nothing apart")
    XCTAssertFalse(
      imageIOSameAnswer(night, [("machine", 0.02), ("vehicle", 0.02)]),
      "what a Mac answers a black and a white frame")
  }

  func testTheProbesAreBlackAndWhite() throws {
    let black = try XCTUnwrap(imageIOFlatProbe(gray: 0))
    let white = try XCTUnwrap(imageIOFlatProbe(gray: 1))
    XCTAssertEqual(meanGray(black), 0, accuracy: 0.01)
    XCTAssertEqual(meanGray(white), 1, accuracy: 0.01)
  }

  func testABlindClassifierIsFoundOnceAndKept() throws {
    let check = ImageIOBlindCheck()
    XCTAssertNil(check.known(background: false))
    var shown: [Float] = []
    let blind: (CGImage) throws -> [(String, Float)] = { image in
      shown.append(self.meanGray(image))
      return [("outdoor", 0.49), ("night_sky", 0.49)]
    }
    XCTAssertFalse(try check.seesInput(background: false, blind))
    XCTAssertEqual(shown.count, 2, "one black and one white probe")
    XCTAssertEqual(shown.min() ?? -1, 0, accuracy: 0.01)
    XCTAssertEqual(shown.max() ?? -1, 1, accuracy: 0.01)
    XCTAssertEqual(check.known(background: false), false)
    XCTAssertFalse(try check.seesInput(background: false, blind))
    XCTAssertEqual(shown.count, 2, "the verdict is kept: no probe again")
  }

  func testAClassifierThatSeesIsFoundOnceAndKept() throws {
    let check = ImageIOBlindCheck()
    var calls = 0
    let sees: (CGImage) throws -> [(String, Float)] = { image in
      calls += 1
      return self.meanGray(image) < 0.5
        ? [("outdoor", 0.49), ("night_sky", 0.49)] : [("machine", 0.02)]
    }
    XCTAssertTrue(try check.seesInput(background: false, sees))
    XCTAssertTrue(try check.seesInput(background: false, sees))
    XCTAssertEqual(calls, 2)
    XCTAssertEqual(check.known(background: false), true)
  }

  func testAProbeThatThrowsKeepsNoVerdict() throws {
    let check = ImageIOBlindCheck()
    let failing: (CGImage) throws -> [(String, Float)] = { _ in
      throw NSError(domain: VNErrorDomain, code: VNErrorCode.internalError.rawValue)
    }
    XCTAssertThrowsError(try check.seesInput(background: false, failing))
    XCTAssertNil(check.known(background: false), "asked again next time")
    XCTAssertTrue(
      try check.seesInput(background: false) {
        self.meanGray($0) < 0.5 ? [("a", 0.9)] : [("b", 0.9)]
      })
  }

  /// The app's engine and the background refresh's headless one share the
  /// process, and the GPU takes work only in the foreground: a verdict
  /// found in one state says nothing about the other. A foreground "sees"
  /// once vouched for a background shown black frames (every glasses photo
  /// there not food, for good); a background "blind" once made every later
  /// foreground check unsupported until the process ended.
  func testTheForegroundAndTheBackgroundEachGetTheirOwnVerdict() throws {
    let sees: (CGImage) throws -> [(String, Float)] = {
      self.meanGray($0) < 0.5 ? [("outdoor", 0.49), ("night_sky", 0.49)] : [("machine", 0.02)]
    }
    let blind: (CGImage) throws -> [(String, Float)] = { _ in [("outdoor", 0.49)] }

    let foregroundFirst = ImageIOBlindCheck()
    XCTAssertTrue(try foregroundFirst.seesInput(background: false, sees))
    XCTAssertNil(foregroundFirst.known(background: true), "the background is still unknown")
    XCTAssertFalse(try foregroundFirst.seesInput(background: true, blind))
    XCTAssertEqual(foregroundFirst.known(background: false), true)
    XCTAssertEqual(foregroundFirst.known(background: true), false)

    let backgroundFirst = ImageIOBlindCheck()
    XCTAssertFalse(try backgroundFirst.seesInput(background: true, blind))
    XCTAssertNil(backgroundFirst.known(background: false), "the foreground is still unknown")
    XCTAssertTrue(try backgroundFirst.seesInput(background: false, sees))
    XCTAssertEqual(backgroundFirst.known(background: true), false)

    // Through the check: the photo itself is only shown where it is seen.
    let plate: [(String, Float)] = [("plate", 0.32), ("food", 0.12)]
    let thumb = try XCTUnwrap(imageIOThumbnail(jpeg(), maxPx: 360))
    let fresh = ImageIOBlindCheck()
    XCTAssertTrue(try fresh.seesInput(background: false, sees))
    var photoShown = 0
    let blindInTheBackground: (CGImage) throws -> [(String, Float)] = { image in
      if image === thumb {
        photoShown += 1
        return [("outdoor", 0.49), ("night_sky", 0.49)]
      }
      return try blind(image)
    }
    XCTAssertThrowsError(
      try imageIOClassifySeeing(
        thumb, background: true, blindCheck: fresh, run: blindInTheBackground)
    ) { XCTAssertTrue(imageIOFoodUnsupported($0), "\($0)") }
    XCTAssertEqual(photoShown, 0, "a blind state never looks at the photo")
    let seen = try imageIOClassifySeeing(thumb, background: false, blindCheck: fresh) { image in
      image === thumb ? plate : try sees(image)
    }
    guard case .observations(let observations) = seen else {
      return XCTFail("the foreground still sees")
    }
    XCTAssertEqual(observations.map(\.0), ["plate", "food"])
  }

  /// A photo the classifier answers as it answered the black probe reached
  /// it as a black frame (or was one): no answer, never "not food". On a
  /// Mac a black frame scores food 0.0007, which would skip the photo for
  /// good.
  func testAPhotoAnsweredAsTheBlackProbeIsUnsupported() throws {
    let blackAnswer: [(String, Float)] = [("outdoor", 0.49), ("night_sky", 0.49)]
    let check = ImageIOBlindCheck()
    let thumb = try XCTUnwrap(imageIOThumbnail(jpeg(), maxPx: 360))
    var photo: [(String, Float)] = [("night_sky", 0.47), ("outdoor", 0.51)]
    let run: (CGImage) throws -> [(String, Float)] = { image in
      if image === thumb { return photo }
      return self.meanGray(image) < 0.5 ? blackAnswer : [("machine", 0.02)]
    }
    XCTAssertFalse(check.isBlackProbeAnswer(blackAnswer, background: false), "no probe yet")
    XCTAssertThrowsError(
      try imageIOClassifySeeing(thumb, background: false, blindCheck: check, run: run)
    ) { XCTAssertTrue(imageIOFoodUnsupported($0), "\($0)") }
    XCTAssertEqual(check.known(background: false), true, "the classifier sees")
    XCTAssertFalse(
      check.isBlackProbeAnswer(blackAnswer, background: true), "the other state has no probe")

    photo = [("outdoor", 0.49), ("night_sky", 0.30)]  // a real night: not the black frame
    guard
      case .observations(let observations) = try imageIOClassifySeeing(
        thumb, background: false, blindCheck: check, run: run)
    else { return XCTFail("observations") }
    XCTAssertEqual(observations.map(\.0), ["outdoor", "night_sky"])
  }

  /// The real check on a black photo, wherever it runs: never ok. Before
  /// 2026-11-11 a classifier that sees answered it ok, food 0.0007 (a
  /// Mac's): exactly what a photo that reached Vision as a black frame
  /// gets, and "not food" skips it for good.
  func testAPhotoSeenAsABlackFrameIsNeverNotFood() throws {
    let check = ImageIOBlindCheck()
    for background in [false, true] {
      let score = imageIOFoodScore(
        jpeg(gray: 0), maxPx: 360, labels: labels, background: background, timeout: 15
      ) { image, background in
        try imageIOVisionClassify(image, background: background, blindCheck: check)
      }
      XCTAssertNotEqual(score.status, "ok", "background \(background): \(score)")
    }
  }

  /// A blind verdict stops the production classifier before it looks at
  /// the photo, with the error that reads as unsupported; the check then
  /// answers unsupported, and the Dart side lets the photo through.
  func testABlindClassifierIsUnsupportedNeverNotFood() throws {
    let check = ImageIOBlindCheck()
    XCTAssertFalse(try check.seesInput(background: false) { _ in [("outdoor", 0.49)] })
    let thumb = try XCTUnwrap(imageIOThumbnail(jpeg(), maxPx: 360))
    XCTAssertThrowsError(try imageIOVisionClassify(thumb, background: false, blindCheck: check)) {
      XCTAssertTrue(imageIOFoodUnsupported($0), "\($0)")
    }
    XCTAssertTrue(imageIOFoodUnsupported(imageIOBlindClassifierError))
    XCTAssertFalse(
      imageIOFoodUnsupported(NSError(domain: imageIOBlindClassifierError.domain, code: 2)))
    let score = imageIOFoodScore(jpeg(), maxPx: 360, labels: labels, background: false) {
      image, background in
      try imageIOVisionClassify(image, background: background, blindCheck: check)
    }
    XCTAssertEqual(score, .unsupported)
  }

  /// The check this runtime really runs, on a drawn plate of food: either
  /// it scores the plate as food, or it gives no answer at all (unsupported
  /// or error: the photo goes on unchecked). Never ok below the threshold —
  /// a blind or broken classifier that answers "not food" would tombstone
  /// every glasses photo for good. On the iOS 26.2 simulator the classifier
  /// is blind, so this is unsupported there; on a device it is ok.
  func testTheRealCheckNeverCallsAPlateOfFoodNotFood() throws {
    let labels = Set(try dartFoodLabels())
    let threshold = try dartFoodThreshold()
    XCTAssertEqual(threshold, 0.10, accuracy: 0.05, "the threshold this test was sized for")
    let plate = try drawnPlateJpeg()
    let score = imageIOFoodScore(
      plate, maxPx: 360, labels: labels, background: false, timeout: 15)
    let seen =
      ImageIOBlindCheck.shared.known(background: false).map { $0 ? "sees" : "blind" }
      ?? "not checked"
    print(
      "real food check on a drawn plate: \(score.status) \(score.score ?? -1) "
        + "[\(score.top.map { "\($0.id) \($0.conf)" }.joined(separator: ", "))] "
        + "classifier: \(seen)")
    switch score.status {
    case "ok":
      XCTAssertGreaterThanOrEqual(score.score ?? -1, threshold, "a plate of food, not food")
      XCTAssertEqual(ImageIOBlindCheck.shared.known(background: false), true)
    case "unsupported", "error":
      break  // no answer: fail open
    default:
      XCTFail("the foreground never defers: \(score.status)")
    }
  }

  // MARK: - the channel

  private func call(_ plugin: ImageIOPlugin, _ args: Any?) -> (reply: Any?, onMain: Bool) {
    let replied = expectation(description: "reply")
    var reply: Any?
    var onMain = false
    plugin.handle(FlutterMethodCall(methodName: "foodScore", arguments: args)) {
      reply = $0
      onMain = Thread.isMainThread
      replied.fulfill()
    }
    wait(for: [replied], timeout: 15)
    return (reply, onMain)
  }

  func testHandleFoodScoreRepliesAMapOnMain() {
    var sawBackground: [Bool] = []
    let plugin = ImageIOPlugin(isBackground: { false }) { _, background in
      sawBackground.append(background)
      return .observations([("food", 0.42), ("outdoor", 0.1)])
    }
    let (reply, onMain) = call(
      plugin,
      [
        "bytes": FlutterStandardTypedData(bytes: jpeg()), "maxPx": 360,
        "labels": ["food", "pizza"], "background": false,
      ])
    XCTAssertTrue(onMain, "channel replies belong on the platform thread")
    let map = reply as? [String: Any]
    XCTAssertEqual(map?["status"] as? String, "ok")
    XCTAssertEqual(map?["score"] as? Double ?? -1, 0.42, accuracy: 1e-6)
    let top = map?["top"] as? [[String: Any]]
    XCTAssertEqual(top?.first?["id"] as? String, "food")
    XCTAssertEqual(sawBackground, [false])
  }

  func testTheBackgroundIsWhatEitherSideSays() {
    var sawBackground: [Bool] = []
    let classify: ImageIOClassifier = { _, background in
      sawBackground.append(background)
      return background ? .deferGPU : .observations([("food", 0.5)])
    }
    let args: (Bool) -> [String: Any] = {
      [
        "bytes": FlutterStandardTypedData(bytes: self.jpeg()), "labels": ["food"],
        "background": $0,
      ]
    }
    let inBackground = ImageIOPlugin(isBackground: { true }, classify: classify)
    let inForeground = ImageIOPlugin(isBackground: { false }, classify: classify)
    XCTAssertEqual(
      (call(inBackground, args(false)).reply as? [String: Any])?["status"] as? String,
      "deferred_gpu")
    XCTAssertEqual(
      (call(inForeground, args(true)).reply as? [String: Any])?["status"] as? String,
      "deferred_gpu")
    XCTAssertEqual(
      (call(inForeground, args(false)).reply as? [String: Any])?["status"] as? String, "ok")
    XCTAssertEqual(sawBackground, [true, true, false])
  }

  func testHandleFoodScoreBadArgumentsAreErrors() {
    let plugin = ImageIOPlugin(isBackground: { false }) { _, _ in
      XCTFail("nothing to classify")
      return .observations([])
    }
    let cases: [Any?] = [
      nil,
      ["labels": ["food"]],  // no bytes
      ["bytes": FlutterStandardTypedData(bytes: jpeg())],  // no labels
      ["bytes": FlutterStandardTypedData(bytes: jpeg()), "labels": [String]()],
      ["bytes": FlutterStandardTypedData(bytes: Data([1])), "labels": ["food"]],
    ]
    for (i, args) in cases.enumerated() {
      let map = call(plugin, args).reply as? [String: Any]
      XCTAssertEqual(map?["status"] as? String, "error", "case \(i)")
    }
  }
}

/// The background run's launch stamp (AppDelegate.stampBackgroundLaunch):
/// Dart reads it as prefs 'background.native_launch_iso' and counts the
/// run's time budgets from it (lib/ui/background_glue.dart).
class BackgroundLaunchStampTests: XCTestCase {
  func testStampIsUtcIsoWithMillisecondsUnderTheSharedPreferencesKey() {
    XCTAssertEqual(
      AppDelegate.backgroundLaunchDefaultsKey, "flutter.background.native_launch_iso")
    let suite = "BackgroundLaunchStampTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date(timeIntervalSince1970: 1_792_400_000.25)
    AppDelegate.stampBackgroundLaunch(defaults, now: now)
    let stamp = defaults.string(forKey: AppDelegate.backgroundLaunchDefaultsKey)
    XCTAssertNotNil(stamp)
    // The shape Dart's DateTime.parse reads as a UTC instant.
    XCTAssertNotNil(
      stamp!.range(
        of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$"#, options: .regularExpression),
      stamp!)
    let parse = ISO8601DateFormatter()
    parse.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    XCTAssertEqual(
      parse.date(from: stamp!)!.timeIntervalSince1970, now.timeIntervalSince1970,
      accuracy: 0.001)
  }
}

/// The backup-excluded local store's directory (AppDelegate
/// .prepareLocalStore, design F1): Dart's LocalNoBackupStore writes only
/// into a directory this made and flagged, so a missing flag would put
/// location hints and the device-bound photo change token into backups.
class LocalStoreDirectoryTests: XCTestCase {
  private var scratch: URL!

  override func setUpWithError() throws {
    scratch = FileManager.default.temporaryDirectory
      .appendingPathComponent("LocalStoreDirectoryTests.\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: scratch)
  }

  private func isExcluded(_ url: URL) throws -> Bool? {
    var fresh = url
    fresh.removeAllCachedResourceValues()
    return try fresh.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
  }

  func testNameMatchesDart() {
    XCTAssertEqual(AppDelegate.localStoreDirectoryName, "bitewise_local")
  }

  func testCreatesTheDirectoryExcludedFromBackup() throws {
    let made = try XCTUnwrap(AppDelegate.prepareLocalStore(in: scratch))
    XCTAssertEqual(made.lastPathComponent, "bitewise_local")
    XCTAssertEqual(made.deletingLastPathComponent().standardizedFileURL.path,
                   scratch.standardizedFileURL.path)
    var isDirectory: ObjCBool = false
    XCTAssertTrue(FileManager.default.fileExists(atPath: made.path, isDirectory: &isDirectory))
    XCTAssertTrue(isDirectory.boolValue)
    XCTAssertEqual(try isExcluded(made), true)
  }

  func testIdempotentAndReappliesAClearedFlagWithoutTouchingDocuments() throws {
    var made = try XCTUnwrap(AppDelegate.prepareLocalStore(in: scratch))
    let document = made.appendingPathComponent("photo_change_cursor.json")
    try Data(#"{"v":1}"#.utf8).write(to: document)
    // A restore or an older build left the flag off.
    var off = URLResourceValues()
    off.isExcludedFromBackup = false
    try made.setResourceValues(off)
    XCTAssertEqual(try isExcluded(made), false)

    XCTAssertNotNil(AppDelegate.prepareLocalStore(in: scratch))
    XCTAssertNotNil(AppDelegate.prepareLocalStore(in: scratch))
    XCTAssertEqual(try isExcluded(made), true)
    XCTAssertEqual(try Data(contentsOf: document), Data(#"{"v":1}"#.utf8))
  }

  func testFailuresReturnNilAndNeverThrow() throws {
    XCTAssertNil(AppDelegate.prepareLocalStore(in: nil))
    // A file where the directory belongs.
    try Data("in the way".utf8).write(
      to: scratch.appendingPathComponent(AppDelegate.localStoreDirectoryName))
    XCTAssertNil(AppDelegate.prepareLocalStore(in: scratch))
  }

  /// The test host is the app itself, so its launch already ran the real
  /// call: the store's directory under Application Support is there and
  /// flagged.
  func testTheAppLaunchPreparedTheRealDirectory() throws {
    let support = try XCTUnwrap(
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
    let real = support.appendingPathComponent(
      AppDelegate.localStoreDirectoryName, isDirectory: true)
    var isDirectory: ObjCBool = false
    XCTAssertTrue(FileManager.default.fileExists(atPath: real.path, isDirectory: &isDirectory))
    XCTAssertTrue(isDirectory.boolValue)
    XCTAssertEqual(try isExcluded(real), true)
  }
}

/// The notification center tells only its delegate about a tap on one of
/// the app's cards, or a card that comes while the app is open, and
/// flutter_local_notifications hears either only through the
/// FlutterAppDelegate (AppDelegate.swift, 2026-11-28). Up to 1.8.0 nothing
/// set it: the delegate was nil, a tap only opened the app and a card that
/// came while it was open was dropped. The test host is the app itself,
/// so its launch already ran the real call.
class NotificationCenterDelegateTests: XCTestCase {
  /// SPIKE BUILD: through the proxy that keeps the mealtime reminder's
  /// button for itself (MealtimeSpike.swift) and hands everything else to
  /// the app delegate.
  func testTheAppLaunchMadeTheAppDelegateTheNotificationCentersDelegate() throws {
    let app = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
    let center = try XCTUnwrap(
      UNUserNotificationCenter.current().delegate,
      "nobody hears taps or cards that come while the app is open")
    XCTAssertTrue(center === AppDelegate.notificationProxy)
    XCTAssertTrue(AppDelegate.notificationProxy.next === app)
  }

  /// What the plugin needs from it: the FlutterAppDelegate's two
  /// notification-center methods, which hand each event to the plugins.
  func testTheAppDelegateAnswersBothNotificationCenterCalls() throws {
    let app = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
    XCTAssertTrue(app.responds(
      to: #selector(UNUserNotificationCenterDelegate.userNotificationCenter(
        _:didReceive:withCompletionHandler:))))
    XCTAssertTrue(app.responds(
      to: #selector(UNUserNotificationCenterDelegate.userNotificationCenter(
        _:willPresent:withCompletionHandler:))))
  }

  /// SPIKE BUILD (iOS review, 2026-11-29): the proxy is what the center
  /// calls. Should its methods stop matching the protocol's (a Sendable
  /// change, say), cards shown while the app is open and every tap would
  /// be dropped with no error.
  func testTheProxyAnswersEveryNotificationCenterCall() {
    let proxy = AppDelegate.notificationProxy
    XCTAssertTrue(proxy.responds(
      to: #selector(UNUserNotificationCenterDelegate.userNotificationCenter(
        _:didReceive:withCompletionHandler:))))
    XCTAssertTrue(proxy.responds(
      to: #selector(UNUserNotificationCenterDelegate.userNotificationCenter(
        _:willPresent:withCompletionHandler:))))
    XCTAssertTrue(proxy.responds(
      to: #selector(UNUserNotificationCenterDelegate.userNotificationCenter(
        _:openSettingsFor:))))
  }
}

/// The background-time channel (Runner/BackgroundTimePlugin.swift): one
/// task per photo, begun and ended from Dart (background_time.dart). A
/// task left open gets the app killed, so every way of ending one is
/// pinned here. Hosted in the running app, so UIApplication is real.
class BackgroundTimePluginTests: XCTestCase {
  private func call(
    _ plugin: BackgroundTimePlugin, _ method: String, _ args: Any?
  ) -> Any? {
    var reply: Any? = "unset"
    plugin.handle(FlutterMethodCall(methodName: method, arguments: args)) { reply = $0 }
    return reply
  }

  func testBeginHandsOutDistinctTokensAndEndClosesEach() {
    let plugin = BackgroundTimePlugin()
    let first = call(plugin, "begin", ["name": "photo"]) as? Int
    let second = call(plugin, "begin", ["name": "photo"]) as? Int
    XCTAssertNotNil(first)
    XCTAssertNotNil(second)
    XCTAssertNotEqual(first, second)
    XCTAssertEqual(plugin.openTaskCount, 2)
    XCTAssertNil(call(plugin, "end", ["id": first!]))
    XCTAssertEqual(plugin.openTaskCount, 1)
    XCTAssertNil(call(plugin, "end", ["id": second!]))
    XCTAssertEqual(plugin.openTaskCount, 0)
  }

  func testEndIsNeverDoubledAndUnknownTokensAreIgnored() {
    let plugin = BackgroundTimePlugin()
    let token = call(plugin, "begin", ["name": "photo"]) as! Int
    XCTAssertNil(call(plugin, "end", ["id": token]))
    XCTAssertNil(call(plugin, "end", ["id": token]))
    XCTAssertNil(call(plugin, "end", ["id": token + 1000]))
    XCTAssertNil(call(plugin, "end", nil))
    XCTAssertEqual(plugin.openTaskCount, 0)
  }

  func testBeginWithoutANameStillBegins() {
    let plugin = BackgroundTimePlugin()
    let token = call(plugin, "begin", nil) as? Int
    XCTAssertNotNil(token)
    XCTAssertNil(call(plugin, "end", ["id": token!]))
  }

  func testUnknownMethodIsNotImplemented() {
    let reply = call(BackgroundTimePlugin(), "nope", nil)
    XCTAssertTrue((reply as AnyObject?) === FlutterMethodNotImplemented)
  }
}

/// The background-schedule channel (Runner/BackgroundSchedulePlugin.swift):
/// how many requests iOS holds for the photo scan's BGAppRefreshTask, and
/// one more when Dart asks (lib/services/photo/background_schedule.dart).
/// The simulator refuses every submit, so the scheduler is a fake here; the
/// real one is asked for its count only.
class BackgroundSchedulePluginTests: XCTestCase {
  /// BGTaskScheduler as the plugin sees it.
  private final class FakeScheduler {
    var held: [String] = []
    var submitted: [String] = []
    var refusal: Error?

    var queue: BackgroundSchedulePlugin.Queue {
      BackgroundSchedulePlugin.Queue(
        pending: { done in done(self.held) },
        submit: { identifier in
          if let refusal = self.refusal { throw refusal }
          self.submitted.append(identifier)
          self.held.append(identifier)
        })
    }
  }

  /// One channel call; the reply must arrive on the main thread.
  private func call(
    _ plugin: BackgroundSchedulePlugin, _ method: String, _ args: Any? = nil
  ) -> Any? {
    let replied = expectation(description: method)
    var reply: Any? = "unset"
    plugin.handle(FlutterMethodCall(methodName: method, arguments: args)) {
      XCTAssertTrue(Thread.isMainThread)
      reply = $0
      replied.fulfill()
    }
    wait(for: [replied], timeout: 5)
    return reply
  }

  func testChannelNameMatchesDart() {
    XCTAssertEqual(BackgroundSchedulePlugin.channelName, "dev.calorietracker/bgschedule")
  }

  func testPendingCountsOnlyThePhotoScansRequests() {
    let scheduler = FakeScheduler()
    let plugin = BackgroundSchedulePlugin(queue: scheduler.queue)
    XCTAssertEqual(call(plugin, "pending") as? Int, 0)
    scheduler.held = ["some.other.task", AppDelegate.photoBackfillIdentifier]
    XCTAssertEqual(call(plugin, "pending") as? Int, 1)
    XCTAssertTrue(scheduler.submitted.isEmpty, "asking never submits")
  }

  func testSubmitIsForThePhotoScansIdentifierWhateverDartSends() {
    let scheduler = FakeScheduler()
    let plugin = BackgroundSchedulePlugin(queue: scheduler.queue)
    XCTAssertNil(call(plugin, "submit", ["identifier": "some.other.task", "delay": 3600]))
    XCTAssertEqual(scheduler.submitted, [AppDelegate.photoBackfillIdentifier])
    XCTAssertEqual(call(plugin, "pending") as? Int, 1)
  }

  func testARefusedSubmitRepliesTheDomainAndCodeIOSThrew() {
    let scheduler = FakeScheduler()
    scheduler.refusal = BGTaskScheduler.Error(.unavailable)
    let plugin = BackgroundSchedulePlugin(queue: scheduler.queue)
    let reply = call(plugin, "submit") as? [String: Any]
    XCTAssertEqual(reply?["domain"] as? String, "BGTaskSchedulerErrorDomain")
    XCTAssertEqual(reply?["code"] as? Int, 1)
    XCTAssertEqual(call(plugin, "pending") as? Int, 0)
    // Any other error keeps its own domain and code.
    scheduler.refusal = NSError(domain: "SomeOtherDomain", code: 7)
    let other = call(plugin, "submit") as? [String: Any]
    XCTAssertEqual(other?["domain"] as? String, "SomeOtherDomain")
    XCTAssertEqual(other?["code"] as? Int, 7)
  }

  /// The codes Dart names (BackgroundRefusal.of).
  func testTheErrorCodesAreTheOnesDartNames() {
    XCTAssertEqual(BGTaskScheduler.Error.errorDomain, "BGTaskSchedulerErrorDomain")
    XCTAssertEqual(BGTaskScheduler.Error.Code.unavailable.rawValue, 1)
    XCTAssertEqual(BGTaskScheduler.Error.Code.tooManyPendingTaskRequests.rawValue, 2)
    XCTAssertEqual(BGTaskScheduler.Error.Code.notPermitted.rawValue, 3)
  }

  func testUnknownMethodIsNotImplemented() {
    var reply: Any? = "unset"
    BackgroundSchedulePlugin(queue: FakeScheduler().queue)
      .handle(FlutterMethodCall(methodName: "cancel", arguments: nil)) { reply = $0 }
    XCTAssertTrue((reply as AnyObject?) === FlutterMethodNotImplemented)
  }

  /// Hosted in the running app, so the scheduler is real: it answers a
  /// count, and the identifier is one this build may schedule.
  func testTheRealSchedulerAnswersACountForAPermittedIdentifier() {
    let count = call(BackgroundSchedulePlugin(), "pending") as? Int
    XCTAssertNotNil(count)
    XCTAssertGreaterThanOrEqual(count ?? -1, 0)
    let permitted =
      Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers")
      as? [String]
    XCTAssertEqual(permitted?.contains(AppDelegate.photoBackfillIdentifier), true)
  }
}

/// The photo change history channel (Runner/PhotoChangesPlugin.swift,
/// design G1a): which photos were added since a saved token, whatever
/// date they carry. Everything that decides what the caller does with its
/// token — the status mapping, where a bounded read stops, the device tag —
/// is pinned here without a photo library; the library itself is exercised
/// when the test host has Photos access, and end to end by
/// `scripts/run_e2e_ios.sh --scenario late_import_native`.
class PhotoChangesTests: XCTestCase {

  // MARK: - helpers

  private func call(
    _ plugin: PhotoChangesPlugin, _ method: String, _ args: Any? = nil,
    file: StaticString = #filePath, line: UInt = #line
  ) -> (reply: Any?, onMain: Bool) {
    let replied = expectation(description: "\(method) reply")
    var reply: Any?
    var onMain = false
    plugin.handle(FlutterMethodCall(methodName: method, arguments: args)) {
      reply = $0
      onMain = Thread.isMainThread
      replied.fulfill()
    }
    wait(for: [replied], timeout: 30)
    return (reply, onMain)
  }

  private func map(
    _ plugin: PhotoChangesPlugin, _ method: String, _ args: Any? = nil,
    file: StaticString = #filePath, line: UInt = #line
  ) -> [String: Any] {
    let (reply, onMain) = call(plugin, method, args, file: file, line: line)
    XCTAssertTrue(onMain, "channel replies belong on the platform thread", file: file, line: line)
    guard let map = reply as? [String: Any] else {
      XCTFail("\(method) replied \(String(describing: reply)), not a map", file: file, line: line)
      return [:]
    }
    return map
  }

  private let fixedVendor = UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F")!

  private func plugin(
    history: Bool = true, status: PHAuthorizationStatus = .authorized, vendor: UUID?? = nil
  ) -> PhotoChangesPlugin {
    let id: UUID? = vendor ?? fixedVendor
    return PhotoChangesPlugin(
      historyAvailable: history, authorization: { status }, vendorIdentifier: { id })
  }

  private var hostHasPhotoAccess: Bool {
    let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    return status == .authorized || status == .limited
  }

  // MARK: - channel

  func testChannelNameMatchesDart() {
    XCTAssertEqual(PhotoChangesPlugin.channelName, "dev.calorietracker/photochanges")
  }

  func testUnknownMethodIsNotImplemented() {
    let (reply, _) = call(plugin(), "nope")
    XCTAssertTrue((reply as AnyObject?) === FlutterMethodNotImplemented)
  }

  // MARK: - token archive

  /// The same archive/unarchive path the token takes, with a class every
  /// runtime can make (a PHPersistentChangeToken has no public init).
  func testArchiveRoundTripAndRejectsAnythingElse() throws {
    let uuid = NSUUID()
    let text = try XCTUnwrap(photoChangesArchive(uuid))
    XCTAssertNotNil(Data(base64Encoded: text), "base64")
    XCTAssertEqual(photoChangesUnarchive(text, as: NSUUID.self), uuid)
    // Another class, not base64, base64 of garbage, empty.
    XCTAssertNil(photoChangesUnarchive(text, as: NSDate.self))
    XCTAssertNil(photoChangesUnarchive("not base64 !!", as: NSUUID.self))
    XCTAssertNil(photoChangesUnarchive(Data("garbage".utf8).base64EncodedString(), as: NSUUID.self))
    XCTAssertNil(photoChangesUnarchive("", as: NSUUID.self))
  }

  func testRealTokenRoundTrip() throws {
    guard #available(iOS 16.0, *) else { throw XCTSkip("no change history before iOS 16") }
    guard hostHasPhotoAccess else { throw XCTSkip("the test host has no Photos access") }
    let token = PHPhotoLibrary.shared().currentChangeToken
    let text = try XCTUnwrap(photoChangesArchive(token))
    let restored = try XCTUnwrap(photoChangesUnarchiveToken(text))
    // The restored token reads history (Photos' own background work may
    // have changed something since, so no count is assumed).
    XCTAssertNoThrow(try PHPhotoLibrary.shared().fetchPersistentChanges(since: restored))
    XCTAssertNil(photoChangesUnarchiveToken(photoChangesArchive(NSUUID())!))
  }

  // MARK: - error mapping

  func testOnlyPhotosExpiredAndUnavailableResetTheToken() {
    if #available(iOS 16.0, *) {
      XCTAssertEqual(PHPhotosError.Code.persistentChangeTokenExpired.rawValue, 3105)
      XCTAssertEqual(PHPhotosError.Code.persistentChangeDetailsUnavailable.rawValue, 3210)
    }
    let expired = photoChangesStatus(for: NSError(domain: PHPhotosErrorDomain, code: 3105))
    XCTAssertEqual(expired.status, "expired")
    XCTAssertNil(expired.errorCode)
    let unavailable = photoChangesStatus(for: NSError(domain: PHPhotosErrorDomain, code: 3210))
    XCTAssertEqual(unavailable.status, "unavailable")
    XCTAssertNil(unavailable.errorCode)

    let other = photoChangesStatus(for: NSError(domain: PHPhotosErrorDomain, code: 3300))
    XCTAssertEqual(other.status, "error")
    XCTAssertEqual(other.errorCode, "\(PHPhotosErrorDomain):3300")
    // The code alone is not enough: another domain's 3105 is a plain error.
    let foreign = photoChangesStatus(for: NSError(domain: NSCocoaErrorDomain, code: 3105))
    XCTAssertEqual(foreign.status, "error")
    XCTAssertEqual(foreign.errorCode, "\(NSCocoaErrorDomain):3105")
    struct Odd: Error {}
    XCTAssertEqual(photoChangesStatus(for: Odd()).status, "error")
  }

  // MARK: - bounded read

  private struct FakeChange {
    let token: String
    let ids: Set<String>
    var fails = false
  }

  private struct Boom: Error {}

  private func collect(
    _ changes: [FakeChange], budget: TimeInterval = 1.0, maxChanges: Int = 5000,
    maxIdentifiers: Int = 10_000, tick: TimeInterval = 0, touched: inout [String]
  ) throws -> PhotoChangesCollection<String> {
    var now: TimeInterval = 100
    var seen: [String] = []
    defer { touched = seen }
    return try photoChangesCollect(
      changes, budget: budget, maxChanges: maxChanges, maxIdentifiers: maxIdentifiers,
      clock: {
        defer { now += tick }
        return now
      },
      token: { $0.token },
      inserted: {
        seen.append($0.token)
        if $0.fails { throw Boom() }
        return $0.ids
      })
  }

  private let four = [
    FakeChange(token: "t1", ids: ["a"]),
    FakeChange(token: "t2", ids: ["b", "x"]),
    FakeChange(token: "t3", ids: ["c"]),
    FakeChange(token: "t4", ids: ["d"]),
  ]

  func testCollectReadsEverythingWithinTheBudget() throws {
    var touched: [String] = []
    let out = try collect(four, touched: &touched)
    XCTAssertEqual(out.inserted, ["a", "b", "x", "c", "d"])
    XCTAssertEqual(out.lastToken, "t4")
    XCTAssertEqual(out.processed, 4)
    XCTAssertFalse(out.truncated)
  }

  func testCollectStopsAtTheBudgetWithTheLastProcessedToken() throws {
    var touched: [String] = []
    // The clock reads 0.4 s later on every call: start 0, then 0.4 and 0.8
    // before t2 and t3, and 1.2 ≥ 1.0 before t4, which is left unread.
    let out = try collect(four, budget: 1.0, tick: 0.4, touched: &touched)
    XCTAssertTrue(out.truncated)
    XCTAssertEqual(out.lastToken, "t3")
    XCTAssertEqual(out.processed, 3)
    XCTAssertEqual(out.inserted, ["a", "b", "x", "c"])
    XCTAssertEqual(touched, ["t1", "t2", "t3"], "t4 must not be read")
  }

  func testCollectAlwaysProcessesOneChangeEvenWithNoBudgetLeft() throws {
    var touched: [String] = []
    let out = try collect(four, budget: -5, tick: 10, touched: &touched)
    XCTAssertTrue(out.truncated)
    XCTAssertEqual(out.lastToken, "t1")
    XCTAssertEqual(out.processed, 1)
    XCTAssertEqual(touched, ["t1"])
  }

  func testCollectStopsAtMaxChangesAndMaxIdentifiers() throws {
    var touched: [String] = []
    let byChanges = try collect(four, maxChanges: 2, touched: &touched)
    XCTAssertTrue(byChanges.truncated)
    XCTAssertEqual(byChanges.lastToken, "t2")
    XCTAssertEqual(touched, ["t1", "t2"])

    // Three IDs gathered after t2 ≥ 3: t3 is left for the next read.
    let byIds = try collect(four, maxIdentifiers: 3, touched: &touched)
    XCTAssertTrue(byIds.truncated)
    XCTAssertEqual(byIds.lastToken, "t2")
    XCTAssertEqual(byIds.inserted, ["a", "b", "x"])

    // Exactly at the limit with nothing left over is not truncated.
    let exact = try collect(Array(four.prefix(2)), maxChanges: 2, touched: &touched)
    XCTAssertFalse(exact.truncated)
    XCTAssertEqual(exact.lastToken, "t2")
  }

  func testCollectOfNoChangesHasNoToken() throws {
    var touched: [String] = []
    let out = try collect([], tick: 1, touched: &touched)
    XCTAssertNil(out.lastToken)
    XCTAssertEqual(out.processed, 0)
    XCTAssertFalse(out.truncated)
    XCTAssertTrue(out.inserted.isEmpty)
  }

  /// A change whose details cannot be read ends the read with the error:
  /// the caller's token still covers it, so it is retried, never skipped.
  func testCollectRethrowsAndReadsNothingAfterAFailingChange() {
    var changes = four
    changes[1].fails = true
    var touched: [String] = []
    XCTAssertThrowsError(try collect(changes, touched: &touched)) { error in
      XCTAssertTrue(error is Boom)
    }
    XCTAssertEqual(touched, ["t1", "t2"])
  }

  // MARK: - device tag

  func testDeviceTagIsEightHexAndStable() {
    let tag = photoChangesDeviceTag(fixedVendor)
    // SHA-256("E621E1F8-C36C-495A-93FC-0C247A3E6E5F"), first 4 bytes.
    XCTAssertEqual(tag, "94996017")
    XCTAssertEqual(photoChangesDeviceTag(fixedVendor), tag)
    XCTAssertEqual(
      photoChangesDeviceTag(UUID(uuidString: "00000000-0000-0000-0000-000000000000")!),
      "12b9377c")
    XCTAssertNil(photoChangesDeviceTag(nil))

    let real = photoChangesDeviceTag(UIDevice.current.identifierForVendor)
    XCTAssertNotNil(real)
    XCTAssertNotNil(real?.range(of: "^[0-9a-f]{8}$", options: .regularExpression))
    XCTAssertEqual(photoChangesDeviceTag(UIDevice.current.identifierForVendor), real)
  }

  // MARK: - branches that never touch the library

  func testUnsupportedBeforeIOS16() {
    let p = plugin(history: false)
    let token = map(p, "currentToken")
    XCTAssertEqual(token["status"] as? String, "unsupported")
    XCTAssertNil(token["token"])
    let since = map(p, "insertedImagesSince", ["token": "abc", "limit": 50])
    XCTAssertEqual(since["status"] as? String, "unsupported")
    XCTAssertNil(since["token"])
    XCTAssertEqual((since["ids"] as? [Any])?.count, 0)
    XCTAssertEqual(since["truncated"] as? Bool, false)
    // Album lookups do not need change history.
    let albums = map(p, "albumAssetIds", ["titles": [String](), "sinceMs": 0, "limit": 10])
    XCTAssertEqual(albums["status"] as? String, "ok")
    XCTAssertEqual((albums["ids"] as? [Any])?.count, 0)
    // Nor does asking for asset dates (G2b).
    let dates = map(p, "assetDates", ["ids": [String]()])
    XCTAssertEqual(dates["status"] as? String, "ok")
    XCTAssertEqual((dates["ids"] as? [Any])?.count, 0)
  }

  /// Without access it answers denied — it never asks (no prompt from a
  /// background run) and never reads.
  func testDeniedWithoutAccessAndNeverPrompts() {
    for status in [PHAuthorizationStatus.notDetermined, .denied, .restricted] {
      let p = plugin(status: status)
      XCTAssertEqual(map(p, "currentToken")["status"] as? String, "denied", "\(status.rawValue)")
      let since = map(p, "insertedImagesSince", ["token": "abc"])
      XCTAssertEqual(since["status"] as? String, "denied")
      XCTAssertNil(since["token"])
      XCTAssertEqual(since["device_tag"] as? String, "94996017")
      let albums = map(p, "albumAssetIds", ["titles": ["Meta AI"], "sinceMs": 0, "limit": 10])
      XCTAssertEqual(albums["status"] as? String, "denied")
      XCTAssertEqual((albums["ids"] as? [Any])?.count, 0)
      let dates = map(p, "assetDates", ["ids": ["A/L0/001"]])
      XCTAssertEqual(dates["status"] as? String, "denied")
      XCTAssertEqual((dates["ids"] as? [Any])?.count, 0)
    }
  }

  /// No identifierForVendor yet (after a restart, before the first unlock):
  /// nothing can be tied to this phone, so nothing changes.
  func testNoDeviceTagIsAnErrorThatKeepsTheToken() {
    let p = plugin(vendor: .some(nil))
    let token = map(p, "currentToken")
    XCTAssertEqual(token["status"] as? String, "error")
    XCTAssertEqual(token["error_code"] as? String, "no_device_tag")
    XCTAssertNil(token["token"])
    let since = map(p, "insertedImagesSince", ["token": "abc"])
    XCTAssertEqual(since["status"] as? String, "error")
    XCTAssertEqual(since["error_code"] as? String, "no_device_tag")
    XCTAssertEqual(since["token"] as? String, "abc")
    XCTAssertNil(since["device_tag"])
  }

  // MARK: - arguments

  func testInsertedImagesArgumentsAreClamped() {
    let defaults = InsertedImagesRequest([:])
    XCTAssertNil(defaults.token)
    XCTAssertEqual(defaults.limit, 200)
    XCTAssertEqual(defaults.budget, 1.0, accuracy: 0.0001)
    XCTAssertEqual(defaults.maxChanges, 5000)

    let high = InsertedImagesRequest([
      "token": "  t  ", "limit": 10_000, "budget_ms": 99_999, "max_changes": 1_000_000,
    ])
    XCTAssertEqual(high.token, "t")
    XCTAssertEqual(high.limit, 500)
    XCTAssertEqual(high.budget, 1.5, accuracy: 0.0001)
    XCTAssertEqual(high.maxChanges, 5000)

    let low = InsertedImagesRequest([
      "token": "   ", "limit": -3, "budget_ms": 0, "max_changes": 0,
    ])
    XCTAssertNil(low.token)
    XCTAssertEqual(low.limit, 1)
    XCTAssertEqual(low.budget, 0.05, accuracy: 0.0001)
    XCTAssertEqual(low.maxChanges, 1)

    let wrongTypes = InsertedImagesRequest(["token": 5, "limit": "9", "budget_ms": "x"])
    XCTAssertNil(wrongTypes.token)
    XCTAssertEqual(wrongTypes.limit, 200)
    XCTAssertEqual(wrongTypes.budget, 1.0, accuracy: 0.0001)
  }

  /// assetDates (design G2b) asks about at most 50 distinct identifiers;
  /// anything that is not one is dropped, never sent to PhotoKit.
  func testAssetDatesArgumentsAreBoundedAndDistinct() {
    let request = AssetDatesRequest([
      "ids": [" A/L0/001 ", "", 7, "A/L0/001", String(repeating: "x", count: 257), "B/L0/001"]
    ])
    XCTAssertEqual(request.ids, ["A/L0/001", "B/L0/001"])
    XCTAssertEqual(AssetDatesRequest([:]).ids, [])
    XCTAssertEqual(AssetDatesRequest(["ids": "A/L0/001"]).ids, [])
    let many = AssetDatesRequest(["ids": (0..<80).map { "id\($0)" }])
    XCTAssertEqual(many.ids.count, 50)
    XCTAssertEqual(many.ids.first, "id0")
    XCTAssertEqual(many.ids.last, "id49")
  }

  func testAlbumArgumentsAndTitleMatching() {
    let request = AlbumRequest([
      "titles": [" Meta AI ", "", 7, String(repeating: "x", count: 65), "Ray-Ban Meta"],
      "sinceMs": 1_700_000_000_000, "limit": 5000,
    ])
    XCTAssertEqual(request.titles, ["Meta AI", "Ray-Ban Meta"])
    XCTAssertEqual(request.since.timeIntervalSince1970, 1_700_000_000, accuracy: 0.001)
    XCTAssertEqual(request.limit, 1000)
    XCTAssertEqual(AlbumRequest([:]).since.timeIntervalSince1970, 0)
    XCTAssertEqual(AlbumRequest([:]).limit, 500)

    XCTAssertTrue(photoChangesTitleMatches("meta ai", request.titles))
    XCTAssertTrue(photoChangesTitleMatches("  META AI\n", request.titles))
    XCTAssertTrue(photoChangesTitleMatches("ray-ban meta", request.titles))
    XCTAssertFalse(photoChangesTitleMatches("Meta AI 2", request.titles))
    XCTAssertFalse(photoChangesTitleMatches("", request.titles))
    XCTAssertFalse(photoChangesTitleMatches(nil, request.titles))
  }

  // MARK: - the real library (when the test host has Photos access)

  func testRealLibraryFreshOkAndUnreadable() throws {
    guard #available(iOS 16.0, *) else { throw XCTSkip("no change history before iOS 16") }
    guard hostHasPhotoAccess else { throw XCTSkip("the test host has no Photos access") }
    let p = PhotoChangesPlugin()

    let current = map(p, "currentToken")
    XCTAssertEqual(current["status"] as? String, "ok")
    let token = try XCTUnwrap(current["token"] as? String)
    XCTAssertNotNil(photoChangesUnarchiveToken(token))
    let tag = try XCTUnwrap(current["device_tag"] as? String)
    XCTAssertEqual(tag, photoChangesDeviceTag(UIDevice.current.identifierForVendor))

    let fresh = map(p, "insertedImagesSince", ["limit": 10])
    XCTAssertEqual(fresh["status"] as? String, "fresh")
    XCTAssertNotNil(photoChangesUnarchiveToken(try XCTUnwrap(fresh["token"] as? String)))
    XCTAssertEqual((fresh["ids"] as? [Any])?.count, 0)

    let ok = map(p, "insertedImagesSince", ["token": token, "limit": 10])
    XCTAssertEqual(ok["status"] as? String, "ok")
    XCTAssertNotNil(ok["token"] as? String)
    XCTAssertEqual(ok["device_tag"] as? String, tag)
    XCTAssertNotNil(ok["truncated"] as? Bool)
    XCTAssertNotNil(ok["dropped"] as? Int)
    XCTAssertNotNil(ok["ids"] as? [[String: Any]])

    let unreadable = map(p, "insertedImagesSince", ["token": "AAAA", "limit": 10])
    XCTAssertEqual(unreadable["status"] as? String, "unavailable")
    XCTAssertEqual(unreadable["error_code"] as? String, "token_unreadable")
    XCTAssertNotNil(photoChangesUnarchiveToken(try XCTUnwrap(unreadable["token"] as? String)))
  }

  /// An identifier the library does not have is simply left out.
  func testRealLibraryAssetDatesLeavesOutUnknownIds() throws {
    guard hostHasPhotoAccess else { throw XCTSkip("the test host has no Photos access") }
    let dates = map(PhotoChangesPlugin(), "assetDates", ["ids": ["no-such-asset/L0/001"]])
    XCTAssertEqual(dates["status"] as? String, "ok")
    XCTAssertEqual((dates["ids"] as? [Any])?.count, 0)
  }
}

/// `scripts/run_e2e_ios.sh --scenario late_import_native` (design G1a):
/// the script adds a HEIC whose EXIF capture time is two days old with
/// `simctl addmedia` while this test waits. insertedImagesSince must
/// report it; the watcher's createDate > cutoff query must not. Skipped
/// unless the script set BITEWISE_SCENARIO (xcodebuild passes TEST_RUNNER_
/// variables through).
class LateImportNativeScenarioTests: XCTestCase {
  private var env: [String: String] { ProcessInfo.processInfo.environment }

  private func call(_ plugin: PhotoChangesPlugin, _ method: String, _ args: Any?) -> [String: Any] {
    let replied = expectation(description: method)
    var reply: Any?
    plugin.handle(FlutterMethodCall(methodName: method, arguments: args)) {
      reply = $0
      replied.fulfill()
    }
    wait(for: [replied], timeout: 30)
    return reply as? [String: Any] ?? [:]
  }

  private func filename(of id: String) -> String? {
    guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    else { return nil }
    return PHAssetResource.assetResources(for: asset).first?.originalFilename
  }

  func testInsertedImagesSinceSeesALateImportTheCreateDateQueryMisses() throws {
    guard env["BITEWISE_SCENARIO"] == "late_import_native",
      let expectedName = env["BITEWISE_SCENARIO_FILE"], !expectedName.isEmpty
    else { throw XCTSkip("run by scripts/run_e2e_ios.sh --scenario late_import_native") }
    guard #available(iOS 16.0, *) else { throw XCTSkip("no change history before iOS 16") }

    // The script writes the Photos grant once this process is up.
    var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    let grantDeadline = Date().addingTimeInterval(60)
    while status != .authorized && Date() < grantDeadline {
      Thread.sleep(forTimeInterval: 0.5)
      status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }
    XCTAssertEqual(status, .authorized, "no Photos access (TCC grant)")
    guard status == .authorized else { return }

    let plugin = PhotoChangesPlugin()
    let start = call(plugin, "currentToken", nil)
    XCTAssertEqual(start["status"] as? String, "ok")
    let token = try XCTUnwrap(start["token"] as? String)
    let cutoff = Date().addingTimeInterval(-60)

    // Tell the script to add the photo now.
    let marker = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("bitewise_late_import_ready_\(expectedName)")
    try Data().write(to: marker)
    defer { try? FileManager.default.removeItem(at: marker) }

    // Read the way the app will: carry on from each reply's token. The
    // import makes Photos busy, so a read can stop at its budget
    // (truncated) and the next one resumes where it stopped.
    var cursor = token
    var found: [String: Any]?
    var truncatedReads = 0
    var last: [String: Any] = [:]
    let deadline = Date().addingTimeInterval(180)
    while Date() < deadline {
      let readStart = Date()
      last = call(plugin, "insertedImagesSince", ["token": cursor, "limit": 500])
      print(
        "late_import_native: read \(Int(Date().timeIntervalSince(readStart) * 1000)) ms,"
          + " truncated=\(last["truncated"] ?? "-"), ids=\((last["ids"] as? [Any])?.count ?? -1)")
      XCTAssertEqual(last["status"] as? String, "ok")
      XCTAssertEqual(
        last["device_tag"] as? String,
        photoChangesDeviceTag(UIDevice.current.identifierForVendor))
      guard last["status"] as? String == "ok", let next = last["token"] as? String else { break }
      cursor = next
      let ids = last["ids"] as? [[String: Any]] ?? []
      if found == nil {
        found = ids.first { ($0["id"] as? String).flatMap(filename(of:)) == expectedName }
      }
      let truncated = last["truncated"] as? Bool ?? false
      if truncated { truncatedReads += 1 }
      if found != nil && !truncated { break }
      if !truncated { Thread.sleep(forTimeInterval: 1) }
    }
    print("late_import_native: \(truncatedReads) truncated read(s) before the end of history")
    XCTAssertEqual(last["dropped"] as? Int, 0)
    let entry = try XCTUnwrap(found, "insertedImagesSince never reported \(expectedName)")
    let id = try XCTUnwrap(entry["id"] as? String)

    // Dated at capture, two days back — so a date query cannot see it.
    let asset = try XCTUnwrap(
      PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject)
    let created = try XCTUnwrap(asset.creationDate)
    XCTAssertLessThan(created, cutoff.addingTimeInterval(-86_400), "creationDate \(created)")
    XCTAssertEqual(
      (entry["created_ms"] as? NSNumber)?.int64Value, photoChangesMillis(created))
    if #available(iOS 26.0, *) {
      // addedDate is Date in the iOS 26 SDK and Date? in the iOS 27 SDK:
      // bound through an explicit optional, so both Xcodes compile it (as
      // PhotoChangesPlugin.photoChangesEntry does).
      let addedOrNil: Date? = asset.addedDate
      if let added = addedOrNil {
        XCTAssertEqual((entry["added_ms"] as? NSNumber)?.int64Value, photoChangesMillis(added))
        XCTAssertGreaterThan(added, cutoff)
      }
    }

    // The watcher's query shape (createDate after the cutoff) misses it.
    let options = PHFetchOptions()
    options.predicate = NSPredicate(format: "creationDate > %@", cutoff as NSDate)
    var byDate = Set<String>()
    PHAsset.fetchAssets(with: .image, options: options).enumerateObjects { a, _, _ in
      byDate.insert(a.localIdentifier)
    }
    XCTAssertFalse(byDate.contains(id), "a createDate > cutoff query found the late import")

    // And the token handed back moves past it: asked again, it is gone.
    let again = call(plugin, "insertedImagesSince", ["token": cursor, "limit": 500])
    XCTAssertEqual(again["status"] as? String, "ok")
    let againIds = (again["ids"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
    XCTAssertFalse(againIds.contains(id))
  }
}

/// Restaurant assist's places channel (Runner/PlacesPlugin.swift, design
/// R4): the category and error tables, the arguments, the reply's shape
/// and order, one reply per call (the search's or the timeout's), and —
/// against the real MapKit on this simulator — places at a public landmark
/// with no location permission ever asked for.
class PlacesPluginTests: XCTestCase {

  // MARK: - helpers

  /// Times Square, the probe's public landmark.
  private let landmark = (lat: 40.7580, lon: -73.9855)

  private func call(
    _ plugin: PlacesPlugin, method: String = "nearbyFood", _ args: Any?,
    timeout: TimeInterval = 30, file: StaticString = #filePath, line: UInt = #line
  ) -> (reply: Any?, onMain: Bool) {
    let replied = expectation(description: "\(method) reply")
    var reply: Any?
    var onMain = false
    plugin.handle(FlutterMethodCall(methodName: method, arguments: args)) {
      reply = $0
      onMain = Thread.isMainThread
      replied.fulfill()
    }
    wait(for: [replied], timeout: timeout)
    return (reply, onMain)
  }

  private func map(
    _ plugin: PlacesPlugin, _ args: Any?, file: StaticString = #filePath, line: UInt = #line
  ) -> [String: Any] {
    let (reply, onMain) = call(plugin, args, file: file, line: line)
    XCTAssertTrue(onMain, "channel replies belong on the platform thread", file: file, line: line)
    guard let map = reply as? [String: Any] else {
      XCTFail("replied \(String(describing: reply)), not a map", file: file, line: line)
      return [:]
    }
    return map
  }

  /// A plugin whose search answers [outcome] at once (on another thread,
  /// as MapKit's need not be main) and records the queries it got.
  private func plugin(
    answering outcome: Result<[PlaceCandidate], Error>, queries: Box<[NearbyFoodQuery]>,
    distillery: Bool = true
  ) -> PlacesPlugin {
    PlacesPlugin(
      search: { query, done in
        queries.value.append(query)
        DispatchQueue.global().async { done(outcome) }
        return {}
      }, systemHasDistillery: distillery)
  }

  final class Box<T> {
    var value: T
    init(_ value: T) { self.value = value }
  }

  /// A place [metres] north of the landmark.
  private func candidate(
    _ name: String?, north metres: Double, _ category: MKPointOfInterestCategory? = .restaurant,
    url: String? = nil, country: String? = nil
  ) -> PlaceCandidate {
    let lat = landmark.lat + metres / 111_320.0
    return PlaceCandidate(
      name: name, category: category,
      location: CLLocation(latitude: lat, longitude: landmark.lon),
      url: url.flatMap { URL(string: $0) }, country: country)
  }

  private var landmarkCenter: CLLocationCoordinate2D {
    CLLocationCoordinate2D(latitude: landmark.lat, longitude: landmark.lon)
  }

  // MARK: - channel

  func testChannelNameMatchesDart() {
    XCTAssertEqual(PlacesPlugin.channelName, "dev.calorietracker/places")
  }

  func testUnknownMethodIsNotImplemented() {
    let (reply, _) = call(PlacesPlugin(), method: "nope", nil)
    XCTAssertTrue((reply as AnyObject?) === FlutterMethodNotImplemented)
  }

  // MARK: - categories

  /// app/lib/services/places/places.dart's PlaceCategory wire names, read
  /// from the source tree: the two tables must agree name for name.
  func testCategoryNamesMatchDart() throws {
    let app = URL(fileURLWithPath: "\(#filePath)")
      .deletingLastPathComponent()  // RunnerTests
      .deletingLastPathComponent()  // ios
      .deletingLastPathComponent()  // app
    let dart = try String(
      contentsOf: app.appendingPathComponent("lib/services/places/places.dart"), encoding: .utf8)
    guard let start = dart.range(of: "enum PlaceCategory {"),
      let end = dart.range(of: "const PlaceCategory(this.wire);", range: start.upperBound..<dart.endIndex)
    else { return XCTFail("no PlaceCategory enum in places.dart") }
    let body = String(dart[start.upperBound..<end.lowerBound])
    let regex = try NSRegularExpression(pattern: "[a-zA-Z]+\\('([a-z_]+)'\\)")
    let names = regex.matches(in: body, range: NSRange(body.startIndex..., in: body)).compactMap {
      Range($0.range(at: 1), in: body).map { String(body[$0]) }
    }
    XCTAssertEqual(names, placesCategoryTable.map(\.name).filter { $0 != "food_market" }
      + ["distillery", "food_market", "other"])
    XCTAssertTrue(dart.contains("PlaceCategory.distillery,\n};"), "the defaults end with distillery")
  }

  func testCategoryMapping() {
    let base: [MKPointOfInterestCategory] = [
      .restaurant, .cafe, .bakery, .brewery, .winery, .nightlife,
    ]
    // No categories → the defaults: food markets only on request.
    XCTAssertEqual(placesCategories([], systemHasDistillery: false), base)
    if #available(iOS 18.0, *) {
      XCTAssertEqual(placesCategories([], systemHasDistillery: true), base + [.distillery])
      XCTAssertEqual(placesCategory("distillery", systemHasDistillery: true), .distillery)
      XCTAssertEqual(placesCategoryName(.distillery), "distillery")
    }
    XCTAssertNil(placesCategory("distillery", systemHasDistillery: false))
    XCTAssertFalse(placesCategories([], systemHasDistillery: true).contains(.foodMarket))
    // Asked for: in the order asked, once each, unknown names left out.
    XCTAssertEqual(
      placesCategories(
        ["food_market", "cafe", "cafe", "hotel", "MKPOICategoryRestaurant", ""],
        systemHasDistillery: false),
      [.foodMarket, .cafe])
    // Nothing this OS can search for → nothing (the handler says
    // unsupported).
    XCTAssertEqual(placesCategories(["distillery"], systemHasDistillery: false), [])
    XCTAssertEqual(placesCategories(["hotel"], systemHasDistillery: true), [])

    for (name, category) in placesCategoryTable {
      XCTAssertEqual(placesCategory(name, systemHasDistillery: false), category)
      XCTAssertEqual(placesCategoryName(category), name)
    }
    XCTAssertEqual(placesCategoryName(nil), "other")
    XCTAssertEqual(placesCategoryName(.hotel), "other")
    XCTAssertEqual(placesCategoryName(.store), "other")
  }

  // MARK: - errors

  func testErrorMapping() {
    let none = placesStatus(for: NSError(domain: MKErrorDomain, code: 4))
    XCTAssertEqual(none.status, "none")
    XCTAssertNil(none.errorCode)
    XCTAssertEqual(
      placesStatus(for: NSError(domain: MKErrorDomain, code: Int(MKError.Code.placemarkNotFound.rawValue))).status,
      "none")
    let throttled = placesStatus(for: NSError(domain: MKErrorDomain, code: 3))
    XCTAssertEqual(throttled.status, "throttled")
    XCTAssertNil(throttled.errorCode)
    XCTAssertEqual(
      placesStatus(for: NSError(domain: MKErrorDomain, code: Int(MKError.Code.loadingThrottled.rawValue))).status,
      "throttled")
    let server = placesStatus(for: NSError(domain: MKErrorDomain, code: 2))
    XCTAssertEqual(server.status, "error")
    XCTAssertEqual(server.errorCode, "\(MKErrorDomain):2")
    let offline = placesStatus(for: NSError(domain: NSURLErrorDomain, code: -1009))
    XCTAssertEqual(offline.status, "error")
    XCTAssertEqual(offline.errorCode, "\(NSURLErrorDomain):-1009")
    // The same numbers in another domain are not MapKit's verdicts.
    XCTAssertEqual(placesStatus(for: NSError(domain: "GEOErrorDomain", code: 4)).status, "error")
    XCTAssertEqual(placesStatus(for: NSError(domain: "GEOErrorDomain", code: 3)).status, "error")
    let long = placesStatus(for: NSError(domain: String(repeating: "d", count: 200), code: 1))
    XCTAssertEqual(long.errorCode?.count, 80)
  }

  // MARK: - arguments

  func testQueryArgumentsAreCheckedAndClamped() {
    func query(_ args: [String: Any]) -> NearbyFoodQuery? {
      NearbyFoodQuery(args, systemHasDistillery: false)
    }
    let q = query(["lat": landmark.lat, "lon": landmark.lon, "radius_m": 150])!
    XCTAssertEqual(q.center.latitude, landmark.lat)
    XCTAssertEqual(q.center.longitude, landmark.lon)
    XCTAssertEqual(q.radius, 150)
    XCTAssertEqual(q.categories.count, 6)
    XCTAssertEqual(query(["lat": 1, "lon": 2])?.radius, 100, "the default")
    XCTAssertEqual(query(["lat": 1, "lon": 2, "radius_m": 5])?.radius, 40)
    XCTAssertEqual(query(["lat": 1, "lon": 2, "radius_m": 5000])?.radius, 300)
    XCTAssertEqual(query(["lat": 1, "lon": 2, "radius_m": Double.nan])?.radius, 100)
    XCTAssertEqual(query(["lat": 1, "lon": 2, "categories": ["food_market"]])?.categories, [.foodMarket])
    XCTAssertEqual(query(["lat": 1, "lon": 2, "categories": "cafe"])?.categories.count, 6)
    for bad: [String: Any] in [
      [:], ["lat": 1], ["lon": 2], ["lat": "1", "lon": 2], ["lat": Double.nan, "lon": 2],
      ["lat": 1, "lon": Double.infinity], ["lat": 91, "lon": 2], ["lat": 1, "lon": -181],
    ] {
      XCTAssertNil(query(bad), "\(bad)")
    }
  }

  // MARK: - the reply

  func testEntriesAreNearestFirstCleanedAndCapped() {
    let entries = placesEntries(
      [
        candidate("Far Diner", north: 140),
        candidate("Joe's\u{0}\u{7} Pizza\n", north: 25, url: "https://www.JoesPizzaNYC.com/menu?x=1"),
        candidate("Starbucks Coffee Company", north: 60, .cafe, url: "https://www.starbucks.com"),
        candidate("Abc", north: 60, .bakery, url: "https://under_score.example"),
        candidate(nil, north: 5),
        candidate("   ", north: 6),
        PlaceCandidate(name: "Nowhere", category: .cafe, location: nil),
        candidate("Hotel Bar", north: 80, .hotel, url: "https://localhost"),
        candidate(String(repeating: "x", count: 300), north: 90, nil, url: "http://a..b.com"),
      ], center: landmarkCenter)
    XCTAssertEqual(
      entries.map { $0["name"] as? String },
      ["Joe's Pizza", "Abc", "Starbucks Coffee Company", "Hotel Bar", String(repeating: "x", count: 120), "Far Diner"])
    let distances = entries.compactMap { $0["distance_m"] as? Int }
    XCTAssertEqual(distances.count, entries.count)
    XCTAssertEqual(distances, distances.sorted())
    XCTAssertEqual(distances.first!, 25, accuracy: 1)
    XCTAssertEqual(
      entries.map { $0["category"] as? String },
      ["restaurant", "bakery", "cafe", "other", "other", "restaurant"])
    XCTAssertEqual(entries[0]["url_host"] as? String, "www.joespizzanyc.com")
    XCTAssertNil(entries[1]["url_host"], "not an ASCII hostname")
    XCTAssertEqual(entries[2]["url_host"] as? String, "www.starbucks.com")
    XCTAssertNil(entries[3]["url_host"], "no dot")
    XCTAssertNil(entries[4]["url_host"], "an empty label")
    for entry in entries {
      XCTAssertTrue(
        Set(entry.keys).isSubset(of: ["name", "category", "distance_m", "url_host", "country"]),
        "\(entry.keys): nothing else goes back to Dart")
    }

    let many = (0..<80).map { candidate("P\($0)", north: Double($0)) }
    XCTAssertEqual(placesEntries(many, center: landmarkCenter).count, placesMaxPlaces)
    XCTAssertEqual(placesEntries(many, center: landmarkCenter, limit: 3).count, 3)
  }

  /// Run 6: each place's ISO country, only as a clean alpha-2 code (Dart
  /// reads it to tell whether the photo was taken in the US).
  func testEntriesCarryAnIsoCountryOnlyWhenItIsOne() {
    let entries = placesEntries(
      [
        candidate("A", north: 10, country: "US"),
        candidate("B", north: 20, country: "pr"),
        candidate("C", north: 30),
        candidate("D", north: 40, country: "USA"),
        candidate("E", north: 50, country: "001"),
        candidate("F", north: 60, country: ""),
        candidate("G", north: 70, country: "C\u{0}"),
        candidate("H", north: 80, country: " cn "),
      ], center: landmarkCenter)
    XCTAssertEqual(entries.map { $0["name"] as? String }, ["A", "B", "C", "D", "E", "F", "G", "H"])
    XCTAssertEqual(
      entries.map { $0["country"] as? String }, ["US", "PR", nil, nil, nil, nil, nil, "CN"])
    XCTAssertEqual(placesCountryCode("US"), "US")
    XCTAssertEqual(placesCountryCode("ca"), "CA")
    XCTAssertNil(placesCountryCode(nil))
    XCTAssertNil(placesCountryCode("U"))
    XCTAssertNil(placesCountryCode("U1"))
    XCTAssertNil(placesCountryCode("ÜS"))
    XCTAssertNil(placesCountryCode("419"))
  }

  func testPlaceCandidateFromAMapItem() {
    let coordinate = CLLocationCoordinate2D(latitude: landmark.lat + 0.0003, longitude: landmark.lon)
    let item: MKMapItem
    if #available(iOS 26.0, *) {
      item = MKMapItem(
        location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude),
        address: nil)
    } else {
      item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
    }
    item.name = "Starbucks Coffee Company"
    item.pointOfInterestCategory = .cafe
    item.url = URL(string: "https://WWW.Starbucks.com/store-locator")
    let candidate = PlaceCandidate(item)
    XCTAssertEqual(candidate.name, "Starbucks Coffee Company")
    XCTAssertEqual(candidate.category, .cafe)
    XCTAssertEqual(candidate.location?.coordinate.latitude ?? 0, coordinate.latitude, accuracy: 1e-9)
    let entry = placesEntries([candidate], center: landmarkCenter).first
    XCTAssertEqual(entry?["url_host"] as? String, "www.starbucks.com")
    XCTAssertEqual(entry?["category"] as? String, "cafe")
    XCTAssertEqual(entry?["distance_m"] as? Int ?? 0, 33, accuracy: 2)
  }

  // MARK: - the handler

  func testHandleRepliesOnMainWithTheSearchesAnswer() {
    let queries = Box<[NearbyFoodQuery]>([])
    let found = plugin(
      answering: .success([candidate("B", north: 50), candidate("A", north: 10, .cafe)]),
      queries: queries)
    let ok = map(
      found,
      ["lat": landmark.lat, "lon": landmark.lon, "radius_m": 1000, "categories": ["restaurant", "cafe"]])
    XCTAssertEqual(ok["status"] as? String, "ok")
    XCTAssertNil(ok["error_code"])
    let places = ok["places"] as? [[String: Any]] ?? []
    XCTAssertEqual(places.map { $0["name"] as? String }, ["A", "B"])
    XCTAssertEqual(queries.value.count, 1)
    XCTAssertEqual(queries.value.first?.radius, 300)
    XCTAssertEqual(queries.value.first?.categories, [.restaurant, .cafe])

    let empty = map(plugin(answering: .success([]), queries: queries), ["lat": 1, "lon": 2])
    XCTAssertEqual(empty["status"] as? String, "none")
    XCTAssertEqual((empty["places"] as? [Any])?.count, 0)

    let unnamed = map(
      plugin(answering: .success([candidate(nil, north: 1)]), queries: queries),
      ["lat": landmark.lat, "lon": landmark.lon])
    XCTAssertEqual(unnamed["status"] as? String, "none")

    for (code, status) in [(4, "none"), (3, "throttled"), (2, "error")] {
      let reply = map(
        plugin(answering: .failure(NSError(domain: MKErrorDomain, code: code)), queries: queries),
        ["lat": 1, "lon": 2])
      XCTAssertEqual(reply["status"] as? String, status, "MKError \(code)")
      XCTAssertEqual((reply["places"] as? [Any])?.count, 0)
    }
  }

  func testBadArgumentsAndUnsearchableCategoriesNeverSearch() {
    let queries = Box<[NearbyFoodQuery]>([])
    let p = plugin(answering: .success([]), queries: queries, distillery: false)
    let bad = map(p, ["lat": 91, "lon": 2])
    XCTAssertEqual(bad["status"] as? String, "error")
    XCTAssertEqual(bad["error_code"] as? String, "bad_arguments")
    XCTAssertEqual(map(p, nil)["error_code"] as? String, "bad_arguments")
    let unsupported = map(p, ["lat": 1, "lon": 2, "categories": ["distillery"]])
    XCTAssertEqual(unsupported["status"] as? String, "unsupported")
    XCTAssertTrue(queries.value.isEmpty, "MapKit was not asked")
  }

  func testATimeoutCancelsTheSearchAndRepliesOnce() {
    var cancelled = 0
    var late: ((Result<[PlaceCandidate], Error>) -> Void)?
    let slow = PlacesPlugin(
      search: { _, done in
        late = done
        return { cancelled += 1 }
      }, timeout: 0.2)
    let replied = expectation(description: "one reply")
    replied.expectedFulfillmentCount = 1
    replied.assertForOverFulfill = true
    var replies: [[String: Any]] = []
    let started = Date()
    slow.handle(FlutterMethodCall(methodName: "nearbyFood", arguments: ["lat": 1, "lon": 2])) {
      XCTAssertTrue(Thread.isMainThread)
      replies.append($0 as? [String: Any] ?? [:])
      replied.fulfill()
    }
    wait(for: [replied], timeout: 5)
    XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    XCTAssertEqual(replies.first?["status"] as? String, "error")
    XCTAssertEqual(replies.first?["error_code"] as? String, "timeout")
    XCTAssertEqual(cancelled, 1, "the search was cancelled")

    // MapKit answering after all changes nothing.
    late?(.success([candidate("A", north: 1)]))
    let settle = expectation(description: "settle")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { settle.fulfill() }
    wait(for: [settle], timeout: 5)
    XCTAssertEqual(replies.count, 1)
    XCTAssertEqual(cancelled, 1)
  }

  func testAnAnswerBeforeTheTimeoutIsTheOnlyReply() {
    var cancelled = 0
    let quick = PlacesPlugin(
      search: { _, done in
        DispatchQueue.main.async { done(.failure(NSError(domain: MKErrorDomain, code: 4))) }
        return { cancelled += 1 }
      }, timeout: 0.3)
    var replies = 0
    let replied = expectation(description: "reply")
    quick.handle(FlutterMethodCall(methodName: "nearbyFood", arguments: ["lat": 1, "lon": 2])) { _ in
      replies += 1
      replied.fulfill()
    }
    wait(for: [replied], timeout: 5)
    let settle = expectation(description: "past the timeout")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { settle.fulfill() }
    wait(for: [settle], timeout: 5)
    XCTAssertEqual(replies, 1)
    XCTAssertEqual(cancelled, 0, "a finished search is not cancelled")
  }

  // MARK: - the real MapKit

  /// The simulator's own MapKit at a public landmark: food places come
  /// back nearest first in the reply's shape, and the app has still never
  /// been asked about location (no CLLocationManager anywhere in it, no
  /// NSLocation key). Skipped when the simulator cannot reach Apple's
  /// servers.
  func testRealMapKitAtAPublicLandmarkNeedsNoLocationPermission() throws {
    let (reply, onMain) = call(
      PlacesPlugin(), ["lat": landmark.lat, "lon": landmark.lon, "radius_m": 100], timeout: 15)
    XCTAssertTrue(onMain)
    let map = reply as? [String: Any] ?? [:]
    let status = map["status"] as? String
    if status == "error" || status == "throttled" {
      throw XCTSkip("MapKit unavailable here: \(map["error_code"] ?? status ?? "-")")
    }
    XCTAssertEqual(status, "ok")
    let places = map["places"] as? [[String: Any]] ?? []
    XCTAssertGreaterThan(places.count, 3, "Times Square has food places within 100 m")
    let distances = places.compactMap { $0["distance_m"] as? Int }
    XCTAssertEqual(distances.count, places.count)
    XCTAssertEqual(distances, distances.sorted())
    for place in places {
      XCTAssertTrue(
        Set(place.keys).isSubset(of: ["name", "category", "distance_m", "url_host", "country"]))
      XCTAssertFalse((place["name"] as? String ?? "").isEmpty)
      // Times Square: a place that names its country names the US.
      if let country = place["country"] as? String { XCTAssertEqual(country, "US") }
    }
    XCTAssertTrue(places.contains { ($0["url_host"] as? String) != nil }, "some list a website")
    XCTAssertEqual(
      CLLocationManager().authorizationStatus, .notDetermined,
      "the app asked for location: the places channel must never need it")
  }
}

/// iCloud Backup's file layer (Runner/CloudFiles.swift), on a temporary
/// folder: NSFileCoordinator coordinates local files the same way, so the
/// owner rule, the checks before a replace, the previous-copy rotation and
/// the delete are the real code paths. What only iCloud can show
/// (downloads, eviction, conflict versions, the metadata query) is on the
/// owner's device checklist (docs/RELEASING.md § iCloud container).
class CloudFilesTests: XCTestCase {
  private let me = "0123456789abcdef0123456789abcdef"
  private let other = "fedcba9876543210fedcba9876543210"
  private var root: URL!
  private var files: CloudFiles!
  private let queue: OperationQueue = {
    let q = OperationQueue()
    q.maxConcurrentOperationCount = 1
    return q
  }()

  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory
      .appendingPathComponent("cloudfiles-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    files = CloudFiles(root: root)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: root)
  }

  // MARK: - fixtures

  private func body(
    kind: String = "records", id: String, seq: Any, version: Any = 2, tables: String = "{\"meals\":[]}"
  ) -> Data {
    let seqText = seq is String ? "\"\(seq)\"" : "\(seq)"
    let text =
      "{\"format\":\"calorie_tracker_export\",\"version\":\(version),"
      + "\"exported_at\":\"2026-11-11T08:00:00.000Z\","
      + "\"backup\":{\"kind\":\"\(kind)\",\"install_id\":\"\(id)\",\"seq\":\(seqText)},"
      + "\"tables\":\(tables)}"
    return Data(text.utf8)
  }

  private func sha(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  /// A source file as Dart writes it to tmp before asking for the write.
  private func source(_ data: Data) throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("src-\(UUID().uuidString).json")
    try data.write(to: url)
    return url
  }

  private func put(_ data: Data, at path: String) throws {
    let url = files.url(for: path)!
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
  }

  private func read(_ path: String) -> Data? {
    try? Data(contentsOf: files.url(for: path)!)
  }

  private func write(
    _ data: Data, to path: String, expect: CloudFiles.Expect, keepPrevious: String? = nil,
    sha override: String? = nil
  ) throws -> [String: Any] {
    let src = try source(data)
    let req = CloudFiles.WriteRequest(
      path: path, source: src, bytes: data.count, sha256: override ?? sha(data), expect: expect,
      keepPreviousPath: keepPrevious, allowDownload: false)
    let done = expectation(description: "write")
    var reply: [String: Any] = [:]
    files.write(req, queue: queue, timeout: 10) { outcome in
      reply = CloudFiles.reply(outcome, protectedDataAvailable: true)
      done.fulfill()
    }
    wait(for: [done], timeout: 15)
    return reply
  }

  private func delete(_ path: String, expect: CloudFiles.Expect) -> [String: Any] {
    let done = expectation(description: "delete")
    var reply: [String: Any] = [:]
    files.delete(path, expect: expect, queue: queue, timeout: 10) { outcome in
      reply = CloudFiles.reply(outcome, protectedDataAvailable: true)
      done.fulfill()
    }
    wait(for: [done], timeout: 15)
    return reply
  }

  // MARK: - the header

  func testHeaderIsReadFromTheFirstBytesOnly() {
    let big = body(
      id: me, seq: 17,
      tables: "{\"meals\":[" + Array(repeating: "{\"x\":1}", count: 20000).joined(separator: ",") + "]}")
    XCTAssertGreaterThan(big.count, CloudFiles.headerLimit)
    let header = CloudFiles.parseHeader(big.prefix(CloudFiles.headerLimit))
    XCTAssertEqual(CloudFiles.installId(of: header), me)
    XCTAssertEqual(CloudFiles.seq(of: header), 17)
  }

  func testAnUnknownOwnerIsAnyHeaderThatFailsOneRule() {
    XCTAssertNil(CloudFiles.parseHeader(body(id: me, seq: 1, version: 1)), "version 1")
    XCTAssertNil(CloudFiles.parseHeader(body(id: me, seq: 1, version: "\"2\"")), "string version")
    XCTAssertNil(CloudFiles.parseHeader(body(id: me, seq: "1")), "string seq")
    XCTAssertNil(CloudFiles.parseHeader(body(id: me, seq: true)), "bool seq")
    XCTAssertNil(CloudFiles.parseHeader(body(id: me, seq: 1.5)), "fractional seq")
    XCTAssertNil(CloudFiles.parseHeader(body(id: "ABC", seq: 1)), "bad id")
    XCTAssertNil(CloudFiles.parseHeader(body(id: me.uppercased(), seq: 1)), "upper-case id")
    XCTAssertNil(CloudFiles.parseHeader(body(kind: "everything", id: me, seq: 1)), "kind")
    XCTAssertNil(CloudFiles.parseHeader(Data("{\"format\":\"calorie_tracker_export\"}".utf8)))
    XCTAssertNil(CloudFiles.parseHeader(Data()))
    XCTAssertNotNil(CloudFiles.parseHeader(body(kind: "pictures", id: me, seq: 0)))
  }

  func testOnlyBackupPathsResolve() {
    XCTAssertNotNil(files.url(for: "Chopstats Backup.json"))
    XCTAssertNotNil(files.url(for: "Meal Pictures/2026-10.json"))
    for bad in [
      "../x.json", "/etc/x.json", "Other/x.json", "Meal Pictures/../x.json", ".hidden.json",
      "a/b/c.json", "x.txt", "Meal Pictures/.x.json",
    ] {
      XCTAssertNil(files.url(for: bad), bad)
    }
  }

  func testTheOwnerRuleMatchesDart() {
    let mine = CloudFiles.parseHeader(body(id: me, seq: 5))
    let theirs = CloudFiles.parseHeader(body(id: other, seq: 9))
    typealias E = CloudFiles.Expect
    XCTAssertEqual(CloudFiles.checkOwner(exists: false, header: nil, expect: E(installId: me)), .absentNotAllowed)
    XCTAssertEqual(
      CloudFiles.checkOwner(exists: false, header: nil, expect: E(installId: me, allowAbsent: true)), .allowed)
    XCTAssertEqual(CloudFiles.checkOwner(exists: true, header: mine, expect: E(installId: me, seqs: [5])), .allowed)
    XCTAssertEqual(
      CloudFiles.checkOwner(exists: true, header: mine, expect: E(installId: me, seqs: [4, 6])), .changedElsewhere)
    XCTAssertEqual(CloudFiles.checkOwner(exists: true, header: mine, expect: E(installId: me)), .allowed)
    XCTAssertEqual(
      CloudFiles.checkOwner(exists: true, header: theirs, expect: E(installId: me, seqs: [0], allowAbsent: true)),
      .ownedByOther)
    XCTAssertEqual(
      CloudFiles.checkOwner(exists: true, header: theirs, expect: E(installId: me, seqs: [0], adoptFrom: other)),
      .allowed)
    // The adopted install's file only up to the seq it was adopted at.
    XCTAssertEqual(
      CloudFiles.checkOwner(
        exists: true, header: theirs, expect: E(installId: me, seqs: [0], adoptFrom: other, adoptMaxSeq: 9)),
      .allowed)
    XCTAssertEqual(
      CloudFiles.checkOwner(
        exists: true, header: theirs, expect: E(installId: me, seqs: [0], adoptFrom: other, adoptMaxSeq: 8)),
      .ownedByOther)
    XCTAssertTrue(E(installId: me, adoptFrom: other, adoptMaxSeq: 9).owns(theirs))
    XCTAssertFalse(E(installId: me, adoptFrom: other, adoptMaxSeq: 8).owns(theirs))
    XCTAssertTrue(E(installId: me, adoptFrom: other, adoptMaxSeq: 1).owns(mine))
    XCTAssertFalse(E(installId: me, adoptFrom: other).owns(nil))
    XCTAssertEqual(
      CloudFiles.checkOwner(exists: true, header: nil, expect: E(installId: me, allowAbsent: true)), .unknownOwner)
    XCTAssertEqual(
      CloudFiles.checkOwner(exists: true, header: nil, expect: E(installId: me, replaceUnknown: true)), .allowed)
  }

  func testExpectFromDartIgnoresAnAdoptIdThatIsNotOne() {
    let e = CloudFiles.Expect([
      "installId": me, "seqs": [NSNumber(value: 3)], "adoptFrom": "nope", "allowAbsent": true,
    ])
    XCTAssertEqual(e?.seqs, [3])
    XCTAssertNil(e?.adoptFrom)
    XCTAssertNil(e?.adoptMaxSeq)
    XCTAssertNil(CloudFiles.Expect(["installId": "short"]))
    let bounded = CloudFiles.Expect([
      "installId": me, "adoptFrom": other, "adoptMaxSeq": NSNumber(value: 7), "allowAbsent": false,
    ])
    XCTAssertEqual(bounded?.adoptMaxSeq, 7)
  }

  // MARK: - write

  func testTheFirstWriteCreatesTheFileAndItsFolder() throws {
    let data = body(kind: "pictures", id: me, seq: 1)
    let r = try write(data, to: "Meal Pictures/2026-10.json", expect: .init(installId: me, allowAbsent: true))
    XCTAssertEqual(r["status"] as? String, "ok")
    XCTAssertEqual(r["bytes"] as? Int, data.count)
    XCTAssertEqual(read("Meal Pictures/2026-10.json"), data)
  }

  func testAMissingFileIsNotCreatedWithoutPermission() throws {
    let r = try write(body(id: me, seq: 2), to: "Chopstats Backup.json", expect: .init(installId: me, seqs: [1]))
    XCTAssertEqual(r["status"] as? String, "absentNotAllowed")
    XCTAssertNil(read("Chopstats Backup.json"))
  }

  func testAnotherInstallsFileIsNeverReplaced() throws {
    let theirs = body(id: other, seq: 9)
    try put(theirs, at: "Chopstats Backup.json")
    let r = try write(
      body(id: me, seq: 1), to: "Chopstats Backup.json",
      expect: .init(installId: me, seqs: [0], allowAbsent: true))
    XCTAssertEqual(r["status"] as? String, "ownedByOther")
    let header = r["header"] as? [String: Any]
    XCTAssertEqual(CloudFiles.installId(of: header), other)
    XCTAssertEqual(read("Chopstats Backup.json"), theirs)
  }

  func testOwnFileAtAnUnexpectedSeqWasChangedElsewhere() throws {
    let copy = body(id: me, seq: 40)
    try put(copy, at: "Chopstats Backup.json")
    let r = try write(body(id: me, seq: 8), to: "Chopstats Backup.json", expect: .init(installId: me, seqs: [7]))
    XCTAssertEqual(r["status"] as? String, "changedElsewhere")
    XCTAssertEqual(read("Chopstats Backup.json"), copy)
  }

  func testAnUnreadableFileIsLeftAlone() throws {
    try put(Data("my notes".utf8), at: "Chopstats Backup.json")
    let r = try write(
      body(id: me, seq: 1), to: "Chopstats Backup.json",
      expect: .init(installId: me, seqs: [0], allowAbsent: true))
    XCTAssertEqual(r["status"] as? String, "unknownOwner")
    XCTAssertEqual(read("Chopstats Backup.json"), Data("my notes".utf8))
  }

  func testOwnFileAtTheExpectedSeqIsReplacedAndThePreviousCopyKept() throws {
    let old = body(id: me, seq: 7)
    try put(old, at: "Chopstats Backup.json")
    let new = body(id: me, seq: 8, tables: "{\"meals\":[{\"id\":1}]}")
    let r = try write(
      new, to: "Chopstats Backup.json", expect: .init(installId: me, seqs: [7, 8]),
      keepPrevious: "Chopstats Backup (previous).json")
    XCTAssertEqual(r["status"] as? String, "ok")
    XCTAssertEqual(read("Chopstats Backup.json"), new)
    XCTAssertEqual(read("Chopstats Backup (previous).json"), old)
  }

  func testAPreviousCopyOfAnotherInstallIsNotOverwritten() throws {
    try put(body(id: me, seq: 7), at: "Chopstats Backup.json")
    let theirs = body(id: other, seq: 3)
    try put(theirs, at: "Chopstats Backup (previous).json")
    let r = try write(
      body(id: me, seq: 8), to: "Chopstats Backup.json", expect: .init(installId: me, seqs: [7]),
      keepPrevious: "Chopstats Backup (previous).json")
    XCTAssertEqual(r["status"] as? String, "ok")
    XCTAssertEqual(read("Chopstats Backup (previous).json"), theirs)
  }

  func testTheAdoptedInstallsFileIsReplacedAfterARestore() throws {
    try put(body(id: other, seq: 30), at: "Chopstats Backup.json")
    let mine = body(id: me, seq: 1)
    let r = try write(
      mine, to: "Chopstats Backup.json", expect: .init(installId: me, seqs: [0], adoptFrom: other))
    XCTAssertEqual(r["status"] as? String, "ok")
    XCTAssertEqual(read("Chopstats Backup.json"), mine)
  }

  func testASourceThatIsNotWhatDartWroteIsRefused() throws {
    let data = body(id: me, seq: 1)
    var r = try write(
      data, to: "Chopstats Backup.json", expect: .init(installId: me, allowAbsent: true),
      sha: String(repeating: "0", count: 64))
    XCTAssertEqual(r["status"] as? String, "verifyFailed")
    // A source naming another install is refused too.
    r = try write(body(id: other, seq: 1), to: "Chopstats Backup.json", expect: .init(installId: me, allowAbsent: true))
    XCTAssertEqual(r["status"] as? String, "verifyFailed")
    XCTAssertNil(read("Chopstats Backup.json"))
  }

  // MARK: - delete

  func testDeleteRemovesOnlyThisInstallsFiles() {
    try? put(body(kind: "pictures", id: me, seq: 1), at: "Meal Pictures/2026-10.json")
    try? put(body(kind: "pictures", id: other, seq: 1), at: "Meal Pictures/2026-11.json")
    var r = delete("Meal Pictures/2026-10.json", expect: .init(installId: me))
    XCTAssertEqual(r["status"] as? String, "ok")
    XCTAssertEqual(r["deleted"] as? Int, 1)
    XCTAssertNil(read("Meal Pictures/2026-10.json"))
    r = delete("Meal Pictures/2026-11.json", expect: .init(installId: me))
    XCTAssertEqual(r["status"] as? String, "ownedByOther")
    XCTAssertNotNil(read("Meal Pictures/2026-11.json"))
    r = delete("Meal Pictures/2026-12.json", expect: .init(installId: me))
    XCTAssertEqual(r["deleted"] as? Int, 0, "nothing there is nothing to do")
  }

  private func deleteAll(_ paths: [String], expect: CloudFiles.Expect) -> [String: Any] {
    let done = expectation(description: "deleteAll")
    var reply: [String: Any] = [:]
    files.deleteAll(paths, expect: expect, queue: queue, timeout: 10, protectedDataAvailable: true) { r in
      reply = r
      done.fulfill()
    }
    wait(for: [done], timeout: 30)
    return reply
  }

  /// Before iOS 17 an evicted iCloud file is a hidden `.<name>.icloud`
  /// placeholder: on a local folder it is the one way to have a file that
  /// exists but is not downloaded.
  private func putPlaceholder(for path: String) throws {
    let url = files.url(for: path)!
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let placeholder = url.deletingLastPathComponent()
      .appendingPathComponent(".\(url.lastPathComponent).icloud")
    try Data("placeholder".utf8).write(to: placeholder)
  }

  func testAFileNotOnThisPhoneIsLeftAndTheBatchGoesOn() throws {
    try put(body(kind: "pictures", id: me, seq: 1), at: "Meal Pictures/2026-08.json")
    try putPlaceholder(for: "Meal Pictures/2026-09.json")
    try put(body(kind: "pictures", id: other, seq: 1), at: "Meal Pictures/2026-10.json")
    try put(body(id: me, seq: 1), at: "Chopstats Backup.json")
    XCTAssertTrue(CloudFiles.itemExists(files.url(for: "Meal Pictures/2026-09.json")!))
    XCTAssertFalse(CloudFiles.isDownloaded(files.url(for: "Meal Pictures/2026-09.json")!))
    let r = deleteAll(
      [
        "Meal Pictures/2026-08.json", "Meal Pictures/2026-09.json", "Meal Pictures/2026-10.json",
        "Chopstats Backup.json",
      ], expect: .init(installId: me))
    XCTAssertEqual(r["status"] as? String, "ok")
    XCTAssertEqual(r["deleted"] as? Int, 2)
    XCTAssertEqual(r["refused"] as? Int, 1)
    XCTAssertEqual(r["left"] as? Int, 1)
    XCTAssertNil(read("Meal Pictures/2026-08.json"))
    XCTAssertNil(read("Chopstats Backup.json"), "the batch went on past the evicted month")
    XCTAssertNotNil(read("Meal Pictures/2026-10.json"), "another install's file stays")
  }

  func testTheFolderIsRemovedOnlyWhenNothingIsInIt() throws {
    let folder = root.appendingPathComponent("Meal Pictures", isDirectory: true)
    try put(body(kind: "pictures", id: other, seq: 1), at: "Meal Pictures/2026-10.json")
    XCTAssertFalse(CloudFiles.removeFolderIfEmpty(folder), "a month landed: the folder stays")
    XCTAssertNotNil(read("Meal Pictures/2026-10.json"))
    try FileManager.default.removeItem(at: files.url(for: "Meal Pictures/2026-10.json")!)
    try putPlaceholder(for: "Meal Pictures/2026-11.json")
    XCTAssertFalse(CloudFiles.removeFolderIfEmpty(folder), "a placeholder is something")
    try FileManager.default.removeItem(
      at: folder.appendingPathComponent(".2026-11.json.icloud"))
    XCTAssertTrue(CloudFiles.removeFolderIfEmpty(folder))
    XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
  }

  func testDeletingTheLastMonthRemovesTheFolderAndOneLeftKeepsIt() throws {
    let folder = root.appendingPathComponent("Meal Pictures", isDirectory: true)
    try put(body(kind: "pictures", id: me, seq: 1), at: "Meal Pictures/2026-09.json")
    try put(body(kind: "pictures", id: other, seq: 1), at: "Meal Pictures/2026-10.json")
    _ = deleteAll(["Meal Pictures/2026-09.json"], expect: .init(installId: me))
    // The removal is its own coordination after the reply: give it time.
    for _ in 0..<20 { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    XCTAssertNotNil(read("Meal Pictures/2026-10.json"), "another install's month stays")
    try FileManager.default.removeItem(at: files.url(for: "Meal Pictures/2026-10.json")!)
    try put(body(kind: "pictures", id: me, seq: 1), at: "Meal Pictures/2026-11.json")
    _ = deleteAll(["Meal Pictures/2026-11.json"], expect: .init(installId: me))
    var gone = false
    for _ in 0..<60 where !gone {
      RunLoop.current.run(until: Date().addingTimeInterval(0.05))
      gone = !FileManager.default.fileExists(atPath: folder.path)
    }
    XCTAssertTrue(gone, "the empty folder is removed")
  }

  // MARK: - conflicts

  private func resolve(_ path: String, timeout: TimeInterval) -> [String: Any] {
    let done = expectation(description: "resolve")
    var reply: [String: Any] = [:]
    files.resolveConflicts(path, installIds: [me], queue: queue, timeout: timeout) { outcome in
      reply = CloudFiles.reply(outcome, protectedDataAvailable: true)
      done.fulfill()
    }
    wait(for: [done], timeout: 10)
    return reply
  }

  func testResolvingAFileWithoutConflictsLeavesNone() throws {
    try put(body(id: me, seq: 1), at: "Chopstats Backup.json")
    let r = resolve("Chopstats Backup.json", timeout: 5)
    XCTAssertEqual(r["status"] as? String, "ok")
    XCTAssertEqual(r["left"] as? Int, 0)
  }

  func testResolvingTimesOutWhileAnotherAccessHoldsTheFile() throws {
    try put(body(id: me, seq: 1), at: "Chopstats Backup.json")
    let url = files.url(for: "Chopstats Backup.json")!
    let held = expectation(description: "held")
    let release = DispatchSemaphore(value: 0)
    NSFileCoordinator(filePresenter: nil).coordinate(
      with: [.writingIntent(with: url, options: .forReplacing)], queue: OperationQueue()
    ) { _ in
      held.fulfill()
      release.wait()
    }
    wait(for: [held], timeout: 5)
    let r = resolve("Chopstats Backup.json", timeout: 0.5)
    release.signal()
    XCTAssertEqual(r["status"] as? String, "timeout", "never waits forever for the claim")
  }

  // MARK: - errors and the plugin's pure parts

  func testErrorsCarryCodesNeverText() {
    let quota = NSError(domain: NSCocoaErrorDomain, code: 4354, userInfo: [NSLocalizedDescriptionKey: "/private/x"])
    XCTAssertEqual(CloudFiles.errorReply(quota, protectedDataAvailable: true)["status"] as? String, "quota")
    let locked = NSError(domain: NSCocoaErrorDomain, code: 257)
    XCTAssertEqual(CloudFiles.errorReply(locked, protectedDataAvailable: false)["status"] as? String, "locked")
    let other = CloudFiles.errorReply(locked, protectedDataAvailable: true)
    XCTAssertEqual(other["status"] as? String, "error")
    XCTAssertEqual(other["code"] as? Int, 257)
    XCTAssertEqual(Set(other.keys), ["status", "domain", "code"])
  }

  func testOneFileNotAvailableYetIsNotDownloadedNeverTheContainerUnavailable() {
    let notYet = NSError(domain: NSCocoaErrorDomain, code: 4353)
    XCTAssertEqual(
      CloudFiles.errorReply(notYet, protectedDataAvailable: true)["status"] as? String, "notDownloaded")
    XCTAssertEqual(
      CloudFiles.reply(.failure(notYet), protectedDataAvailable: true)["status"] as? String, "notDownloaded")
  }

  func testMetadataPathsAreRelativeToDocuments() {
    let docs = URL(fileURLWithPath: "/x/Mobile Documents/iCloud~dev/Documents", isDirectory: true)
    XCTAssertEqual(
      CloudBackupPlugin.relativePath(docs.appendingPathComponent("Chopstats Backup.json")),
      "Chopstats Backup.json")
    XCTAssertEqual(
      CloudBackupPlugin.relativePath(docs.appendingPathComponent("Meal Pictures/2026-10.json")),
      "Meal Pictures/2026-10.json")
    XCTAssertNil(CloudBackupPlugin.relativePath(docs.appendingPathComponent("Other/x.json")))
  }

  func testTheAccountTokenIsComparedByEquality() {
    let defaults = UserDefaults(suiteName: "cloudfiles-\(UUID().uuidString)")!
    XCTAssertFalse(CloudBackupPlugin.noteToken("account-a" as NSString, defaults: defaults), "first sight")
    XCTAssertFalse(CloudBackupPlugin.noteToken("account-a" as NSString, defaults: defaults))
    XCTAssertTrue(CloudBackupPlugin.noteToken("account-b" as NSString, defaults: defaults))
    XCTAssertFalse(CloudBackupPlugin.noteToken("account-b" as NSString, defaults: defaults), "reported once")
  }

  func testTheContainerIdIsTheOneDartUses() {
    XCTAssertEqual(CloudBackupPlugin.containerIdentifier, "iCloud.dev.calorietracker.calorieTracker")
  }

  /// iOS gives no identity token when signed out AND while iCloud Drive is
  /// off for the phone or for the app: noAccount stands for all of them
  /// (its line asks for both), except on a build without iCloud.
  func testNoIdentityIsNoAccountOnlyOnABuildWithICloud() {
    XCTAssertEqual(CloudBackupPlugin.statusName(token: true, container: true, iCloudBuild: true), "ok")
    XCTAssertEqual(
      CloudBackupPlugin.statusName(token: true, container: false, iCloudBuild: true), "unavailable")
    XCTAssertEqual(
      CloudBackupPlugin.statusName(token: false, container: false, iCloudBuild: true), "noAccount")
    XCTAssertEqual(
      CloudBackupPlugin.statusName(token: false, container: true, iCloudBuild: true), "noAccount",
      "no identity: never ok")
    XCTAssertEqual(
      CloudBackupPlugin.statusName(token: false, container: false, iCloudBuild: false), "unavailable",
      "a build without iCloud: no sign-in would help")
  }

  func testTheBuildWithICloudNamesTheContainerInInfoPlist() {
    XCTAssertTrue(CloudBackupPlugin.iCloudBuild(), "Runner's own Info.plist")
    XCTAssertFalse(CloudBackupPlugin.iCloudBuild(nil))
    XCTAssertFalse(CloudBackupPlugin.iCloudBuild([:]))
    XCTAssertFalse(
      CloudBackupPlugin.iCloudBuild(["NSUbiquitousContainers": ["iCloud.other": [String: Any]()]]))
    XCTAssertTrue(
      CloudBackupPlugin.iCloudBuild([
        "NSUbiquitousContainers": [CloudBackupPlugin.containerIdentifier: [String: Any]()]
      ]))
  }
}

/// When the metadata query runs (CloudBackupPlugin.swift, CloudQueryPlan):
/// in iOS only after url(forUbiquityContainerIdentifier:) found the
/// container in the process, and again when the container comes back or
/// the account changes.
class CloudQueryPlanTests: XCTestCase {
  func testTheQueryStartsOnlyAfterAFetchFoundTheContainer() {
    var plan = CloudQueryPlan()
    plan.watch()
    XCTAssertFalse(plan.running, "startWatching alone starts nothing")
    XCTAssertEqual(plan.fetched(found: false), .none, "no container yet")
    XCTAssertEqual(plan.fetched(found: true), .start)
    XCTAssertTrue(plan.running)
    XCTAssertEqual(plan.fetched(found: true), .none, "started once")
  }

  func testANewAccountOrAContainerThatCameBackStartsItAgain() {
    var plan = CloudQueryPlan()
    plan.watch()
    XCTAssertEqual(plan.fetched(found: true), .start)
    XCTAssertEqual(plan.fetched(found: true, accountChanged: true), .restart)
    XCTAssertEqual(plan.fetched(found: true), .none)
    XCTAssertEqual(plan.fetched(found: false), .none, "signed out: kept until there is a container")
    XCTAssertEqual(plan.fetched(found: false), .none)
    XCTAssertEqual(plan.fetched(found: true), .restart, "signed in again")
    XCTAssertEqual(plan.fetched(found: true), .none)
  }

  func testNothingRunsWhileNobodyWatches() {
    var plan = CloudQueryPlan()
    XCTAssertEqual(plan.fetched(found: true), .none, "a status call before startWatching")
    plan.watch()
    XCTAssertEqual(plan.fetched(found: true), .start)
    XCTAssertTrue(plan.unwatch(), "stopWatching stops it")
    XCTAssertFalse(plan.unwatch())
    XCTAssertEqual(plan.fetched(found: true, accountChanged: true), .none)
    plan.watch()
    XCTAssertEqual(plan.fetched(found: true), .start)
  }
}

// MARK: - Check new photos (2026-11-28)

/// A headless engine that runs no Dart: it records what the runner asks of
/// it, and Dart's side of the channel is the test's.
@MainActor
private final class FakeScanEngine: HeadlessScanEngine {
  var startArguments: (entrypoint: String, libraryURI: String, args: [String], channel: String)?
  var startSucceeds = true
  var onCall: ((String, Any?, @escaping (Any?) -> Void) -> Void)?
  var sent: [String] = []
  var destroyed = 0

  func start(
    entrypoint: String, libraryURI: String, args: [String], channel: String,
    onCall: @escaping (String, Any?, @escaping (Any?) -> Void) -> Void
  ) -> Bool {
    startArguments = (entrypoint, libraryURI, args, channel)
    self.onCall = onCall
    return startSucceeds
  }

  func send(_ method: String) { sent.append(method) }
  func destroy() { destroyed += 1 }

  /// Dart calls [method] on the channel; returns iOS's reply.
  @discardableResult
  func dart(_ method: String, _ arguments: Any? = nil) -> Any? {
    var replied: Any?
    onCall?(method, arguments) { replied = $0 }
    return replied
  }
}

/// The runner's world, faked: a clock that moves only when told (or when
/// the runner sleeps), timers the test fires, a private notification
/// centre, and a preferences suite of its own.
@MainActor
private final class RunnerRig {
  var now = Date(timeIntervalSince1970: 1_800_000_000)
  var engines: [FakeScanEngine] = []
  var timers: [(at: Date, work: @MainActor () -> Void)] = []
  var onScreen = false
  var refresh = false
  /// When workmanager created a refresh engine, for a test that uses the
  /// real HeadlessScanRunner.refreshGoing.
  var refreshAt: Date?
  var mostAlive = 0
  var sleeps = 0
  let notifications = NotificationCenter()
  let suite = "RunnerRig.\(UUID().uuidString)"
  let defaults: UserDefaults
  var makeFails = false

  init() { defaults = UserDefaults(suiteName: suite)! }
  deinit { UserDefaults().removePersistentDomain(forName: suite) }

  var alive: Int { engines.filter { $0.destroyed == 0 && $0.startArguments != nil }.count }

  var env: HeadlessScanRunner.Environment {
    HeadlessScanRunner.Environment(
      makeEngine: {
        let engine = FakeScanEngine()
        engine.startSucceeds = !self.makeFails
        self.engines.append(engine)
        return engine
      },
      now: { MainActor.assumeIsolated { self.now } },
      sleep: { seconds in
        await MainActor.run {
          self.sleeps += 1
          self.now = self.now.addingTimeInterval(seconds)
        }
        await Task.yield()
        return !Task.isCancelled
      },
      after: { delay, work in
        MainActor.assumeIsolated {
          self.timers.append((self.now.addingTimeInterval(max(0, delay)), work))
        }
      },
      appOnScreen: { self.onScreen },
      defaults: defaults,
      refreshGoing: { self.refresh },
      notifications: notifications)
  }

  /// Runs every timer due by now, in order, including any they add.
  func fireDue() {
    while let i = timers.firstIndex(where: { $0.at <= now }) {
      let t = timers.remove(at: i)
      t.work()
      mostAlive = max(mostAlive, alive)
    }
  }

  /// Lets the tasks the test started run until [done] holds.
  func settle(_ done: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
    for _ in 0..<200 {
      mostAlive = max(mostAlive, alive)
      if done() { return }
      fireDue()
      await Task.yield()
    }
    XCTFail("did not settle", file: file, line: line)
  }
}

private let doneMap: [String: Any] = [
  "meals": 1, "leftovers": 0, "waiting": 2, "stop": "done", "overlapped": false,
  "line": "Logged 1 meal. 2 more photos are not checked yet.",
]

/// The Check new photos action's engine (Runner/HeadlessScanRunner.swift):
/// one run at a time, a follow-up for a request that comes while one goes,
/// and the engine destroyed on every way a run ends, before the request is
/// answered.
@MainActor
final class HeadlessScanRunnerTests: XCTestCase {

  func testTheNamesAreDartsAndTheEngineStartsAtTheEntryPointWithTheStamp() async {
    XCTAssertEqual(HeadlessScanRunner.channelName, "dev.calorietracker/intentscan")
    XCTAssertEqual(HeadlessScanRunner.entrypoint, "checkNewPhotosMain")
    XCTAssertEqual(HeadlessScanRunner.libraryURI, "package:calorie_tracker/ui/intent_scan.dart")
    XCTAssertEqual(HeadlessScanRunner.intentRunDefaultsKey, "flutter.background.intent_run_iso")
    let rig = RunnerRig()
    let runner = HeadlessScanRunner(rig.env)
    let stamp = CheckNewPhotos.launchStamp(rig.now)
    let task = Task { await runner.request(started: rig.now, stamp: stamp) }
    await rig.settle { rig.engines.count == 1 }
    let engine = rig.engines[0]
    XCTAssertEqual(engine.startArguments?.entrypoint, "checkNewPhotosMain")
    XCTAssertEqual(engine.startArguments?.libraryURI, "package:calorie_tracker/ui/intent_scan.dart")
    // SPIKE BUILD: whether the phone is locked as the run starts.
    XCTAssertEqual(engine.startArguments?.args, [stamp, "locked=0"])
    XCTAssertEqual(engine.startArguments?.channel, "dev.calorietracker/intentscan")
    // The flag a refresh run reads, and the launch stamp, before Dart runs.
    XCTAssertEqual(rig.defaults.string(forKey: HeadlessScanRunner.intentRunDefaultsKey), stamp)
    XCTAssertEqual(rig.defaults.string(forKey: AppDelegate.backgroundLaunchDefaultsKey), stamp)
    engine.dart("done", doneMap)
    XCTAssertEqual(engine.destroyed, 0, "never from inside its own handler")
    await rig.settle { engine.destroyed == 1 }
    let result = await task.value
    XCTAssertEqual(
      result,
      .answered(
        .init(
          meals: 1, waiting: 2, stop: "done",
          line: "Logged 1 meal. 2 more photos are not checked yet.")))
    XCTAssertNil(rig.defaults.string(forKey: HeadlessScanRunner.intentRunDefaultsKey))
    XCTAssertFalse(runner.busy)
  }

  /// The Camera closed twice: the second request waits for the first run
  /// and then runs once itself (a photo taken after the first run listed
  /// the library gets a run); a third gets "busy" at once. Never two
  /// engines alive.
  func testOneRunAtATimeOneFollowUpAndTheRestBusy() async {
    let rig = RunnerRig()
    let runner = HeadlessScanRunner(rig.env)
    let first = Task { await runner.request(started: rig.now, stamp: "a") }
    await rig.settle { rig.engines.count == 1 }
    rig.now = rig.now.addingTimeInterval(3)
    let second = Task { await runner.request(started: rig.now, stamp: "b") }
    await rig.settle { rig.sleeps > 0 }
    XCTAssertEqual(rig.engines.count, 1, "the second request starts no engine while one runs")
    let third = await runner.request(started: rig.now, stamp: "c")
    XCTAssertEqual(third, .busy, "only one follow-up waits")
    rig.engines[0].dart("done", doneMap)
    await rig.settle { rig.engines.count == 2 }
    XCTAssertEqual(rig.engines[0].destroyed, 1)
    XCTAssertEqual(rig.engines[1].startArguments?.args, ["b", "locked=0"])
    rig.engines[1].dart("done", ["line": "No new photos to check.", "stop": "done"])
    await rig.settle { rig.engines[1].destroyed == 1 }
    if case .answered(let a) = await first.value {
      XCTAssertEqual(a.meals, 1)
    } else {
      XCTFail("the first request has its own answer")
    }
    let got1 = await second.value
    XCTAssertEqual(got1, .answered(.init(stop: "done", line: "No new photos to check.")))
    XCTAssertEqual(rig.mostAlive, 1)
    XCTAssertFalse(runner.busy)
  }

  /// A follow-up whose own request is too old to offer a photo when the
  /// run ahead ends says "busy" instead of starting.
  func testAFollowUpThatCannotStartInTimeIsBusy() async {
    let rig = RunnerRig()
    let runner = HeadlessScanRunner(rig.env)
    _ = Task { await runner.request(started: rig.now, stamp: "a") }
    await rig.settle { rig.engines.count == 1 }
    let second = await runner.request(started: rig.now, stamp: "b")
    XCTAssertEqual(second, .busy)
    XCTAssertEqual(rig.engines.count, 1)
    XCTAssertGreaterThanOrEqual(rig.sleeps, Int(HeadlessScanRunner.followUpLatestStart / 0.25) - 1)
    // The first run's backstop ends it.
    rig.now = rig.now.addingTimeInterval(HeadlessScanRunner.backstop)
    await rig.settle { rig.engines[0].destroyed == 1 }
  }

  /// iOS's own refresh is running (workmanager's engine): the request
  /// waits for it, then starts; past the follow-up's limit, "busy".
  func testARefreshRunIsWaitedFor() async {
    let rig = RunnerRig()
    rig.refresh = true
    let runner = HeadlessScanRunner(rig.env)
    let task = Task { await runner.request(started: rig.now, stamp: "a") }
    await rig.settle { rig.sleeps >= 4 }
    XCTAssertTrue(rig.engines.isEmpty)
    rig.refresh = false
    await rig.settle { rig.engines.count == 1 }
    rig.engines[0].dart("done", doneMap)
    await rig.settle { rig.engines[0].destroyed == 1 }
    _ = await task.value
    rig.refresh = true
    let got2 = await runner.request(started: rig.now, stamp: "b")
    XCTAssertEqual(got2, .busy)
  }

  /// Review, 2026-11-28: the Camera closed again, and the user opened
  /// Chopstats while that request waited for the run ahead. It starts no
  /// engine beside the open app's own catch-up, and says the open app
  /// checks photos itself.
  func testAFollowUpStartsNothingOnceChopstatsIsOnScreen() async {
    let rig = RunnerRig()
    let runner = HeadlessScanRunner(rig.env)
    let first = Task { await runner.request(started: rig.now, stamp: "a") }
    await rig.settle { rig.engines.count == 1 }
    let second = Task { await runner.request(started: rig.now, stamp: "b") }
    await rig.settle { rig.sleeps > 0 }
    rig.onScreen = true
    rig.engines[0].dart("done", doneMap)
    await rig.settle { rig.engines[0].destroyed == 1 }
    await rig.settle { rig.engines.count == 2 || !runner.busy }
    XCTAssertEqual(rig.engines.count, 1, "no engine beside the open app")
    if rig.engines.count == 2 {
      rig.engines[1].dart("done", doneMap)
      await rig.settle { rig.engines[1].destroyed == 1 }
    }
    let got = await second.value
    XCTAssertEqual(got, .appOnScreen)
    _ = await first.value
    XCTAssertFalse(runner.busy)
  }

  /// Review, 2026-11-28, on the real refreshGoing: iOS started its refresh
  /// while the action's run went; the refresh found the action's flag, did
  /// nothing and wrote no entry. Its engine then counted as running for
  /// 30 s, and the next Camera close waited out its 12 s and answered busy
  /// with nothing running. The refresh's note that it skipped ends that.
  func testARefreshThatSkippedDoesNotHoldTheNextRequest() async {
    let rig = RunnerRig()
    var env = rig.env
    env.refreshGoing = {
      HeadlessScanRunner.refreshGoing(
        startedAt: rig.refreshAt, now: rig.now, defaults: rig.defaults)
    }
    let runner = HeadlessScanRunner(env)
    let t0 = rig.now
    let first = Task { await runner.request(started: t0, stamp: "a") }
    await rig.settle { rig.engines.count == 1 }
    // The action's Dart has written its entry, begun at the top of perform().
    let entry = #"[{"start":"\#(CheckNewPhotos.launchStamp(t0))","platform":"ios"}]"#
    rig.defaults.set(entry, forKey: HeadlessScanRunner.runsDefaultsKey)
    // t0 + 5 s: iOS starts its refresh, whose Dart finds the flag and skips.
    rig.now = t0.addingTimeInterval(5)
    rig.refreshAt = rig.now
    rig.defaults.set(
      CheckNewPhotos.launchStamp(rig.now.addingTimeInterval(0.4)),
      forKey: HeadlessScanRunner.refreshSkippedDefaultsKey)
    // t0 + 8 s: the Camera closes again.
    rig.now = t0.addingTimeInterval(8)
    let second = Task { await runner.request(started: rig.now, stamp: "b") }
    await rig.settle { rig.sleeps > 0 }
    rig.engines[0].dart("done", doneMap)
    await rig.settle { rig.engines.count == 2 || !runner.busy }
    XCTAssertEqual(rig.engines.count, 2, "the follow-up runs once the first run is gone")
    XCTAssertLessThan(
      rig.now.timeIntervalSince(t0), 12, "it started at once, not after waiting out its 12 s")
    if rig.engines.count == 2 {
      rig.engines[1].dart("done", doneMap)
      await rig.settle { rig.engines[1].destroyed == 1 }
    }
    let got = await second.value
    XCTAssertNotEqual(got, .busy)
    _ = await first.value
    XCTAssertEqual(rig.mostAlive, 1)
  }

  func testTheBackstopDestroysTheEngineAndAnswersOutOfTime() async {
    let rig = RunnerRig()
    let runner = HeadlessScanRunner(rig.env)
    let started = rig.now
    let task = Task { await runner.request(started: started, stamp: "a") }
    await rig.settle { rig.engines.count == 1 }
    rig.now = started.addingTimeInterval(HeadlessScanRunner.backstop - 0.5)
    rig.fireDue()
    XCTAssertEqual(rig.engines[0].destroyed, 0, "not before the backstop")
    rig.now = started.addingTimeInterval(HeadlessScanRunner.backstop)
    rig.fireDue()
    XCTAssertEqual(rig.engines[0].destroyed, 1)
    let got3 = await task.value
    XCTAssertEqual(got3, .timedOut)
    // A late answer changes nothing and destroys nothing twice.
    rig.engines[0].dart("done", doneMap)
    rig.fireDue()
    XCTAssertEqual(rig.engines[0].destroyed, 1)
    XCTAssertNil(rig.defaults.string(forKey: HeadlessScanRunner.intentRunDefaultsKey))
    XCTAssertFalse(runner.busy)
    XCTAssertEqual(HeadlessScanRunner.backstop, 25)
  }

  func testACancelledActionDestroysTheEngine() async {
    let rig = RunnerRig()
    let runner = HeadlessScanRunner(rig.env)
    let task = Task { await runner.request(started: rig.now, stamp: "a") }
    await rig.settle { rig.engines.count == 1 }
    task.cancel()
    await rig.settle { rig.engines[0].destroyed == 1 }
    let got4 = await task.value
    XCTAssertEqual(got4, .cancelled)
    XCTAssertFalse(runner.busy)
  }

  func testAnEngineThatWillNotStartIsDestroyed() async {
    let rig = RunnerRig()
    rig.makeFails = true
    let runner = HeadlessScanRunner(rig.env)
    let got5 = await runner.request(started: rig.now, stamp: "a")
    XCTAssertEqual(got5, .notStarted)
    XCTAssertEqual(rig.engines[0].destroyed, 1)
    XCTAssertNil(rig.defaults.string(forKey: HeadlessScanRunner.intentRunDefaultsKey))
    XCTAssertFalse(runner.busy)
  }

  func testAnAnswerWithoutALineIsAFailure() async {
    let rig = RunnerRig()
    let runner = HeadlessScanRunner(rig.env)
    let task = Task { await runner.request(started: rig.now, stamp: "a") }
    await rig.settle { rig.engines.count == 1 }
    rig.engines[0].dart("done", ["meals": 1])
    await rig.settle { rig.engines[0].destroyed == 1 }
    let got6 = await task.value
    XCTAssertEqual(got6, .failed)
  }

  /// Dart asks whether Chopstats is on screen; and hears it when Chopstats
  /// comes to the screen during the run, so it starts no further photo.
  func testTheAppStateGoesToDart() async {
    let rig = RunnerRig()
    let runner = HeadlessScanRunner(rig.env)
    let task = Task { await runner.request(started: rig.now, stamp: "a") }
    await rig.settle { rig.engines.count == 1 }
    let engine = rig.engines[0]
    XCTAssertEqual(engine.dart("onScreen") as? Bool, false)
    rig.onScreen = true
    XCTAssertEqual(engine.dart("onScreen") as? Bool, true)
    XCTAssertTrue(engine.sent.isEmpty)
    rig.notifications.post(name: UIApplication.didBecomeActiveNotification, object: nil)
    await rig.settle { !engine.sent.isEmpty }
    XCTAssertEqual(engine.sent, ["appOnScreen"])
    rig.notifications.post(name: UIScene.didActivateNotification, object: nil)
    await rig.settle { engine.sent.count == 2 }
    XCTAssertEqual(engine.sent, ["appOnScreen", "appOnScreen"], "the scene's activation too")
    engine.dart("done", doneMap)
    await rig.settle { engine.destroyed == 1 }
    _ = await task.value
    rig.notifications.post(name: UIApplication.didBecomeActiveNotification, object: nil)
    rig.notifications.post(name: UIScene.didActivateNotification, object: nil)
    XCTAssertEqual(engine.sent.count, 2, "nothing is sent to a destroyed engine")
  }

  func testAnswersAreReadFromDartsMap() {
    XCTAssertNil(HeadlessScanRunner.Answer(nil))
    XCTAssertNil(HeadlessScanRunner.Answer(["meals": 2]))
    XCTAssertNil(HeadlessScanRunner.Answer(["line": ""]))
    XCTAssertEqual(
      HeadlessScanRunner.Answer(["line": "x", "meals": -3, "overlapped": true]),
      .init(overlapped: true, line: "x"))
    XCTAssertEqual(
      HeadlessScanRunner.Answer(doneMap),
      .init(
        meals: 1, waiting: 2, stop: "done",
        line: "Logged 1 meal. 2 more photos are not checked yet."))
  }

  private func runs(_ entries: [[String: Any]]) -> UserDefaults {
    let defaults = UserDefaults(suiteName: "refreshGoing.\(UUID().uuidString)")!
    let data = try! JSONSerialization.data(withJSONObject: entries)
    defaults.set(String(data: data, encoding: .utf8)!, forKey: HeadlessScanRunner.runsDefaultsKey)
    return defaults
  }

  /// A refresh engine counts as running until its run's entry is finished,
  /// or for 30 s; Dart's microsecond instants are read.
  func testARefreshRunIsGoingUntilItsEntryIsFinished() {
    let at = Date(timeIntervalSince1970: 1_800_000_000)
    XCTAssertEqual(HeadlessScanRunner.runsDefaultsKey, "flutter.background.runs_v1")
    XCTAssertFalse(HeadlessScanRunner.refreshGoing(startedAt: nil, now: at, defaults: runs([])))
    let open = runs([["start": "2027-01-15T08:00:00.123456Z", "platform": "ios"]])
    let start = HeadlessScanRunner.parseInstant("2027-01-15T08:00:00.123456Z")!
    XCTAssertEqual(start.timeIntervalSince1970, 1_800_000_000.123, accuracy: 0.001)
    XCTAssertTrue(
      HeadlessScanRunner.refreshGoing(startedAt: at, now: at.addingTimeInterval(5), defaults: open))
    let finished = runs([
      ["start": "2027-01-15T08:00:00.123456Z", "end": "2027-01-15T08:00:04.000Z", "platform": "ios"]
    ])
    XCTAssertFalse(
      HeadlessScanRunner.refreshGoing(
        startedAt: at, now: at.addingTimeInterval(5), defaults: finished))
    // An older run's finished entry says nothing about this one.
    let older = runs([["start": "2027-01-15T07:30:00Z", "end": "2027-01-15T07:30:09Z"]])
    XCTAssertTrue(
      HeadlessScanRunner.refreshGoing(startedAt: at, now: at.addingTimeInterval(5), defaults: older))
    XCTAssertFalse(
      HeadlessScanRunner.refreshGoing(
        startedAt: at, now: at.addingTimeInterval(HeadlessScanRunner.refreshEngineMaxAge),
        defaults: open))
    XCTAssertTrue(
      HeadlessScanRunner.refreshGoing(
        startedAt: at, now: at.addingTimeInterval(1), defaults: runs([["garbage": 1]])),
      "unreadable: the age decides")
    // Review, 2026-11-28: a refresh run that found another run going wrote
    // no entry, only its note that it skipped; that note ends it.
    XCTAssertEqual(
      HeadlessScanRunner.refreshSkippedDefaultsKey, "flutter.background.refresh_skipped_iso")
    let skipped = runs([["start": "2027-01-15T07:30:00Z", "end": "2027-01-15T07:30:09Z"]])
    skipped.set("2027-01-15T08:00:00.412345Z", forKey: HeadlessScanRunner.refreshSkippedDefaultsKey)
    XCTAssertFalse(
      HeadlessScanRunner.refreshGoing(startedAt: at, now: at.addingTimeInterval(5), defaults: skipped))
    // An earlier refresh's note says nothing about this one.
    skipped.set("2027-01-15T07:59:57Z", forKey: HeadlessScanRunner.refreshSkippedDefaultsKey)
    XCTAssertTrue(
      HeadlessScanRunner.refreshGoing(startedAt: at, now: at.addingTimeInterval(5), defaults: skipped))
  }
}

/// The action's own steps (Runner/CheckNewPhotosIntent.swift): every state
/// it can meet ends in an answer with its own line, never a throw; nothing
/// starts while Chopstats is on screen, before the first unlock after a
/// restart, or before Chopstats was ever opened.
@MainActor
final class CheckNewPhotosTests: XCTestCase {
  private var runs = 0
  private var runResult: HeadlessScanRunner.Result = .answered(.init(meals: 2, line: "Logged 2 meals."))

  private func env(
    state: UIApplication.State = .background, data: CheckNewPhotos.DataState = .readable,
    opened: Bool = true
  ) -> CheckNewPhotos.Environment {
    CheckNewPhotos.Environment(
      appState: { state },
      dataState: { data },
      appWasOpened: { opened },
      now: { Date(timeIntervalSince1970: 1_800_000_000) },
      run: { _, _ in
        self.runs += 1
        return self.runResult
      },
      line: { "line:\($0.rawValue)" })
  }

  func testOnScreenEvenMidSwitchStartsNothing() async {
    for state in [UIApplication.State.active, .inactive] {
      let answer = await CheckNewPhotos.check(env(state: state))
      XCTAssertEqual(answer, .init(meals: 0, line: "line:checkPhotosAppOpen", outcome: "app_open"))
    }
    XCTAssertEqual(runs, 0)
  }

  func testBeforeTheFirstUnlockAndBeforeTheFirstOpenNothingStarts() async {
    let locked = await CheckNewPhotos.check(env(data: .lockedSinceRestart))
    XCTAssertEqual(locked.line, "line:checkPhotosLocked")
    let never = await CheckNewPhotos.check(env(data: .neverWritten, opened: false))
    XCTAssertEqual(never.line, "line:checkPhotosOpenOnce")
    let notOpened = await CheckNewPhotos.check(env(opened: false))
    XCTAssertEqual(notOpened.line, "line:checkPhotosOpenOnce")
    XCTAssertEqual(runs, 0)
  }

  /// Review, 2026-11-28: the system writes the preferences file out some
  /// time after the first open set them; until then the file is missing
  /// and the values are in memory. The action said "open Chopstats once"
  /// right after the user had.
  func testRightAfterTheFirstOpenAMissingFileIsNoProofOfNeverOpened() async {
    let answer = await CheckNewPhotos.check(env(data: .neverWritten, opened: true))
    XCTAssertEqual(answer.line, "Logged 2 meals.")
    XCTAssertEqual(runs, 1)
  }

  func testEveryWayARunEndsHasALine() async {
    let cases: [(HeadlessScanRunner.Result, Int, String)] = [
      (.answered(.init(meals: 2, line: "Logged 2 meals.")), 2, "Logged 2 meals."),
      (.answered(.init(overlapped: true, line: "Another photo check is running.")), 0,
        "Another photo check is running."),
      (.busy, 0, "line:checkPhotosBusy"),
      (.appOnScreen, 0, "line:checkPhotosAppOpen"),
      (.notStarted, 0, "line:checkPhotosNotStarted"),
      (.timedOut, 0, "line:checkPhotosOutOfTime"),
      (.cancelled, 0, "line:checkPhotosOutOfTime"),
      (.failed, 0, "line:checkPhotosError"),
    ]
    for (result, meals, line) in cases {
      runResult = result
      let answer = await CheckNewPhotos.check(env())
      XCTAssertEqual(answer.meals, meals, "\(result)")
      XCTAssertEqual(answer.line, line, "\(result)")
    }
    XCTAssertEqual(runs, cases.count)
  }

  /// The lines iOS says itself, in the app's language setting, else the
  /// phone's as Dart picks it; English for a language without them.
  func testNativeLinesInTheAppsLanguage() {
    let en = CheckNewPhotos.nativeLine(.appOpen, language: "en")
    XCTAssertEqual(
      en,
      "Chopstats is open, so nothing was checked here. This works while Chopstats is in the background."
    )
    XCTAssertEqual(
      CheckNewPhotos.nativeLine(.appOpen, language: "zh"), "筷拍正在前台，这里没有检查照片。筷拍在后台时才能用。")
    XCTAssertEqual(
      CheckNewPhotos.nativeLine(.locked, language: "system", preferred: ["zh-Hant-TW"]),
      "iPhone 重新启动后请先解锁一次，然后再试。")
    XCTAssertEqual(
      CheckNewPhotos.nativeLine(.locked, language: "system", preferred: ["fr-FR"]),
      "Unlock your iPhone once after it restarts, then try again.")
    for line in CheckNewPhotos.NativeLine.allCases {
      for language in ["en", "zh"] {
        let text = CheckNewPhotos.nativeLine(line, language: language)
        XCTAssertNotEqual(text, line.rawValue, "\(line) has no \(language) text in the bundle")
        XCTAssertFalse(text.isEmpty)
      }
    }
  }

  /// Before the first unlock after a restart the preferences file cannot
  /// be opened (data protection); an unreadable file stands in for it here,
  /// where the simulator has no data protection.
  func testDataStateFromThePreferencesFile() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "CheckNewPhotosTests.\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("prefs.plist")
    XCTAssertEqual(CheckNewPhotos.dataState(preferences: file), .neverWritten)
    try Data("<plist/>".utf8).write(to: file)
    XCTAssertEqual(CheckNewPhotos.dataState(preferences: file), .readable)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
    XCTAssertEqual(CheckNewPhotos.dataState(preferences: file), .lockedSinceRestart)
    XCTAssertEqual(CheckNewPhotos.dataState(preferences: nil), .readable)
    // The real one, in the app this test runs in: written and readable.
    XCTAssertEqual(
      CheckNewPhotos.dataState(preferences: CheckNewPhotos.preferencesFile()), .readable)
  }

  func testOpenedMeansAFlutterPreferenceExists() {
    let suite = "CheckNewPhotosTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    XCTAssertFalse(CheckNewPhotos.appWasOpened(defaults))
    defaults.set(1, forKey: "other")
    XCTAssertFalse(CheckNewPhotos.appWasOpened(defaults))
    defaults.set("zh", forKey: CheckNewPhotos.appLanguageDefaultsKey)
    XCTAssertTrue(CheckNewPhotos.appWasOpened(defaults))
    XCTAssertEqual(CheckNewPhotos.appLanguage(defaults), "zh")
    XCTAssertEqual(CheckNewPhotos.appLanguageDefaultsKey, "flutter.settings.app_language")
  }

  func testTheStampIsTheLaunchStampsFormat() {
    let now = Date(timeIntervalSince1970: 1_792_400_000.25)
    let suite = "CheckNewPhotosTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    AppDelegate.stampBackgroundLaunch(defaults, now: now)
    XCTAssertEqual(
      CheckNewPhotos.launchStamp(now),
      defaults.string(forKey: AppDelegate.backgroundLaunchDefaultsKey))
  }

  @available(iOS 16.0, *)
  func testTheActionRunsLockedNeverOpensTheAppAndHasItsSymbol() {
    XCTAssertEqual(CheckNewPhotosIntent.authenticationPolicy, .alwaysAllowed)
    XCTAssertFalse(CheckNewPhotosIntent.openAppWhenRun)
    XCTAssertNotNil(UIImage(systemName: "photo.badge.checkmark"))
  }

  /// Settings' row and set-up page show only where the action exists
  /// (2026-11-28): this simulator is iOS 16 or later, so it does, except
  /// for an iPhone app on a Mac; the steps follow the major version.
  func testSettingsHearsWhetherTheActionExistsAndTheIosVersion() {
    XCTAssertTrue(CheckNewPhotos.actionAvailable(onMac: false))
    XCTAssertFalse(CheckNewPhotos.actionAvailable(onMac: true))
    let status = CheckNewPhotos.status(onMac: false, iosMajor: 27)
    XCTAssertEqual(status["available"] as? Bool, true)
    XCTAssertEqual(status["iosMajor"] as? Int, 27)
    XCTAssertEqual(CheckNewPhotos.status(onMac: true, iosMajor: 26)["available"] as? Bool, false)
    let live = CheckNewPhotos.status()
    XCTAssertEqual(live["available"] as? Bool, true)
    XCTAssertEqual(
      live["iosMajor"] as? Int, ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
  }

  func testThePluginAnswersStatusAndNothingElse() {
    let plugin = CheckNewPhotosPlugin()
    var reply: Any?
    plugin.handle(FlutterMethodCall(methodName: "status", arguments: nil)) { reply = $0 }
    let map = reply as? [String: Any]
    XCTAssertEqual(map?["available"] as? Bool, true)
    XCTAssertEqual(
      map?["iosMajor"] as? Int, ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    plugin.handle(FlutterMethodCall(methodName: "nope", arguments: nil)) { reply = $0 }
    XCTAssertTrue((reply as AnyObject?) === FlutterMethodNotImplemented)
    XCTAssertEqual(CheckNewPhotosPlugin.channelName, "dev.calorietracker/checkphotos")
  }
}

/// The real action on this simulator, end to end through a real headless
/// engine and Dart, in a state that reads and sends nothing: Watch Camera
/// Roll off. The test host is on screen, so the app state is the one thing
/// faked. The run leaves its entry, started by Shortcuts, and the answer is
/// Dart's line.
@MainActor
final class CheckNewPhotosHostedTests: XCTestCase {
  func testTheRealActionRunsDartInAGuardStateAndLeavesItsEntry() async throws {
    let defaults = UserDefaults.standard
    // Watch Camera Roll off: the guard. The daily summary off too: its
    // re-arm after the run waits for the notification permission, which
    // nobody answers in a test simulator, until the run's deadline.
    let settings: [String: Any] = [
      "flutter.settings.watcher_enabled": false, "flutter.settings.summary_enabled": false,
    ]
    let kept = settings.keys.map { ($0, defaults.object(forKey: $0)) }
    for (key, value) in settings { defaults.set(value, forKey: key) }
    defer {
      for (key, value) in kept {
        if let value = value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
      }
    }
    // The host app wrote its preferences at launch; their file is on disk
    // once the system has written it out.
    let file = try XCTUnwrap(CheckNewPhotos.preferencesFile())
    for _ in 0..<100 where !FileManager.default.fileExists(atPath: file.path) {
      try await Task.sleep(nanoseconds: 100_000_000)
    }
    let runner = HeadlessScanRunner(.live)
    var env = CheckNewPhotos.Environment.live
    env.appState = { .background }
    env.run = { started, stamp in await runner.request(started: started, stamp: stamp) }
    let began = Date()
    let answer = await CheckNewPhotos.check(env)
    let took = Date().timeIntervalSince(began)
    XCTAssertEqual(answer.meals, 0)
    XCTAssertTrue(
      [
        "Watch Camera Roll is off in Chopstats, so no photo was checked.",
        "筷拍的「监控相册」已关闭，没有检查照片。",
      ].contains(answer.line), answer.line)
    XCTAssertTrue(answer.outcome.hasPrefix("run watcher_off"), answer.outcome)
    XCTAssertLessThan(took, HeadlessScanRunner.backstop)
    let raw = try XCTUnwrap(defaults.string(forKey: "flutter.background.runs_v1"))
    let list = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [[String: Any]])
    let newest = try XCTUnwrap(list.first)
    XCTAssertEqual(newest["trigger"] as? String, "shortcuts")
    XCTAssertEqual(newest["stop"] as? String, "watcher_off")
    XCTAssertEqual(newest["platform"] as? String, "ios")
    XCTAssertEqual(newest["enumerated"] as? Int, 0)
    XCTAssertEqual(newest["offered"] as? Int, 0)
    let start = try XCTUnwrap(HeadlessScanRunner.parseInstant(newest["start"] as? String ?? ""))
    XCTAssertGreaterThanOrEqual(start.timeIntervalSince(began), -1)
    XCTAssertNil(defaults.object(forKey: HeadlessScanRunner.intentRunDefaultsKey))
    XCTAssertFalse(runner.busy)
    print("CheckNewPhotosHostedTests: answered in \(String(format: "%.2f", took)) s: \(answer.line)")
  }
}

// MARK: - SPIKE BUILD ONLY: the mealtime reminder's Check photos button

/// The mealtime action's world, faked (MealtimeSpike.swift): the app's
/// state, the lock, a background task whose expiration the test fires, a
/// run the test answers or holds, the card's post, the log, and timers.
@MainActor
private final class ReminderRig {
  var now = Date(timeIntervalSince1970: 1_800_000_000)
  var state: UIApplication.State = .background
  var protected = false
  var refuseTask = false
  /// iOS calls the expiration before beginBackgroundTask returns (a task
  /// it cannot grant).
  var expireDuringBegin = false
  var begun = 0
  var ended: [UIBackgroundTaskIdentifier] = []
  var expiration: (() -> Void)?
  var runs: [(started: Date, stamp: String)] = []
  var step: (([String: Any]) -> Void)?
  var answer: HeadlessScanRunner.Result = .answered(
    .init(meals: 1, stop: "done", line: "Logged 1 meal.", card: "Lunch logged: 650 kcal"))
  var holdRun = false
  var gate: CheckedContinuation<HeadlessScanRunner.Result, Never>?
  var cancels = 0
  var posts: [(replacing: String, id: String, body: String)] = []
  var postAnswers = true
  var saved: [[String: Any]] = []
  var timers: [(at: Date, work: @MainActor () -> Void)] = []
  var hold: TimeInterval = 60
  var refusal: CheckNewPhotos.NativeLine?

  var env: MealtimeAction.Environment {
    MealtimeAction.Environment(
      appState: { MainActor.assumeIsolated { self.state } },
      protectedDataAvailable: { MainActor.assumeIsolated { self.protected } },
      now: { MainActor.assumeIsolated { self.now } },
      processStart: { MainActor.assumeIsolated { self.now.addingTimeInterval(-0.8) } },
      appEngineStarted: { false },
      refusal: { MainActor.assumeIsolated { self.refusal } },
      beginBackgroundTask: { expiration in
        MainActor.assumeIsolated {
          self.begun += 1
          self.expiration = expiration
          if self.expireDuringBegin { expiration() }
          return self.refuseTask ? .invalid : UIBackgroundTaskIdentifier(rawValue: 42)
        }
      },
      endBackgroundTask: { id in MainActor.assumeIsolated { self.ended.append(id) } },
      run: { started, stamp, step in
        await MainActor.run {
          self.runs.append((started, stamp))
          self.step = step
        }
        let hold = await MainActor.run { self.holdRun }
        if hold {
          return await withCheckedContinuation { c in
            MainActor.assumeIsolated { self.gate = c }
          }
        }
        return await MainActor.run { self.answer }
      },
      cancelRun: { _ in
        MainActor.assumeIsolated {
          self.cancels += 1
          if let g = self.gate {
            self.gate = nil
            g.resume(returning: .cancelled)
          }
        }
      },
      post: { replacing, id, body, done in
        MainActor.assumeIsolated {
          self.posts.append((replacing, id, body))
          if self.postAnswers { done(nil) }
        }
      },
      line: { line in
        switch line {
        case .outOfTime: return "The check ran out of time. Open Chopstats to check new photos."
        default: return line.rawValue
        }
      },
      text: { key in "text:\(key)" },
      save: { entry in MainActor.assumeIsolated { self.saved.append(entry) } },
      after: { delay, work in
        MainActor.assumeIsolated { self.timers.append((self.now.addingTimeInterval(max(0, delay)), work)) }
      },
      hold: hold,
      postTimeout: 3)
  }

  var last: [String: Any] { saved.last ?? [:] }

  func fireDue() {
    while let i = timers.firstIndex(where: { $0.at <= now }) {
      let t = timers.remove(at: i)
      t.work()
    }
  }

  func settle(_ done: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
    for _ in 0..<200 {
      if done() { return }
      fireDue()
      await Task.yield()
    }
    XCTFail("did not settle", file: file, line: line)
  }
}

@MainActor
final class MealtimeActionTests: XCTestCase {
  private func response(_ action: String = MealtimeSpike.actionId, id: String = "920123",
                        result: Bool = false) -> MealtimeAction.Response {
    .init(action: action, requestId: id, resultCard: result)
  }

  func testTheNamesAreDarts() {
    XCTAssertEqual(MealtimeSpike.categoryId, "MEALTIME")
    XCTAssertEqual(MealtimeSpike.actionId, "CHECK_PHOTOS")
    XCTAssertEqual(MealtimeSpike.channelName, "dev.calorietracker/mealtime")
    XCTAssertEqual(MealtimeSpike.logDefaultsKey, "flutter.spike.reminder_log_v1")
    XCTAssertEqual(MealtimeSpike.refreshLockDefaultsKey, "flutter.background.native_locked")
  }

  /// One button, in the background, with no unlock first.
  func testTheCategoryHasOneBackgroundActionWithNoUnlock() {
    let c = MealtimeSpike.category(actionTitle: "Check photos")
    XCTAssertEqual(c.identifier, "MEALTIME")
    XCTAssertEqual(c.actions.map(\.identifier), ["CHECK_PHOTOS"])
    XCTAssertEqual(c.actions.first?.title, "Check photos")
    let options = c.actions.first?.options ?? []
    XCTAssertFalse(options.contains(.foreground))
    XCTAssertFalse(options.contains(.authenticationRequired))
    XCTAssertFalse(options.contains(.destructive))
    XCTAssertEqual(MealtimeSpike.localized("mealtimeCheckPhotos", language: "en"), "Check photos")
    XCTAssertEqual(MealtimeSpike.localized("mealtimeCheckPhotos", language: "zh"), "检查照片")
  }

  /// The launch registered it, and Dart registered none over it.
  func testTheLaunchRegisteredTheCategory() async {
    let categories = await withCheckedContinuation { c in
      UNUserNotificationCenter.current().getNotificationCategories { c.resume(returning: $0) }
    }
    XCTAssertEqual(categories.map(\.identifier), ["MEALTIME"])
    XCTAssertEqual(categories.first?.actions.map(\.identifier), ["CHECK_PHOTOS"])
  }

  func testOnlyTheButtonRunsAndOnlyOurOwnCardsStayHere() {
    XCTAssertEqual(MealtimeAction.decide(response()), .run)
    XCTAssertEqual(MealtimeAction.decide(response(result: true)), .run, "Check photos again on a result card")
    XCTAssertEqual(
      MealtimeAction.decide(response(UNNotificationDefaultActionIdentifier)), .forward,
      "a tap on the reminder itself is the plugin's")
    XCTAssertEqual(
      MealtimeAction.decide(response(UNNotificationDefaultActionIdentifier, result: true)),
      .completeOnly, "the plugin knows only its own cards and would never complete it")
    XCTAssertEqual(
      MealtimeAction.decide(response(UNNotificationDismissActionIdentifier, result: true)),
      .completeOnly)
    XCTAssertEqual(MealtimeAction.decide(response("SOMETHING_ELSE")), .forward)
    XCTAssertEqual(MealtimeAction.decide(response(UNNotificationDefaultActionIdentifier, id: "101")), .forward)
  }

  /// The open app checks photos itself: nothing runs, no task, one
  /// completion, and the tap is still logged.
  func testWithTheAppOnScreenNothingRunsAndItCompletesOnce() async {
    let rig = ReminderRig()
    rig.state = .active
    let action = MealtimeAction(rig.env)
    var completions = 0
    action.handle(response()) { completions += 1 }
    await rig.settle { completions == 1 }
    for _ in 0..<5 { await Task.yield() }
    XCTAssertEqual(completions, 1)
    XCTAssertEqual(rig.begun, 0)
    XCTAssertTrue(rig.runs.isEmpty)
    XCTAssertTrue(rig.posts.isEmpty)
    XCTAssertEqual(rig.last["run"] as? String, "app_on_screen")
    XCTAssertEqual(rig.last["state"] as? String, "active")
  }

  /// A Settings test reminder's tap whose run left nothing waiting: the
  /// card in the reminder's place with Dart's card line, one completion,
  /// and the task held until iOS ends it (or the hold), to see when iOS
  /// would.
  func testATestReminderTapWithNothingWaitingHoldsItsTaskToSeeWhenIOSEndsIt() async {
    let rig = ReminderRig()
    let action = MealtimeAction(rig.env)
    var completions = 0
    action.handle(response(id: "930123")) { completions += 1 }
    await rig.settle { rig.step != nil }
    XCTAssertEqual(rig.begun, 1)
    XCTAssertEqual(rig.runs.count, 1)
    XCTAssertEqual(rig.runs[0].stamp, CheckNewPhotos.launchStamp(rig.now))
    rig.step?(["event": "dart_start", "at": "x"])
    rig.step?(["event": "photo_end", "verdict": "saved", "ms": 11000])
    await rig.settle { completions == 1 }
    // In the reminder's place, under an identifier of its own: iOS
    // removes the reminder's as it dismisses the card.
    XCTAssertEqual(rig.posts.map(\.replacing), ["930123"])
    XCTAssertEqual(rig.posts.map(\.id), ["930123.r1800000000"])
    XCTAssertEqual(rig.posts.map(\.body), ["Lunch logged: 650 kcal"])
    XCTAssertTrue(rig.ended.isEmpty, "held to see when iOS would end it")
    rig.now = rig.now.addingTimeInterval(61)
    rig.fireDue()
    XCTAssertEqual(rig.ended, [UIBackgroundTaskIdentifier(rawValue: 42)])
    rig.expiration?()  // too late: changes nothing
    XCTAssertEqual(rig.ended.count, 1)
    XCTAssertEqual(completions, 1)
    let e = rig.last
    XCTAssertEqual(e["card"] as? String, "test")
    XCTAssertEqual(e["held"] as? Bool, true)
    XCTAssertEqual(e["locked"] as? Bool, true)
    XCTAssertEqual(e["bg_task"] as? Bool, true)
    XCTAssertEqual(e["run"] as? String, "answered")
    XCTAssertEqual(e["meals"] as? Int, 1)
    XCTAssertEqual(e["line"] as? String, "Lunch logged: 650 kcal")
    XCTAssertEqual(e["process_ms"] as? Int, 800)
    XCTAssertEqual((e["steps"] as? [[String: Any]])?.count, 2)
    XCTAssertNotNil(e["posted"])
    XCTAssertNotNil(e["completed"])
    XCTAssertNotNil(e["ended"])
  }

  /// iOS review, 2026-11-29: every tap's task was held for 2 minutes, so
  /// a second tap ("1 photo waiting. Tap Check photos again.") shared the
  /// first's background time, and iOS's end of it destroyed the second
  /// run's engine mid-analysis, its photo stuck for 20 to 30 minutes. A
  /// reminder's tap, a result card's, and a test tap that left photos
  /// waiting end their task as soon as the card is posted.
  func testEveryOtherTapEndsItsTaskOnceTheCardIsPosted() async {
    for (id, waiting) in [("920123", 1), ("920123", 0), ("930123", 1), ("920123.r1799999000", 0)] {
      let rig = ReminderRig()
      rig.answer = .answered(
        .init(meals: 1, waiting: waiting, stop: "done", line: "Logged 1 meal.",
              card: "Lunch logged: 650 kcal"))
      let action = MealtimeAction(rig.env)
      var completions = 0
      action.handle(response(id: id, result: id.contains(".r"))) { completions += 1 }
      await rig.settle { completions == 1 }
      XCTAssertEqual(rig.ended, [UIBackgroundTaskIdentifier(rawValue: 42)], "\(id) waiting \(waiting)")
      XCTAssertNil(rig.last["held"], id)
      XCTAssertTrue(rig.timers.allSatisfy { $0.at <= rig.now.addingTimeInterval(3) }, "no hold timer")
      XCTAssertTrue(action.going.isEmpty)
    }
  }

  /// iOS ends the task while the run goes: the run is stopped at once, a
  /// card says the check ran out of time, the handler is completed and the
  /// task ended before the expiration handler returns; the run's late
  /// answer changes nothing.
  func testExpirationMidRunStopsItCompletesOnceAndEndsTheTaskAtOnce() async {
    let rig = ReminderRig()
    rig.holdRun = true
    let action = MealtimeAction(rig.env)
    var completions = 0
    action.handle(response(id: "920124")) { completions += 1 }
    await rig.settle { rig.gate != nil }
    rig.now = rig.now.addingTimeInterval(29)
    rig.expiration?()
    XCTAssertEqual(rig.cancels, 1)
    XCTAssertEqual(completions, 1)
    XCTAssertEqual(rig.ended, [UIBackgroundTaskIdentifier(rawValue: 42)])
    XCTAssertEqual(rig.posts.map(\.body), ["The check ran out of time. Open Chopstats to check new photos."])
    await rig.settle { rig.last["late_run"] != nil }
    XCTAssertEqual(rig.last["late_run"] as? String, "cancelled")
    XCTAssertEqual(completions, 1)
    XCTAssertEqual(rig.posts.count, 1)
    XCTAssertEqual(rig.ended.count, 1)
    XCTAssertNotNil(rig.last["expired"])
  }

  /// Before the first unlock after a restart (or in an app never opened)
  /// nothing runs, as the action decides; the card says why, once, and the
  /// tap completes once iOS has the card. Nothing is written (iOS and data
  /// reviews, 2026-11-29: the spike log's write was a preferences write
  /// while they could not be read, or an app's first 'flutter.' key).
  func testARefusedStateRunsNothingWritesNothingAndSaysWhy() async {
    for refusal in [CheckNewPhotos.NativeLine.locked, .openOnce] {
      let rig = ReminderRig()
      rig.refusal = refusal
      rig.postAnswers = false
      let action = MealtimeAction(rig.env)
      var completions = 0
      action.handle(response(id: "920200")) { completions += 1 }
      for _ in 0..<5 { await Task.yield() }
      XCTAssertEqual(rig.posts.map(\.replacing), ["920200"])
      XCTAssertEqual(rig.posts.map(\.body), [refusal.rawValue])
      XCTAssertEqual(completions, 0, "completed once the card is posted")
      rig.now = rig.now.addingTimeInterval(3)
      rig.fireDue()
      XCTAssertEqual(completions, 1)
      XCTAssertTrue(rig.runs.isEmpty)
      XCTAssertEqual(rig.begun, 0)
      XCTAssertTrue(rig.saved.isEmpty, "\(refusal): nothing may be written")
    }
    // A post iOS answers completes it at once.
    let rig = ReminderRig()
    rig.refusal = .locked
    let action = MealtimeAction(rig.env)
    var completions = 0
    action.handle(response(id: "920201")) { completions += 1 }
    XCTAssertEqual(completions, 1)
    XCTAssertTrue(rig.saved.isEmpty)
  }

  /// iOS review, 2026-11-29: iOS asks for the task asynchronously and
  /// calls the expiration when it cannot grant it, maybe before
  /// beginBackgroundTask returns. The identifier it hands back is ended,
  /// once; no run starts; the card says the check ran out of time.
  func testAnExpirationBeforeTheTaskIdComesBackEndsThatIdAndRunsNothing() async {
    let rig = ReminderRig()
    rig.expireDuringBegin = true
    let action = MealtimeAction(rig.env)
    var completions = 0
    action.handle(response()) { completions += 1 }
    for _ in 0..<10 { await Task.yield() }
    XCTAssertEqual(completions, 1)
    XCTAssertEqual(rig.ended, [UIBackgroundTaskIdentifier(rawValue: 42)])
    XCTAssertTrue(rig.runs.isEmpty, "no run after the expiration")
    XCTAssertEqual(rig.posts.map(\.body), ["The check ran out of time. Open Chopstats to check new photos."])
    XCTAssertTrue(action.going.isEmpty)
  }

  /// An expiration that comes after the task was granted but before the
  /// run started: no run starts (it used to make an engine anyway).
  func testAnExpirationBeforeTheRunStartsRunsNothing() async {
    let rig = ReminderRig()
    let action = MealtimeAction(rig.env)
    var completions = 0
    action.handle(response()) { completions += 1 }
    rig.expiration?()
    for _ in 0..<10 { await Task.yield() }
    XCTAssertTrue(rig.runs.isEmpty)
    XCTAssertEqual(completions, 1)
    XCTAssertEqual(rig.ended.count, 1)
  }

  /// Data review, 2026-11-29: one main-thread turn lies between the tap's
  /// state check and the run. Chopstats on screen by then: no run, and
  /// the card says the open app checks photos itself.
  func testChopstatsOnScreenBeforeTheRunStartsRunsNothing() async {
    let rig = ReminderRig()
    let action = MealtimeAction(rig.env)
    var completions = 0
    action.handle(response()) { completions += 1 }
    rig.state = .active
    await rig.settle { completions == 1 }
    XCTAssertTrue(rig.runs.isEmpty)
    XCTAssertEqual(rig.posts.map(\.body), ["checkPhotosAppOpen"])
    XCTAssertEqual(rig.last["run"] as? String, "app_on_screen")
    XCTAssertEqual(rig.ended.count, 1)
  }

  /// Data review, 2026-11-29: an expiration while the run's own card was
  /// being posted posted "ran out of time" over "Lunch logged …".
  func testAnExpirationWhileTheRunsCardIsPostedKeepsThatCard() async {
    let rig = ReminderRig()
    rig.postAnswers = false
    let action = MealtimeAction(rig.env)
    var completions = 0
    action.handle(response()) { completions += 1 }
    await rig.settle { rig.posts.count == 1 }
    XCTAssertEqual(completions, 0)
    rig.expiration?()
    XCTAssertEqual(rig.posts.map(\.body), ["Lunch logged: 650 kcal"])
    XCTAssertEqual(completions, 1)
    XCTAssertEqual(rig.ended.count, 1)
    XCTAssertEqual(rig.last["line"] as? String, "Lunch logged: 650 kcal")
    rig.now = rig.now.addingTimeInterval(3)
    rig.fireDue()
    XCTAssertEqual(completions, 1)
    XCTAssertEqual(rig.ended.count, 1)
  }

  /// Data review, 2026-11-29: iOS's end after the run had saved a meal
  /// said only that the check ran out of time.
  func testAnExpirationAfterAMealWasSavedSaysAMealWasLogged() async {
    let rig = ReminderRig()
    rig.holdRun = true
    let action = MealtimeAction(rig.env)
    var completions = 0
    action.handle(response()) { completions += 1 }
    await rig.settle { rig.gate != nil }
    rig.step?(["event": "photo_end", "verdict": "saved", "ms": 11000])
    rig.step?(["event": "photo_end", "verdict": "skipped", "ms": 9000])
    rig.expiration?()
    XCTAssertEqual(rig.posts.map(\.body), ["text:reminderOutOfTimeAfterMeal"])
    XCTAssertEqual(completions, 1)
    XCTAssertEqual(action.cardLine(.timedOut, saved: 1), "text:reminderOutOfTimeAfterMeal")
    XCTAssertEqual(action.cardLine(.cancelled, saved: 0), action.cardLine(.timedOut))
  }

  /// iOS review, 2026-11-29: a completion handler a second plugin instance
  /// calls again is not called twice.
  func testOnceCallsThroughOnlyTheFirstTime() {
    var calls = 0
    let done = MealtimeSpike.once { calls += 1 }
    done()
    done()
    XCTAssertEqual(calls, 1)
    var options: [UNNotificationPresentationOptions] = []
    let present = MealtimeSpike.once { (o: UNNotificationPresentationOptions) in options.append(o) }
    present([.list])
    present([.banner])
    XCTAssertEqual(options, [[.list]])
  }

  /// A post iOS never answers: completed at the timeout anyway, once.
  func testACardPostThatNeverAnswersCompletesAtTheTimeout() async {
    let rig = ReminderRig()
    rig.postAnswers = false
    rig.hold = 0
    let action = MealtimeAction(rig.env)
    var completions = 0
    action.handle(response()) { completions += 1 }
    await rig.settle { rig.posts.count == 1 }
    XCTAssertEqual(completions, 0)
    rig.now = rig.now.addingTimeInterval(3)
    rig.fireDue()
    XCTAssertEqual(completions, 1)
    XCTAssertEqual(rig.ended.count, 1)
    XCTAssertEqual(rig.last["post_error"] as? String, "timeout")
  }

  /// No background task granted: the run still goes, it completes once,
  /// and no task is ended that was never begun.
  func testARefusedTaskStillRunsAndNeverEndsATask() async {
    let rig = ReminderRig()
    rig.refuseTask = true
    rig.hold = 0
    let action = MealtimeAction(rig.env)
    var completions = 0
    action.handle(response()) { completions += 1 }
    await rig.settle { completions == 1 }
    XCTAssertEqual(rig.runs.count, 1)
    XCTAssertTrue(rig.ended.isEmpty)
    XCTAssertEqual(rig.saved.first?["bg_task"] as? Bool, false)
  }

  /// A result card's identifier: the reminder's, and the tap's second; a
  /// tap on a result card keeps the reminder's part.
  func testTheResultCardHasAnIdentifierOfItsOwn() {
    let tap = Date(timeIntervalSince1970: 1_800_000_000)
    XCTAssertEqual(MealtimeSpike.resultId(for: "920123", tap: tap), "920123.r1800000000")
    XCTAssertEqual(
      MealtimeSpike.resultId(for: "920123.r1799999000", tap: tap), "920123.r1800000000")
  }

  /// Every way the runner ends has a card line.
  func testEveryRunnerEndHasACardLine() {
    let rig = ReminderRig()
    let action = MealtimeAction(rig.env)
    XCTAssertEqual(action.cardLine(.answered(.init(line: "L"))), "L")
    XCTAssertEqual(action.cardLine(.answered(.init(line: "L", card: "C"))), "C")
    XCTAssertEqual(action.cardLine(.busy), "checkPhotosBusy")
    XCTAssertEqual(action.cardLine(.notStarted), "checkPhotosNotStarted")
    XCTAssertEqual(action.cardLine(.failed), "checkPhotosError")
    XCTAssertEqual(action.cardLine(.cancelled), action.cardLine(.timedOut))
  }

  /// The log keeps one entry per tap, newest first, replaced in place.
  func testTheLogReplacesAnEntryInPlaceNewestFirst() throws {
    let suite = "MealtimeLog.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { UserDefaults().removePersistentDomain(forName: suite) }
    MealtimeSpike.save(["id": "a", "run": "x"], defaults: defaults)
    MealtimeSpike.save(["id": "b"], defaults: defaults)
    MealtimeSpike.save(["id": "a", "run": "answered", "steps": [["event": "dart_start"]]], defaults: defaults)
    let raw = try XCTUnwrap(defaults.string(forKey: MealtimeSpike.logDefaultsKey))
    let list = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [[String: Any]])
    XCTAssertEqual(list.map { $0["id"] as? String }, ["a", "b"])
    XCTAssertEqual(list.first?["run"] as? String, "answered")
    MealtimeSpike.stampRefreshLock(stamp: "s", locked: true, defaults: defaults)
    XCTAssertEqual(defaults.string(forKey: MealtimeSpike.refreshLockDefaultsKey), "s|1")
  }
}

/// The runner hands Dart the trigger and the lock state, hears its spike
/// steps, and can end the run going at once.
@MainActor
final class HeadlessScanRunnerSpikeTests: XCTestCase {
  func testAReminderRunTellsDartItsTriggerAndTheLockAndHearsItsSteps() async {
    let rig = RunnerRig()
    var env = rig.env
    env.protectedDataAvailable = { false }
    let runner = HeadlessScanRunner(env)
    var steps: [[String: Any]] = []
    let task = Task {
      await runner.request(started: rig.now, stamp: "s", trigger: "reminder") { steps.append($0) }
    }
    await rig.settle { rig.engines.count == 1 }
    XCTAssertEqual(rig.engines[0].startArguments?.args, ["s", "trigger=reminder", "locked=1"])
    XCTAssertNil(rig.engines[0].dart("spike", ["event": "dart_start"]))
    XCTAssertEqual(steps.first?["event"] as? String, "dart_start")
    var map = doneMap
    map["card"] = "Lunch logged: 650 kcal"
    rig.engines[0].dart("done", map)
    // Destroyed once the handler has returned (the rig's timer).
    await rig.settle { rig.engines[0].destroyed == 1 }
    let result = await task.value
    if case .answered(let a) = result {
      XCTAssertEqual(a.card, "Lunch logged: 650 kcal")
    } else {
      XCTFail("answered")
    }
  }

  /// iOS review, 2026-11-29: a request whose task was cancelled before
  /// the engine started (a mealtime tap's expiration came first) made an
  /// engine anyway.
  func testARequestCancelledBeforeItStartsMakesNoEngine() async {
    let rig = RunnerRig()
    let runner = HeadlessScanRunner(rig.env)
    let task = Task { await runner.request(started: rig.now, stamp: "s", trigger: "reminder") }
    task.cancel()
    let result = await task.value
    XCTAssertEqual(result, .cancelled)
    XCTAssertTrue(rig.engines.isEmpty)
    XCTAssertNil(rig.defaults.string(forKey: HeadlessScanRunner.intentRunDefaultsKey))
    XCTAssertFalse(runner.busy)
  }

  /// iOS review, 2026-11-29: a follow-up waits up to 12 s; the lock state
  /// it hands Dart is the one as its engine starts, not as it came.
  func testAFollowUpTellsDartTheLockAsItsEngineStarts() async {
    let rig = RunnerRig()
    var protected = true
    var env = rig.env
    env.protectedDataAvailable = { protected }
    let runner = HeadlessScanRunner(env)
    _ = Task { await runner.request(started: rig.now, stamp: "a", trigger: "reminder") }
    await rig.settle { rig.engines.count == 1 }
    XCTAssertEqual(rig.engines[0].startArguments?.args, ["a", "trigger=reminder", "locked=0"])
    let second = Task { await runner.request(started: rig.now, stamp: "b", trigger: "reminder") }
    await rig.settle { rig.sleeps > 0 }
    protected = false  // the phone locked while it waited
    rig.engines[0].dart("done", doneMap)
    await rig.settle { rig.engines.count == 2 }
    XCTAssertEqual(rig.engines[1].startArguments?.args, ["b", "trigger=reminder", "locked=1"])
    rig.engines[1].dart("done", doneMap)
    // Destroyed once the handler has returned (the rig's timer).
    await rig.settle { rig.engines[1].destroyed == 1 }
    if case .answered = await second.value {} else { XCTFail("the follow-up answered") }
  }

  func testCancelEndsItsOwnRunAtOnceAndNoOtherOne() async {
    let rig = RunnerRig()
    let runner = HeadlessScanRunner(rig.env)
    let task = Task { await runner.request(started: rig.now, stamp: "s", trigger: "reminder") }
    await rig.settle { rig.engines.count == 1 }
    runner.cancel(stamp: "other")
    XCTAssertEqual(rig.engines[0].destroyed, 0, "another tap's or the action's run is left alone")
    runner.cancel(stamp: "s")
    XCTAssertEqual(rig.engines[0].destroyed, 1, "destroyed before cancel returns")
    let result = await task.value
    XCTAssertEqual(result, .cancelled)
    XCTAssertFalse(runner.busy)
    runner.cancel(stamp: "s")  // nothing going: nothing happens
  }
}

/// The real reminder path in the host app, in a guard state that sends
/// nothing (Watch Camera Roll off): the real runner and Dart, with the
/// background task, the card and the log faked.
final class MealtimeActionHostedTests: XCTestCase {
  @MainActor
  func testTheRealRunAnswersTheCardLineAndLeavesAReminderEntry() async throws {
    let defaults = UserDefaults.standard
    let settings: [String: Any] = [
      "flutter.settings.watcher_enabled": false, "flutter.settings.summary_enabled": false,
    ]
    let kept = settings.keys.map { ($0, defaults.object(forKey: $0)) }
    for (key, value) in settings { defaults.set(value, forKey: key) }
    defer {
      for (key, value) in kept {
        if let value = value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
      }
    }
    let runner = HeadlessScanRunner(.live)
    var env = MealtimeAction.Environment.live
    env.appState = { .background }
    var posts: [(String, String)] = []
    var saved: [[String: Any]] = []
    var ended = 0
    env.beginBackgroundTask = { _ in UIBackgroundTaskIdentifier(rawValue: 9) }
    env.endBackgroundTask = { _ in ended += 1 }
    env.run = { started, stamp, step in
      await runner.request(started: started, stamp: stamp, trigger: "reminder", onSpike: step)
    }
    env.cancelRun = { stamp in MainActor.assumeIsolated { runner.cancel(stamp: stamp) } }
    env.post = { _, id, body, done in
      posts.append((id, body))
      done(nil)
    }
    env.save = { saved.append($0) }
    env.hold = 0
    let action = MealtimeAction(env)
    var completions = 0
    let began = Date()
    action.handle(.init(action: MealtimeSpike.actionId, requestId: "920777", resultCard: false)) {
      completions += 1
    }
    for _ in 0..<300 where completions == 0 {
      try await Task.sleep(nanoseconds: 100_000_000)
    }
    XCTAssertEqual(completions, 1)
    XCTAssertEqual(ended, 1)
    XCTAssertEqual(posts.count, 1)
    XCTAssertTrue(posts.first?.0.hasPrefix("920777.r") ?? false, posts.first?.0 ?? "")
    XCTAssertTrue(
      [
        "Watch Camera Roll is off in Chopstats, so no photo was checked.",
        "筷拍的「监控相册」已关闭，没有检查照片。",
      ].contains(posts.first?.1 ?? ""), posts.first?.1 ?? "")
    let entry = try XCTUnwrap(saved.last)
    XCTAssertEqual(entry["run"] as? String, "answered")
    XCTAssertEqual(entry["stop"] as? String, "watcher_off")
    let events = (entry["steps"] as? [[String: Any]])?.compactMap { $0["event"] as? String } ?? []
    XCTAssertEqual(events.first, "dart_start")
    XCTAssertEqual(events.last, "run_end")
    let raw = try XCTUnwrap(defaults.string(forKey: "flutter.background.runs_v1"))
    let list = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [[String: Any]])
    let newest = try XCTUnwrap(list.first)
    XCTAssertEqual(newest["trigger"] as? String, "reminder")
    XCTAssertEqual(newest["stop"] as? String, "watcher_off")
    XCTAssertNotNil(newest["locked"] as? Bool, "the lock state at the run's start")
    print("MealtimeActionHostedTests: answered in \(String(format: "%.2f", Date().timeIntervalSince(began))) s: \(posts.first?.1 ?? "")")
  }
}
