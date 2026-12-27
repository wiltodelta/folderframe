import AVKit
import SwiftUI

/// The UIView VLC renders into.
private struct VideoSurface: UIViewRepresentable {
  let player: VideoPlayer

  func makeUIView(context: Context) -> UIView {
    let view = UIView()
    view.backgroundColor = .black
    view.isUserInteractionEnabled = false
    player.attach(view)
    return view
  }

  func updateUIView(_ uiView: UIView, context: Context) {}
}

/// The system AirPlay button, which also lists Bluetooth and other audio outputs.
private struct RoutePicker: UIViewRepresentable {
  func makeUIView(context: Context) -> AVRoutePickerView {
    let view = AVRoutePickerView()
    view.tintColor = .white
    view.prioritizesVideoDevices = false
    return view
  }

  func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

extension View {
  /// Playback controls and the timeline keep their direction in right-to-left languages, as the
  /// system player's do.
  fileprivate func mediaDirection() -> some View {
    environment(\.layoutDirection, .leftToRight)
  }
}

struct PlayerView: View {
  let player: VideoPlayer
  @State private var controlsVisible = true
  @State private var hideTask: Task<Void, Never>?
  /// The direction of a double-tap skip, shown briefly while the controls are hidden.
  @State private var skipFeedback: Double?
  @Environment(\.verticalSizeClass) private var verticalSize
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

  var body: some View {
    ZStack {
      Color.black.ignoresSafeArea()
      VideoSurface(player: player).ignoresSafeArea()
        .accessibilityHidden(true)
      tapZones
      dimming
      status
      skipIndicator
      // Hidden rather than removed: removing a button closes the menu opened from it. Switch and
      // Voice Control keep reaching the buttons meanwhile.
      controls
        .opacity(controlsVisible ? 1 : 0)
        .allowsHitTesting(controlsVisible)
    }
    // Swiping down closes the player, as it does the system one; Close stays for VoiceOver.
    .gesture(
      DragGesture(minimumDistance: 40).onEnded { drag in
        if drag.translation.height > 120,
          abs(drag.translation.width) < drag.translation.height
        {
          player.close()
        }
      }
    )
    .accessibilityAction(.escape) { player.close() }
    .statusBarHidden(!controlsVisible)
    .persistentSystemOverlays(controlsVisible ? .automatic : .hidden)
    .preferredColorScheme(.dark)
    .onAppear { scheduleHide() }
    .onChange(of: voiceOver) { setControls(true) }
    .onChange(of: player.phase) {
      // A pause from outside, a failure or a download must not leave a screen without Close.
      if player.phase == .playing || player.phase == .opening {
        scheduleHide()
      } else {
        setControls(true)
      }
    }
    .task(id: skipFeedback) {
      guard skipFeedback != nil else { return }
      do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
      withAnimation(.easeOut(duration: 0.2)) { skipFeedback = nil }
    }
  }

  /// A tap shows or hides the controls; a double tap on either half skips 10 seconds.
  private var tapZones: some View {
    HStack(spacing: 0) {
      tapZone(skipping: -10)
      tapZone(skipping: 10)
    }
    .ignoresSafeArea()
    .accessibilityHidden(true)
    .mediaDirection()
  }

  @ViewBuilder
  private var skipIndicator: some View {
    if let skipFeedback {
      Image(systemName: skipFeedback < 0 ? "gobackward.10" : "goforward.10")
        .font(.system(size: 36)).foregroundStyle(.white)
        .frame(width: 80, height: 80).background(.black.opacity(0.5), in: .circle)
        .frame(maxWidth: .infinity, alignment: skipFeedback < 0 ? .leading : .trailing)
        .padding(.horizontal, 40)
        .allowsHitTesting(false).accessibilityHidden(true)
        .mediaDirection()
        .transition(.opacity)
    }
  }

  private func tapZone(skipping seconds: Double) -> some View {
    Color.clear.contentShape(Rectangle())
      .onTapGesture(count: 2) {
        player.skip(seconds)
        if !controlsVisible { skipFeedback = seconds }
        scheduleHide()
      }
      .onTapGesture { setControls(voiceOver || !controlsVisible) }
  }

