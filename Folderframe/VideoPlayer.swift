import AVFoundation
import MediaPlayer
import MobileVLCKit
import OSLog
import Observation
import UIKit

struct MediaTrack: Identifiable, Equatable {
  let id: Int32
  let name: String

  /// VLC names tracks like "Track 1 - [English]"; the menus show "English", and number names
  /// that repeat, as the system player does.
  static func displayNames(_ names: [String]) -> [String] {
    let cleaned = names.map { raw -> String in
      var name = raw.replacing(/^Track \d+(\s+-\s+)?/, with: "")
      name = name.replacing(/[\[\]]/, with: "")
      name = name.trimmingCharacters(in: CharacterSet(charactersIn: " -"))
      return name.isEmpty ? raw : name
    }
    let counts = Dictionary(cleaned.map { ($0, 1) }, uniquingKeysWith: +)
    var seen: [String: Int] = [:]
    return cleaned.map { name in
      guard counts[name, default: 0] > 1 else { return name }
      let number = seen[name, default: 0] + 1
      seen[name] = number
      return "\(name) \(number)"
    }
  }
}

/// Owns the VLC player, the audio session and the system Now Playing controls.
@MainActor @Observable
final class VideoPlayer {
  enum Phase: Equatable {
    case idle
    case downloading
    case opening
    case playing
    case paused
    /// Only a failure that can pass on its own, such as a lost connection, offers a retry.
    case failed(String, canRetry: Bool = false)
  }

  private(set) var current: Video?
  private(set) var phase = Phase.idle
  private(set) var time: Double = 0
  private(set) var duration: Double = 0
  private(set) var audioTracks: [MediaTrack] = []
  private(set) var subtitleTracks: [MediaTrack] = []
  private(set) var audioTrack: Int32 = -1
  private(set) var subtitleTrack: Int32 = -1
  private(set) var rate: Float = 1
  /// Resolved once per video, so the player view never searches the library while drawing.
  private(set) var nextEpisode: Video?

  @ObservationIgnored private let vlc = VLCMediaPlayer()
  @ObservationIgnored private let bridge = DelegateBridge()
  @ObservationIgnored private weak var library: VideoLibrary?
  @ObservationIgnored private weak var progress: WatchProgress?
  @ObservationIgnored private weak var thumbnails: Thumbnails?
  @ObservationIgnored private var nowPlayingArtwork: MPMediaItemArtwork?
  @ObservationIgnored private var artworkTask: Task<Void, Never>?
  @ObservationIgnored private var scopedRoot: URL?
  @ObservationIgnored private var openToken = UUID()
  @ObservationIgnored private var lastSaved: Double = 0
  @ObservationIgnored private var pendingSubtitles: [URL] = []
  /// VLC reports an unreadable file as ended rather than failed; a video that never advanced
  /// did not finish.
  @ObservationIgnored private var advanced = false
  @ObservationIgnored private let log = Logger(subsystem: Logger.subsystem, category: "Player")

  var isPlaying: Bool { phase == .playing }
  var isPresented: Bool { current != nil }

  init(thumbnails: Thumbnails? = nil) {
    self.thumbnails = thumbnails
    vlc.delegate = bridge
    bridge.owner = self
    configureRemoteCommands()
    observeAudioSession()
  }

  /// The view VLC draws into; the player view hands it over when it appears.
  func attach(_ view: UIView) { vlc.drawable = view }

