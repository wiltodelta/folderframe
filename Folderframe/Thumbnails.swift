import MobileVLCKit
import OSLog
import Observation
import UIKit

/// Preview frames for library rows, taken by VLC from files already on the device and cached
/// on disk. An iCloud placeholder gets no preview, so browsing never starts a download.
@MainActor
final class Thumbnails: Observable {
  /// Decoded frames of recent rows; the disk cache refills it.
  private let memory = NSCache<NSURL, UIImage>()
  /// Files VLC found no frame in, not tried again until the next launch.
  private var unreadable = Set<URL>()
  /// The last queued request: one file at a time keeps the device cool.
  private var last: Task<UIImage?, Never>?
  private let log = Logger(subsystem: Logger.subsystem, category: "Thumbnails")
  private let library: VideoLibrary

  init(library: VideoLibrary) {
    self.library = library
    memory.countLimit = 200
  }

  /// The cached preview, or a new one once earlier requests finish. Cancelling, as a row
  /// scrolling away does, drops a request that has not started.
  func image(for video: Video) async -> UIImage? {
    let url = Storage.thumbnail(for: video)
    if unreadable.contains(url) { return nil }
    if let image = memory.object(forKey: url as NSURL) { return image }
    if let image = await Self.load(url) {
      memory.setObject(image, forKey: url as NSURL)
      return image
    }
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

  private func make(_ video: Video, savedTo url: URL) async -> UIImage? {
    // Another row may have asked for the same video first.
    if let image = memory.object(forKey: url as NSURL) { return image }
    guard !unreadable.contains(url), let access = library.access(for: video) else { return nil }
    let scoped = access.root.startAccessingSecurityScopedResource()
    defer { if scoped { access.root.stopAccessingSecurityScopedResource() } }
    guard await Self.isLocal(access.file) else { return nil }
    guard let image = await Self.frame(of: access.file) else {
      log.info("No preview for \(video.relativePath, privacy: .public)")
      unreadable.insert(url)
      return nil
    }
    memory.setObject(image, forKey: url as NSURL)
    do { try await Self.save(image, to: url) } catch {
      log.warning("Caching a preview failed: \(error, privacy: .public)")
    }
    // The folder may have been disconnected meanwhile, which removes its previews.
    if library.access(for: video) == nil { try? FileManager.default.removeItem(at: url) }
    return image
  }

  // Nonisolated, so file access, decoding and encoding stay off the main thread while scrolling.

  nonisolated private static func load(_ url: URL) async -> UIImage? {
    UIImage(contentsOfFile: url.path)?.preparingForDisplay()
  }

  nonisolated private static func save(_ image: UIImage, to url: URL) async throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try image.jpegData(compressionQuality: 0.8)?.write(to: url, options: .atomic)
  }

  nonisolated private static func isLocal(_ url: URL) async -> Bool {
    let values = try? url.resourceValues(forKeys: [
      .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
    ])
    return values?.isCloudPlaceholder == false
  }

  private static func frame(of url: URL) async -> UIImage? {
    await withCheckedContinuation { continuation in
      FrameRequest(continuation: continuation).start(url)
    }
  }
}

/// Bridges VLC's delegate to one continuation. VLC reports a file it cannot read as timed out.
private final class FrameRequest: NSObject, VLCMediaThumbnailerDelegate {
  private var continuation: CheckedContinuation<UIImage?, Never>?
  private var thumbnailer: VLCMediaThumbnailer?
  /// VLC holds its delegate weakly, so the request keeps itself until the answer.
  private var keepAlive: FrameRequest?

  init(continuation: CheckedContinuation<UIImage?, Never>) {
    self.continuation = continuation
  }

  func start(_ url: URL) {
    let media = VLCMedia(url: url)
    media.addOption(":no-audio")
    let thumbnailer = VLCMediaThumbnailer(media: media, andDelegate: self)
    // 16:9, at least three times the row's size.
    thumbnailer.thumbnailWidth = 320
    thumbnailer.thumbnailHeight = 180
    thumbnailer.snapshotPosition = 0.2
    self.thumbnailer = thumbnailer
    keepAlive = self
    thumbnailer.fetchThumbnail()
  }

  /// Called on the main queue only, so the first answer wins.
  private func finish(_ image: UIImage?) {
    continuation?.resume(returning: image)
    continuation = nil
    thumbnailer = nil
    keepAlive = nil
  }

  func mediaThumbnailerDidTimeOut(_ mediaThumbnailer: VLCMediaThumbnailer) {
    DispatchQueue.main.async { self.finish(nil) }
  }

  func mediaThumbnailer(_ mediaThumbnailer: VLCMediaThumbnailer, didFinishThumbnail: CGImage) {
    let image = UIImage(cgImage: didFinishThumbnail)
    DispatchQueue.main.async { self.finish(image) }
  }
}
