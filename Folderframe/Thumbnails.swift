import MobileVLCKit
import OSLog
import Observation
import UIKit

/// Preview frames for library rows, taken by VLC from files already on the device and cached
/// on disk. An iCloud placeholder gets no preview, so browsing never starts a download.
@MainActor
final class Thumbnails: Observable {
  /// Decoded frames of recent rows; the disk cache refills it.
  private let memory = NSCache<NSString, UIImage>()
  /// Files VLC found no frame in, not tried again until the next launch.
  private var unreadable = Set<URL>()
  /// Remote images the server refused or that do not decode, not retried until the next launch.
  /// A lost connection is not among them: the image is asked for again when it is next shown.
  private var failedStills = Set<String>()
  /// Deduplicates concurrent downloads for the same episode still URL.
  private var inFlightStills: [String: Task<UIImage?, Never>] = [:]
  /// The last queued request: one file at a time keeps the device cool.
  private var last: Task<UIImage?, Never>?
  private let log = Logger(subsystem: Logger.subsystem, category: "Thumbnails")
  private let library: VideoLibrary
  private let download: @Sendable (URL) async throws -> Data

  init(
    library: VideoLibrary,
    download: @escaping @Sendable (URL) async throws -> Data = { url in
      let (data, response) = try await URLSession.shared.data(for: Storage.httpRequest(for: url))
      guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
        throw URLError(.badServerResponse)
      }
      return data
    }
  ) {
    self.library = library
    self.download = download
    memory.countLimit = 200
  }

  /// Resolves the video's remote still/backdrop, then a cached or newly probed local VLC frame.
  /// Cancelling drops a queued VLC request.
  func image(for video: Video) async -> UIImage? {
    if let cached = await cachedImage(for: video) { return cached }
    let url = Storage.thumbnail(for: video)
    if unreadable.contains(url) { return nil }
    let previous = last
    let request = Task { () -> UIImage? in
      _ = await previous?.value
      if Task.isCancelled { return nil }
      return await make(video, savedTo: url)
    }
    last = request
    return await withTaskCancellationHandler {
      await request.value
    } onCancel: {
      request.cancel()
    }
  }

  /// Non-probing artwork lookup for Now Playing: uses remote artwork or an already-cached local
  /// preview without spawning a competing VLC frame probe while playback is opening the file.
  func cachedImage(for video: Video) async -> UIImage? {
    if let stillURL = video.catalogStillURL, let image = await image(forURL: stillURL) {
      return image
    }
    let url = Storage.thumbnail(for: video)
    if unreadable.contains(url) { return nil }
    let key = url.path as NSString
    if let image = memory.object(forKey: key) { return image }
    if let image = await Self.load(url) {
      memory.setObject(image, forKey: key)
      return image
    }
    return nil
  }

  private func make(_ video: Video, savedTo url: URL) async -> UIImage? {
    // Another row may have asked for the same video first.
    let key = url.path as NSString
    if let image = memory.object(forKey: key) { return image }
    guard !unreadable.contains(url), let access = library.access(for: video) else { return nil }
    let scoped = access.root.startAccessingSecurityScopedResource()
    defer { if scoped { access.root.stopAccessingSecurityScopedResource() } }
    guard await Storage.isLocal(access.file) else { return nil }
    guard let image = await Self.frame(of: access.file) else {
      log.info("No preview for \(video.relativePath, privacy: .public)")
      unreadable.insert(url)
      return nil
    }
    memory.setObject(image, forKey: key)
    do { try await Self.save(image, to: url) } catch {
      log.warning("Caching a preview failed: \(error, privacy: .public)")
    }
    // The folder may have been disconnected meanwhile, which removes its previews.
    if library.access(for: video) == nil { try? FileManager.default.removeItem(at: url) }
    return image
  }

  /// Downloads and caches a remote artwork image (show backdrop/poster or episode still).
  func image(forURL urlString: String) async -> UIImage? {
    guard !failedStills.contains(urlString), let remoteURL = URL(string: urlString) else {
      return nil
    }
    let key = urlString as NSString
    if let image = memory.object(forKey: key) { return image }
    let cacheURL = Storage.stillThumbnail(for: urlString)
    if let image = await Self.load(cacheURL) {
      memory.setObject(image, forKey: key)
      return image
    }
    if let existing = inFlightStills[urlString] {
      return await existing.value
    }
    let task = Task<UIImage?, Never> { [weak self] in
      guard let self else { return nil }
      defer { self.inFlightStills[urlString] = nil }
      do {
        let data = try await self.download(remoteURL)
        if Task.isCancelled { return nil }
        guard let image = await Self.decode(data) else {
          self.failedStills.insert(urlString)
          return nil
        }
        self.memory.setObject(image, forKey: key)
        do { try await Self.saveData(data, to: cacheURL) } catch {
          self.log.warning("Caching an episode still failed: \(error, privacy: .public)")
        }
        return image
      } catch is CancellationError {
        return nil
      } catch {
        self.log.warning(
          "Downloading episode still \(urlString, privacy: .public) failed: \(error, privacy: .public)"
        )
        if (error as? URLError)?.code == .badServerResponse { self.failedStills.insert(urlString) }
        return nil
      }
    }
    inFlightStills[urlString] = task
    return await task.value
  }

  // Nonisolated, so file access, decoding and encoding stay off the main thread while scrolling.

  nonisolated private static func load(_ url: URL) async -> UIImage? {
    UIImage(contentsOfFile: url.path)?.preparingForDisplay()
  }

  nonisolated private static func decode(_ data: Data) async -> UIImage? {
    UIImage(data: data)?.preparingForDisplay()
  }

  nonisolated private static func saveData(_ data: Data, to url: URL) async throws {
    try Storage.writeAtomically(data, to: url)
  }

  nonisolated private static func save(_ image: UIImage, to url: URL) async throws {
    guard let data = image.jpegData(compressionQuality: 0.8) else { return }
    try await saveData(data, to: url)
  }

  /// Positions probed in order; later ones run only when an earlier frame is dark or flat.
  private static let snapshotPositions: [Float] = [0.2, 0.35, 0.5, 0.12]
  nonisolated private static let grayColorSpace = CGColorSpaceCreateDeviceGray()

  private static func frame(of url: URL) async -> UIImage? {
    var best: (image: UIImage, score: Double)?
    for position in snapshotPositions {
      if Task.isCancelled { return nil }
      guard let cgImage = await snapshot(of: url, at: position) else {
        // A timeout on the first probe means VLC cannot read the file; do not repeat it.
        if best == nil && position == snapshotPositions.first { return nil }
        continue
      }
      let metrics = await evaluateMetrics(of: cgImage)
      let image = UIImage(cgImage: cgImage)
      if !metrics.isBlank { return image }
      if best == nil || metrics.score > best!.score {
        best = (image, metrics.score)
      }
    }
    return best?.image
  }

  private static func snapshot(of url: URL, at position: Float) async -> CGImage? {
    await withCheckedContinuation { continuation in
      FrameRequest(continuation: continuation).start(url, at: position)
    }
  }

  nonisolated private static func evaluateMetrics(of cgImage: CGImage) async -> FrameMetrics {
    frameMetrics(of: cgImage)
  }

  /// Evaluates luma statistics on a small grayscale sample of the middle frame (skipping
  /// letterbox bars) so fades to black and solid cards can be skipped.
  nonisolated static func frameMetrics(of cgImage: CGImage) -> FrameMetrics {
    let width = 32
    let height = 18
    var pixels = [UInt8](repeating: 0, count: width * height)
    guard
      let context = CGContext(
        data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
        space: grayColorSpace, bitmapInfo: CGImageAlphaInfo.none.rawValue)
    else {
      return FrameMetrics(mean: 128, stddev: 64, litFraction: 1)
    }
    context.interpolationQuality = .low
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

    let topRow = 2
    let bottomRow = height - 2
    let start = topRow * width
    let end = bottomRow * width
    let count = Double(end - start)
    var sum = 0.0
    var sumSquares = 0.0
    var lit = 0
    for index in start..<end {
      let value = Double(pixels[index])
      sum += value
      sumSquares += value * value
      if pixels[index] >= 24 { lit += 1 }
    }
    let mean = sum / count
    let variance = max(0, sumSquares / count - mean * mean)
    return FrameMetrics(mean: mean, stddev: sqrt(variance), litFraction: Double(lit) / count)
  }
}

