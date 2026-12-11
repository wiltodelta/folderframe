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

struct PlayerView: View {
  let player: VideoPlayer
  @State private var controlsVisible = true
  @State private var scrubPosition: Double?
  @State private var hideTask: Task<Void, Never>?
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

  var body: some View {
    ZStack {
      Color.black.ignoresSafeArea()
      VideoSurface(player: player).ignoresSafeArea()
        .accessibilityHidden(true)
      status
      if controlsVisible {
        controls.transition(.opacity)
      }
    }
    .contentShape(Rectangle())
    .onTapGesture { setControls(!controlsVisible) }
    .statusBarHidden(!controlsVisible)
    .persistentSystemOverlays(controlsVisible ? .automatic : .hidden)
    .preferredColorScheme(.dark)
    .onAppear { scheduleHide() }
    .onChange(of: player.phase) { scheduleHide() }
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
    case .failed(let message):
      ContentUnavailableView {
        Label("Can't play this video", systemImage: "exclamationmark.triangle")
      } description: {
        Text(message)
      }
      .foregroundStyle(.white)
    default:
      EmptyView()
    }
  }

  private var controls: some View {
    VStack(spacing: 0) {
      topBar
      Spacer()
      transport
      Spacer()
      bottomBar
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .background {
      LinearGradient(
        colors: [.black.opacity(0.6), .clear, .clear, .black.opacity(0.6)], startPoint: .top,
        endPoint: .bottom
      )
      .ignoresSafeArea()
      .allowsHitTesting(false)
    }
    .foregroundStyle(.white)
  }

  private var topBar: some View {
    HStack(spacing: 12) {
      Button {
        player.close()
      } label: {
        Image(systemName: "xmark").frame(width: 44, height: 44)
      }
      .accessibilityLabel("Close")
      Text(player.current?.playerTitle ?? "")
        .font(.headline).lineLimit(2)
        .frame(maxWidth: .infinity, alignment: .leading)
      if !player.audioTracks.isEmpty {
        Menu {
          Picker(
            "Audio", selection: Binding(get: { player.audioTrack }, set: player.selectAudioTrack)
          ) {
            ForEach(player.audioTracks) { Text($0.name).tag($0.id) }
          }
        } label: {
          Image(systemName: "speaker.wave.2").frame(width: 44, height: 44)
        }
        .accessibilityLabel("Audio")
      }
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
          Image(systemName: player.subtitleTrack >= 0 ? "captions.bubble.fill" : "captions.bubble")
            .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Subtitles")
      }
    }
    .font(.title3)
    .simultaneousGesture(TapGesture().onEnded { scheduleHide() })
  }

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
    .disabled(player.phase != .playing && player.phase != .paused)
  }

  private var bottomBar: some View {
    VStack(spacing: 4) {
      if player.duration > 0 {
        Slider(
          value: Binding(
            get: { scrubPosition ?? player.time }, set: { scrubPosition = $0 }),
          in: 0...player.duration
        ) { editing in
          if editing {
            hideTask?.cancel()
          } else if let position = scrubPosition {
            player.seek(to: position)
            scrubPosition = nil
            scheduleHide()
          }
        }
        .tint(.white)
        .accessibilityLabel("Playback position")
        .accessibilityValue(Text(timestamp(scrubPosition ?? player.time)))
        HStack {
          Text(timestamp(scrubPosition ?? player.time))
          Spacer()
          Text("-" + timestamp(max(player.duration - (scrubPosition ?? player.time), 0)))
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.white.opacity(0.85))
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
        }
      }
    }
  }

  private func timestamp(_ seconds: Double) -> String {
    Duration.seconds(max(seconds, 0)).formatted(
      seconds >= 3600 ? .time(pattern: .hourMinuteSecond) : .time(pattern: .minuteSecond))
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