  func play(_ video: Video, library: VideoLibrary, progress: WatchProgress) {
    log.info("Playing \(video.relativePath, privacy: .public)")
    self.library = library
    self.progress = progress
    saveProgress()
    vlc.stop()
    releaseAccess()
    let token = UUID()
    openToken = token
    current = video
    nextEpisode = library.nextEpisode(after: video)
    time = progress.resumePosition(for: video) ?? 0
    duration = progress.entry(for: video)?.duration ?? 0
    audioTracks = []
    subtitleTracks = []
    guard let access = library.access(for: video) else {
      setPhase(
        .failed(
          String(localized: "This video's folder is unavailable. Reconnect it in Folders.")))
      return
    }
    loadNowPlayingArtwork(for: video, token: token)
    scopedRoot = access.root.startAccessingSecurityScopedResource() ? access.root : nil
    pendingSubtitles = library.subtitleURLs(for: video)
    setPhase(.downloading)
    Task {
      do {
        try await Self.ensureLocal(access.file)
      } catch {
        guard openToken == token else { return }
        log.error(
          "Downloading \(access.file.path, privacy: .public) failed: \(error, privacy: .public)")
        setPhase(
          .failed(
            String(
              localized: "The video could not be downloaded. Check your connection and try again."),
            canRetry: true))
        return
      }
      guard openToken == token else { return }
      start(access.file, from: time)
    }
  }

  private func start(_ url: URL, from position: Double) {
    do {
      try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
      try AVAudioSession.sharedInstance().setActive(true)
    } catch {
      log.warning("Activating the audio session failed: \(error, privacy: .public)")
    }
    let media = VLCMedia(url: url)
    if position > 0 { media.addOption(":start-time=\(position)") }
    // The library supplies sidecar subtitles itself; VLC's own detection would list them twice.
    media.addOption(":no-sub-autodetect-file")
    vlc.media = media
    vlc.rate = rate
    advanced = false
    lastSaved = position
    setPhase(.opening)
    vlc.play()
  }

