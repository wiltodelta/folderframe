import StoreKit
import SwiftUI

@main
struct FolderframeApp: App {
  @State private var library: VideoLibrary
  @State private var progress: WatchProgress
  @State private var player: VideoPlayer
  @State private var thumbnails: Thumbnails
  @Environment(\.scenePhase) private var scenePhase

  init() {
    Storage.resetIfIsolated()
    let library = VideoLibrary(defaults: Storage.defaults)
    let thumbnails = Thumbnails(library: library)
    _library = State(initialValue: library)
    _thumbnails = State(initialValue: thumbnails)
    _player = State(initialValue: VideoPlayer(thumbnails: thumbnails))
    _progress = State(initialValue: WatchProgress())
  }

  var body: some Scene {
    WindowGroup {
      LibraryView(library: library, progress: progress, player: player)
        .modifier(ReviewPromptTrigger(canPrompt: scenePhase == .active && !player.isPresented))
        .environment(thumbnails)
        .fullScreenCover(
          isPresented: Binding(
            get: { player.isPresented }, set: { if !$0 { player.close() } })
        ) {
          PlayerView(player: player)
        }
        .task {
          #if DEBUG
            // Screenshot and UI checks pass a synthetic folder from the host.
            let arguments = ProcessInfo.processInfo.arguments
            if let flag = arguments.firstIndex(of: "--library-folder"),
              arguments.indices.contains(flag + 1)
            {
              do {
                try library.addSources([
                  URL(fileURLWithPath: arguments[flag + 1], isDirectory: true)
                ])
              } catch {
                library.errorMessage = error.localizedDescription
              }
            }
          #endif
          await library.activate()
        }
        .onChange(of: scenePhase) {
          switch scenePhase {
          case .active:
            Task { await library.activate() }
          case .background:
            // Video pauses in the background; the position is saved for the next launch.
            player.pause()
            library.stopObserving()
          default:
            break
          }
        }
    }
  }
}

private struct ReviewPromptTrigger: ViewModifier {
  let canPrompt: Bool
  @Environment(\.requestReview) private var requestReview

  func body(content: Content) -> some View {
    content.onChange(of: canPrompt) {
      if canPrompt, ReviewPrompt.consumePromptIfEligible() {
        requestReview()
      }
    }
  }
}