  @ViewBuilder
  private var status: some View {
    switch player.phase {
    case .downloading:
      VStack(spacing: 12) {
        ProgressView().controlSize(.large)
        Text("Downloading from iCloud…").font(.headline)
      }
      .foregroundStyle(.white)
    case .opening:
      ProgressView().controlSize(.large).tint(.white)
    default:
      EmptyView()
    }
  }

  private func failure(_ message: String, canRetry: Bool) -> some View {
    ContentUnavailableView {
      Label("Can't play this video", systemImage: "exclamationmark.triangle")
    } description: {
      Text(message)
    } actions: {
      if canRetry {
        Button("Try Again") { player.retry() }.framePrimaryButton()
      }
    }
  }

  /// Dimmed throughout, so the white buttons in the middle stand out on a bright picture.
  private var dimming: some View {
    LinearGradient(
      colors: [0.7, 0.4, 0.4, 0.7].map { .black.opacity($0) }, startPoint: .top, endPoint: .bottom
    )
    .ignoresSafeArea()
    .opacity(controlsVisible ? 1 : 0)
    .allowsHitTesting(false)
  }

  private var controls: some View {
    VStack(spacing: 0) {
      topBar
      if separateTitle {
        videoTitle
      }
      Spacer()
      switch player.phase {
      case .playing, .paused:
        transport
      case .failed(let message, let canRetry):
        // Between the bars, scrolling when large text leaves no room.
        ViewThatFits(in: .vertical) {
          failure(message, canRetry: canRetry)
          ScrollView { failure(message, canRetry: canRetry) }
        }
      default:
        // While opening or downloading, the status holds the center alone.
        EmptyView()
      }
      Spacer()
      bottomBar
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .foregroundStyle(.white)
  }

  /// In portrait the buttons leave the title a sliver, so it takes the full width below them.
  private var separateTitle: Bool { verticalSize == .regular }

  private var videoTitle: some View {
    Text(player.current?.playerTitle ?? "")
      .font(.headline).lineLimit(2).minimumScaleFactor(0.8)
      .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var topBar: some View {
    HStack(spacing: 12) {
      Button {
        player.close()
      } label: {
        Image(systemName: "xmark").frame(width: 44, height: 44)
      }
      .accessibilityLabel("Close")
      .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
      if separateTitle {
        Spacer()
      } else {
        videoTitle
      }
      Group {
        if !player.subtitleTracks.isEmpty {
          Menu {
            Picker(
              "Subtitles",
              selection: Binding(get: { player.subtitleTrack }, set: player.selectSubtitleTrack)
            ) {
              Text("Off").tag(Int32(-1))
              ForEach(player.subtitleTracks) { Text($0.name).tag($0.id) }
            }
          } label: {
            Image(
              systemName: player.subtitleTrack >= 0 ? "captions.bubble.fill" : "captions.bubble"
            )
            .frame(width: 44, height: 44)
          }
          .accessibilityLabel("Subtitles")
          .accessibilityValue(
            Text(
              player.subtitleTracks.first { $0.id == player.subtitleTrack }?.name
                ?? String(localized: "Off"))
          )
        }
        RoutePicker().frame(width: 44, height: 44)
        Menu {
          Picker(selection: Binding(get: { player.rate }, set: player.setRate)) {
            ForEach(Self.rates, id: \.self) { rate in
              Text(verbatim: rate.formatted(.number.precision(.fractionLength(0...2))) + "×")
                .tag(rate)
            }
          } label: {
            Label("Playback Speed", systemImage: "gauge.with.dots.needle.67percent")
          }
          .pickerStyle(.menu)
          // A single audio track leaves nothing to choose.
          if player.audioTracks.count > 1 {
            Picker(
              selection: Binding(get: { player.audioTrack }, set: player.selectAudioTrack)
            ) {
              ForEach(player.audioTracks) { Text($0.name).tag($0.id) }
            } label: {
              Label("Audio", systemImage: "speaker.wave.2")
            }
            .pickerStyle(.menu)
          }
        } label: {
          Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
        }
        .accessibilityLabel("More")
      }
      // Icon controls keep their size at accessibility text sizes; VoiceOver reads their names.
      .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
    .font(.title3)
    .simultaneousGesture(TapGesture().onEnded { scheduleHide() })
  }

  private static let rates: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

  private var transport: some View {
    HStack(spacing: 48) {
      Button {
        player.skip(-10)
        scheduleHide()
      } label: {
        Image(systemName: "gobackward.10").font(.title).frame(width: 56, height: 56)
      }
      .accessibilityLabel("Back 10 seconds")
      Button {
        player.togglePlayback()
        scheduleHide()
      } label: {
        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
          .font(.system(size: 44)).frame(width: 72, height: 72)
      }
      .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
      Button {
        player.skip(10)
        scheduleHide()
      } label: {
        Image(systemName: "goforward.10").font(.title).frame(width: 56, height: 56)
      }
      .accessibilityLabel("Forward 10 seconds")
    }
    .mediaDirection()
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
  }

  private var failed: Bool {
    if case .failed = player.phase { return true }
    return false
  }

  private var bottomBar: some View {
    VStack(spacing: 4) {
      if !failed {
        PlaybackTimeline(player: player) {
          hideTask?.cancel()
        } onSeek: {
          scheduleHide()
        }
      }
      if let next = player.nextEpisode {
        HStack {
          Spacer()
          Button {
            player.playNext()
          } label: {
            Label(next.episodeCode ?? next.displayTitle, systemImage: "forward.end.fill")
          }
          .frameGlassButton()
          .accessibilityLabel("Next episode")
          .accessibilityValue(next.playerTitle)
        }
      }
    }
  }

  private func setControls(_ visible: Bool) {
    withAnimation(.easeInOut(duration: 0.2)) { controlsVisible = visible }
    scheduleHide()
  }

  /// UI tests keep controls up so their queries never race the fade.
  private static let keepControls: Bool = {
    #if DEBUG
      ProcessInfo.processInfo.arguments.contains("--keep-controls")
    #else
      false
    #endif
  }()

  /// Controls fade while a video plays and stay up when paused or for VoiceOver.
  private func scheduleHide() {
    hideTask?.cancel()
    guard controlsVisible, player.isPlaying, !voiceOver, !Self.keepControls else { return }
    hideTask = Task {
      do { try await Task.sleep(for: .seconds(3)) } catch { return }
      withAnimation(.easeInOut(duration: 0.3)) { controlsVisible = false }
    }
  }
}

/// The timeline and its times. A view of its own, because it follows every time tick: redrawing
/// the whole player that often closes an open menu.
private struct PlaybackTimeline: View {
  let player: VideoPlayer
  let onScrub: () -> Void
  let onSeek: () -> Void
  @State private var scrubPosition: Double?

  private var shown: Double { scrubPosition ?? player.time }

  var body: some View {
    if player.duration > 0 {
      VStack(spacing: 4) {
        timeline
        HStack {
          Text(timestamp(shown))
          Spacer()
          Text("-" + timestamp(max(player.duration - shown, 0)))
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.white.opacity(0.85))
      }
      .mediaDirection()
    }
  }

  /// A thin bar that thickens while dragged, like the system player's, in place of a Slider.
  private var timeline: some View {
    let fraction = min(max(shown / player.duration, 0), 1)
    return GeometryReader { geometry in
      ZStack(alignment: .leading) {
        Capsule().fill(.white.opacity(0.3))
        Capsule().fill(.white).frame(width: geometry.size.width * fraction)
      }
      .frame(height: scrubPosition == nil ? 6 : 12)
      .frame(maxHeight: .infinity)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { drag in
            onScrub()
            let x = min(max(drag.location.x / geometry.size.width, 0), 1)
            scrubPosition = x * player.duration
          }
          .onEnded { _ in
            if let position = scrubPosition { player.seek(to: position) }
            scrubPosition = nil
            onSeek()
          })
    }
    .frame(height: 44)
    .animation(.easeOut(duration: 0.15), value: scrubPosition == nil)
    .accessibilityRepresentation {
      Slider(
        value: Binding(get: { player.time }, set: { player.seek(to: $0) }),
        in: 0...player.duration
      ) {
        Text("Playback position")
      }
      .accessibilityValue(Text(timestamp(shown)))
    }
  }

  private func timestamp(_ seconds: Double) -> String {
    Duration.seconds(max(seconds, 0)).formatted(
      seconds >= 3600 ? .time(pattern: .hourMinuteSecond) : .time(pattern: .minuteSecond))
  }
}