  /// A file in iCloud that is not on the device yet downloads through a coordinated read, which
  /// returns once the whole file is local; VLC then reads it in place.
  nonisolated private static func ensureLocal(_ url: URL) async throws {
    try await Task.detached(priority: .userInitiated) {
      let values = try url.resourceValues(forKeys: [
        .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
      ])
      guard values.isCloudPlaceholder else {
        // A provider that went away fails here; VLC would call the file unplayable instead.
        _ = try url.checkResourceIsReachable()
        return
      }
      var coordinationError: NSError?
      NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) {
        _ in
      }
      if let coordinationError { throw coordinationError }
    }.value
  }

  // MARK: - Controls

  func togglePlayback() {
    switch phase {
    case .playing: pause()
    case .paused: resume()
    default: break
    }
  }

  func pause() {
    guard vlc.canPause else { return }
    vlc.pause()
    saveProgress()
  }

  func resume() {
    guard current != nil, phase == .paused else { return }
    vlc.play()
  }

  func seek(to seconds: Double) {
    guard duration > 0, phase == .playing || phase == .paused else { return }
    let clamped = min(max(seconds, 0), duration)
    vlc.time = VLCTime(int: Int32(clamped * 1000))
    time = clamped
    updateNowPlaying()
  }

  func skip(_ seconds: Double) { seek(to: time + seconds) }

  func setRate(_ new: Float) {
    vlc.rate = new
    rate = new
    updateNowPlaying()
  }

  func selectAudioTrack(_ id: Int32) {
    vlc.currentAudioTrackIndex = id
    audioTrack = id
  }

  func selectSubtitleTrack(_ id: Int32) {
    vlc.currentVideoSubTitleIndex = id
    subtitleTrack = id
  }

  func playNext() {
    guard let next = nextEpisode, let library, let progress else { return }
    if let current { progress.setWatched(current, true) }
    play(next, library: library, progress: progress)
  }

  func close() {
    log.info("Closing \(self.current?.relativePath ?? "", privacy: .public)")
    saveProgress()
    openToken = UUID()
    artworkTask?.cancel()
    artworkTask = nil
    nowPlayingArtwork = nil
    vlc.stop()
    vlc.media = nil
    releaseAccess()
    current = nil
    nextEpisode = nil
    phase = .idle
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    do {
      try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    } catch {
      log.warning("Deactivating the audio session failed: \(error, privacy: .public)")
    }
  }

  func retry() {
    guard let current, let library, let progress else { return }
    play(current, library: library, progress: progress)
  }

  private func releaseAccess() {
    scopedRoot?.stopAccessingSecurityScopedResource()
    scopedRoot = nil
  }

  private func saveProgress() {
    guard let current, let progress, duration > 0, time > 0 else { return }
    progress.record(current, position: time, duration: duration)
    lastSaved = time
  }

  // MARK: - Audio session

  /// VLC keeps playing through the speaker when headphones disconnect, and a call can silence it
  /// without a state change; iOS expects a player to pause for both.
  private func observeAudioSession() {
    for name in [AVAudioSession.routeChangeNotification, AVAudioSession.interruptionNotification] {
      NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
        [weak self] notification in
        guard Self.interruptsPlayback(notification) else { return }
        MainActor.assumeIsolated {
          guard let self, self.isPlaying else { return }
          self.pause()
        }
      }
    }
  }

  nonisolated static func interruptsPlayback(_ notification: Notification) -> Bool {
    func value(_ key: String) -> UInt? { notification.userInfo?[key] as? UInt }
    switch notification.name {
    case AVAudioSession.routeChangeNotification:
      return value(AVAudioSessionRouteChangeReasonKey)
        == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
    case AVAudioSession.interruptionNotification:
      return value(AVAudioSessionInterruptionTypeKey)
        == AVAudioSession.InterruptionType.began.rawValue
    default:
      return false
    }
  }

  // MARK: - VLC events

  /// VLC reports buffering many times a second; only a real change reaches the view and the Now
  /// Playing center, so the main thread stays free.
  private func setPhase(_ new: Phase) {
    guard new != phase else { return }
    phase = new
    updateNowPlaying()
  }

  fileprivate func stateChanged() {
    switch vlc.state {
    case .playing:
      refreshDuration()
      setPhase(.playing)
      refreshTracks()
    case .paused:
      setPhase(.paused)
    case .opening, .buffering:
      if phase != .playing && phase != .paused { setPhase(.opening) }
    case .esAdded:
      refreshTracks()
    case .ended:
      finished()
    case .error:
      log.error("VLC failed to play \(self.current?.relativePath ?? "", privacy: .public)")
      setPhase(.failed(Self.unplayable))
    case .stopped:
      break
    @unknown default:
      break
    }
  }

  fileprivate func timeChanged() {
    time = Double(vlc.time.intValue) / 1000
    if time > 0 { advanced = true }
    syncSelectedTracks()
    refreshDuration()
    if phase == .opening { setPhase(.playing) }
    // Saving every half minute keeps the position if the app is closed from the switcher.
    if abs(time - lastSaved) >= 30 { saveProgress() }
  }

  /// VLC learns the length while opening; reading it on both state and time events shows the
  /// timeline as soon as it is known, not only after the first time tick.
  private func refreshDuration() {
    if let length = vlc.media?.length.value?.doubleValue, length > 0, length / 1000 != duration {
      duration = length / 1000
    }
  }

  private func finished() {
    guard advanced else {
      log.error(
        "VLC ended \(self.current?.relativePath ?? "", privacy: .public) without playing it")
      setPhase(.failed(Self.unplayable))
      return
    }
    log.info("Finished \(self.current?.relativePath ?? "", privacy: .public)")
    ReviewPrompt.recordCompletedVideo()
    if nextEpisode != nil {
      playNext()
    } else {
      if let current { progress?.setWatched(current, true) }
      close()
    }
  }

  private func refreshTracks() {
    if !pendingSubtitles.isEmpty {
      // The first sidecar file shows at once, as VLC's own detection used to select it.
      for (index, url) in pendingSubtitles.enumerated() {
        vlc.addPlaybackSlave(url, type: .subtitle, enforce: index == 0)
      }
      pendingSubtitles = []
    }
    let audio = Self.tracks(names: vlc.audioTrackNames, ids: vlc.audioTrackIndexes)
    let subtitles = Self.tracks(names: vlc.videoSubTitlesNames, ids: vlc.videoSubTitlesIndexes)
    if audio != audioTracks { audioTracks = audio }
    if subtitles != subtitleTracks { subtitleTracks = subtitles }
    syncSelectedTracks()
  }

  /// VLC selects an enforced subtitle file after announcing it, with no event of its own, so time
  /// ticks also pick up the selection.
  private func syncSelectedTracks() {
    if vlc.currentAudioTrackIndex != audioTrack { audioTrack = vlc.currentAudioTrackIndex }
    if vlc.currentVideoSubTitleIndex != subtitleTrack {
      subtitleTrack = vlc.currentVideoSubTitleIndex
    }
  }

  private static var unplayable: String { String(localized: "This video could not be played.") }

  private static func tracks(names: [Any], ids: [Any]) -> [MediaTrack] {
    let raw: [MediaTrack] = zip(names, ids).compactMap { name, id in
      guard let name = name as? String, let id = (id as? NSNumber)?.int32Value else { return nil }
      // VLC lists "Disable" as track -1; the menus offer their own Off choice.
      return id < 0 ? nil : MediaTrack(id: id, name: name)
    }
    return zip(raw, MediaTrack.displayNames(raw.map(\.name))).map {
      MediaTrack(id: $0.id, name: $1)
    }
  }

  // MARK: - Now Playing

  private func loadNowPlayingArtwork(for video: Video, token: UUID) {
    artworkTask?.cancel()
    nowPlayingArtwork = nil
    guard let thumbnails else { return }
    artworkTask = Task { [weak self] in
      guard let image = await thumbnails.cachedImage(for: video), let self, self.openToken == token
      else { return }
      self.nowPlayingArtwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
      self.updateNowPlaying()
    }
  }

  private func updateNowPlaying() {
    guard let current else { return }
    var info: [String: Any] = [
      MPMediaItemPropertyTitle: current.playerTitle,
      MPMediaItemPropertyPlaybackDuration: duration,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
      MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0.0,
      MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
    ]
    if let nowPlayingArtwork {
      info[MPMediaItemPropertyArtwork] = nowPlayingArtwork
    }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = info
  }

  private func configureRemoteCommands() {
    let center = MPRemoteCommandCenter.shared()
    center.playCommand.addTarget { [weak self] _ in
      self?.resume()
      return .success
    }
    center.pauseCommand.addTarget { [weak self] _ in
      self?.pause()
      return .success
    }
    center.togglePlayPauseCommand.addTarget { [weak self] _ in
      self?.togglePlayback()
      return .success
    }
    center.skipForwardCommand.preferredIntervals = [10]
    center.skipForwardCommand.addTarget { [weak self] _ in
      self?.skip(10)
      return .success
    }
    center.skipBackwardCommand.preferredIntervals = [10]
    center.skipBackwardCommand.addTarget { [weak self] _ in
      self?.skip(-10)
      return .success
    }
    center.changePlaybackPositionCommand.addTarget { [weak self] event in
      guard let event = event as? MPChangePlaybackPositionCommandEvent else {
        return .commandFailed
      }
      self?.seek(to: event.positionTime)
      return .success
    }
  }
}

/// Keeps the Objective-C delegate protocol off the model and delivers its events on the main
/// actor whichever thread VLC reports them on.
private final class DelegateBridge: NSObject, VLCMediaPlayerDelegate, @unchecked Sendable {
  weak var owner: VideoPlayer?

  func mediaPlayerStateChanged(_ aNotification: Notification) {
    onMain { $0.stateChanged() }
  }

  func mediaPlayerTimeChanged(_ aNotification: Notification) {
    onMain { $0.timeChanged() }
  }

  private func onMain(_ action: @escaping @MainActor (VideoPlayer) -> Void) {
    if Thread.isMainThread {
      MainActor.assumeIsolated { owner.map(action) }
    } else {
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated { self?.owner.map(action) }
      }
    }
  }
}