struct FrameMetrics: Equatable {
  let mean: Double
  let stddev: Double
  /// Fraction of sampled pixels in the center frame above near-black (luma >= 24).
  let litFraction: Double

  /// True when the frame is mostly black (even with small text) or a flat single-color card.
  var isBlank: Bool {
    litFraction < 0.12 || stddev < 8 || (mean < 18 && stddev < 14)
  }

  /// Ranks fallback frames when every probed position is dark or flat.
  var score: Double {
    litFraction * 100 + stddev + min(mean, 255 - mean) * 0.2
  }
}

/// Bridges VLC's delegate to one continuation. VLC reports a file it cannot read as timed out.
private final class FrameRequest: NSObject, VLCMediaThumbnailerDelegate {
  private var continuation: CheckedContinuation<CGImage?, Never>?
  private var thumbnailer: VLCMediaThumbnailer?
  /// VLC holds its delegate weakly, so the request keeps itself until the answer.
  private var keepAlive: FrameRequest?

  init(continuation: CheckedContinuation<CGImage?, Never>) {
    self.continuation = continuation
  }

  func start(_ url: URL, at position: Float) {
    let media = VLCMedia(url: url)
    media.addOption(":no-audio")
    let thumbnailer = VLCMediaThumbnailer(media: media, andDelegate: self)
    // 16:9, at least three times the row's size.
    thumbnailer.thumbnailWidth = 320
    thumbnailer.thumbnailHeight = 180
    thumbnailer.snapshotPosition = position
    self.thumbnailer = thumbnailer
    keepAlive = self
    thumbnailer.fetchThumbnail()
  }

  /// Called on the main queue only, so the first answer wins.
  private func finish(_ image: CGImage?) {
    continuation?.resume(returning: image)
    continuation = nil
    thumbnailer = nil
    keepAlive = nil
  }

  func mediaThumbnailerDidTimeOut(_ mediaThumbnailer: VLCMediaThumbnailer) {
    DispatchQueue.main.async { self.finish(nil) }
  }

  func mediaThumbnailer(_ mediaThumbnailer: VLCMediaThumbnailer, didFinishThumbnail: CGImage) {
    DispatchQueue.main.async { self.finish(didFinishThumbnail) }
  }
}
