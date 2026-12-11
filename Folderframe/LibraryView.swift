import SwiftUI
import UniformTypeIdentifiers

enum Palette {
  static let accent = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 1, green: 0.55, blue: 0.47, alpha: 1)
        : UIColor(red: 0.80, green: 0.25, blue: 0.18, alpha: 1)
    })
  /// Filled buttons keep the deeper red in both appearances so their white label stays legible.
  static let button = Color(red: 0.80, green: 0.25, blue: 0.18)
}

extension View {
  @ViewBuilder
  func frameGlassButton(prominent: Bool = false) -> some View {
    if #available(iOS 26, *) {
      if prominent {
        buttonStyle(.glassProminent).tint(Palette.button)
      } else {
        buttonStyle(.glass)
      }
    } else if prominent {
      buttonStyle(.borderedProminent).tint(Palette.button)
    } else {
      buttonStyle(.bordered)
    }
  }
}

/// Served by the personal website, as App Review Guideline 5.1.1 requires.
enum AppLinks {
  static let privacy = URL(string: "https://wiltodelta.com/projects/folderframe/privacy/")!
  static let support = URL(string: "https://wiltodelta.com/projects/folderframe/support/")!
}

enum ImportTypes {
  /// Folders, plus individual videos in any format VLC plays, including ones iOS has no type for.
  static let allowed: [UTType] =
    [.folder, .movie, .video]
    + VideoFormats.video.sorted().compactMap { UTType(filenameExtension: $0) }
}

struct LibraryView: View {
  let library: VideoLibrary
  let progress: WatchProgress
  let player: VideoPlayer
  @State private var importing = false
  @State private var showingFolders = false
  @State private var search = ""

  private var query: String { search.trimmingCharacters(in: .whitespaces) }
  private var shows: [Show] {
    query.isEmpty
      ? library.shows : library.shows.filter { $0.name.localizedStandardContains(query) }
  }
  private var movies: [Video] {
    query.isEmpty
      ? library.movies : library.movies.filter { $0.parsed.title.localizedStandardContains(query) }
  }

  var body: some View {
    NavigationStack {
      Group {
        if library.isEmpty {
          emptyState
        } else {
          list
        }
      }
      .navigationTitle("Folderframe")
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button {
            showingFolders = true
          } label: {
            Label("Folders", systemImage: "folder")
          }
          .disabled(library.connections.isEmpty)
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            importing = true
          } label: {
            Label("Add Folder", systemImage: "plus")
          }
        }
      }
      .navigationDestination(for: String.self) { id in
        if let show = library.shows.first(where: { $0.id == id }) {
          ShowView(show: show, library: library, progress: progress, player: player)
        } else {
          ContentUnavailableView("Show not found", systemImage: "tv")
        }
      }
    }
    .tint(Palette.accent)
    .fileImporter(
      isPresented: $importing, allowedContentTypes: ImportTypes.allowed,
      allowsMultipleSelection: true
    ) { result in
      do {
        try library.addSources(try result.get())
        Task { await library.refresh() }
      } catch {
        library.errorMessage = error.localizedDescription
      }
    }
    .sheet(isPresented: $showingFolders) {
      FoldersView(library: library)
    }
    .alert(
      "Something went wrong",
      isPresented: Binding(
        get: { library.errorMessage != nil }, set: { if !$0 { library.errorMessage = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(library.errorMessage ?? "")
    }
  }

  /// Scrolls at accessibility text sizes, where the message pushes Add Folder off screen.
  private var emptyState: some View {
    GeometryReader { geometry in
      ScrollView {
        emptyMessage.frame(minHeight: geometry.size.height)
      }
      .scrollBounceBehavior(.basedOnSize)
    }
  }

  private var emptyMessage: some View {
    ContentUnavailableView {
      Label("Your videos, from your folders", systemImage: "film.stack")
    } description: {
      Text(
        "Add a folder from Files or iCloud Drive. Shows and seasons are recognized from file names, and new episodes appear as you add them."
      )
    } actions: {
      VStack(spacing: 16) {
        Button("Add Folder") { importing = true }
          .frameGlassButton(prominent: true)
        Link("Privacy Policy", destination: AppLinks.privacy).font(.footnote)
      }
    }
  }

  private var list: some View {
    List {
      if let status = library.status {
        Text(status).font(.footnote).foregroundStyle(.secondary)
      }
      let upNext = query.isEmpty ? progress.continueWatching(in: library) : []
      if !upNext.isEmpty {
        Section("Continue Watching") {
          ForEach(upNext) { video in
            Button {
              player.play(video, library: library, progress: progress)
            } label: {
              VideoRow(video: video, progress: progress, showContext: true)
            }
            .buttonStyle(.plain)
          }
        }
      }
      if !shows.isEmpty {
        Section("Shows") {
          ForEach(shows) { show in
            NavigationLink(value: show.id) {
              ShowRow(show: show, progress: progress)
            }
          }
        }
      }
      if !movies.isEmpty {
        Section("Movies") {
          ForEach(movies) { video in
            Button {
              player.play(video, library: library, progress: progress)
            } label: {
              VideoRow(video: video, progress: progress, showContext: false)
            }
            .buttonStyle(.plain)
            .modifier(WatchedActions(video: video, progress: progress))
          }
        }
      }
      if shows.isEmpty && movies.isEmpty && !library.isRefreshing {
        if query.isEmpty {
          Text("No videos in the connected folders yet.").foregroundStyle(.secondary)
        } else {
          ContentUnavailableView.search(text: query)
        }
      }
    }
    .searchable(text: $search, prompt: Text("Shows and movies"))
    .refreshable { await library.refresh() }
  }
}

struct ShowRow: View {
  let show: Show
  let progress: WatchProgress

  private var details: String {
    let episodes = show.episodes
    let unwatched = episodes.filter { !progress.isWatched($0) }.count
    if unwatched == 0 { return String(localized: "All watched") }
    let size =
      show.seasons.count > 1
      ? String(localized: "\(show.seasons.count) seasons")
      : String(localized: "\(episodes.count) episodes")
    return "\(size) · " + String(localized: "\(unwatched) unwatched")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(show.name).font(.headline)
      Text(details).font(.subheadline).foregroundStyle(.secondary)
    }
    .padding(.vertical, 2)
  }
}

struct VideoRow: View {
  let video: Video
  let progress: WatchProgress
  /// Continue Watching names the show; a show's own screen does not repeat it.
  let showContext: Bool

  private var subtitle: String? {
    if let show = video.show, let code = video.episodeCode {
      return showContext ? "\(show) · \(code)" : nil
    }
    if case .movie(let year?) = video.parsed.kind { return String(year) }
    return nil
  }

  var body: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 4) {
        Text(video.displayTitle).font(.body).multilineTextAlignment(.leading)
        if let subtitle {
          Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
        }
        if let fraction = progress.fraction(for: video) {
          ProgressView(value: fraction)
            .tint(Palette.accent)
            .accessibilityLabel("Watched \(Int(fraction * 100)) percent")
        }
      }
      Spacer(minLength: 0)
      if progress.isWatched(video) {
        Image(systemName: "checkmark.circle.fill")
          .foregroundStyle(.secondary)
          .accessibilityLabel("Watched")
      }
    }
    .contentShape(Rectangle())
    .padding(.vertical, 2)
  }
}

struct WatchedActions: ViewModifier {
  let video: Video
  let progress: WatchProgress

  func body(content: Content) -> some View {
    let watched = progress.isWatched(video)
    content
      .swipeActions(edge: .leading) { toggle(watched).tint(Palette.button) }
      .contextMenu { toggle(watched) }
  }

  private func toggle(_ watched: Bool) -> some View {
    Button {
      progress.setWatched(video, !watched)
    } label: {
      watched
        ? Label("Mark Unwatched", systemImage: "eye.slash")
        : Label("Mark Watched", systemImage: "eye")
    }
  }
}

struct ShowView: View {
  let show: Show
  let library: VideoLibrary
  let progress: WatchProgress
  let player: VideoPlayer

  /// The first episode not yet watched, or the first episode once all are.
  private var nextUp: Video? {
    show.episodes.first { !progress.isWatched($0) } ?? show.episodes.first
  }

  var body: some View {
    List {
      if let nextUp {
        Section { playButton(nextUp) }
      }
      ForEach(show.seasons) { season in
        Section {
          ForEach(season.episodes) { video in
            episodeButton(video)
          }
        } header: {
          seasonTitle(season.number)
        }
      }
    }
    .navigationTitle(show.name)
    .navigationBarTitleDisplayMode(.large)
  }

  private func seasonTitle(_ number: Int) -> Text {
    number == 0 ? Text("Specials") : Text("Season \(number)")
  }

  private func playButton(_ video: Video) -> some View {
    let code = video.episodeCode ?? ""
    let title: LocalizedStringKey =
      progress.resumePosition(for: video) == nil ? "Play \(code)" : "Resume \(code)"
    return Button {
      player.play(video, library: library, progress: progress)
    } label: {
      Label(title, systemImage: "play.fill").frame(maxWidth: .infinity)
    }
    .frameGlassButton(prominent: true)
    .controlSize(.large)
    .listRowInsets(EdgeInsets())
    .listRowBackground(Color.clear)
  }

  private func episodeButton(_ video: Video) -> some View {
    Button {
      player.play(video, library: library, progress: progress)
    } label: {
      EpisodeRow(video: video, progress: progress)
    }
    .buttonStyle(.plain)
    .modifier(WatchedActions(video: video, progress: progress))
  }
}

struct EpisodeRow: View {
  let video: Video
  let progress: WatchProgress

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      Text(video.episode.map(String.init) ?? "")
        .font(.body.monospacedDigit()).foregroundStyle(.secondary)
        .frame(minWidth: 24, alignment: .trailing)
        .accessibilityHidden(true)
      VideoRow(video: video, progress: progress, showContext: false)
    }
  }
}

struct FoldersView: View {
  let library: VideoLibrary
  @Environment(\.dismiss) private var dismiss
  @State private var pendingRemoval: VideoSource?

  var body: some View {
    NavigationStack {
      List {
        Section {
          ForEach(library.connections) { source in
            Label(source.name, systemImage: source.isFolder ? "folder" : "film")
              .swipeActions {
                Button("Disconnect", role: .destructive) { pendingRemoval = source }
              }
          }
        } footer: {
          Text("Disconnecting removes a folder from Folderframe only. Its files stay in Files.")
        }
        Section {
          Link("Privacy Policy", destination: AppLinks.privacy)
          Link("Support", destination: AppLinks.support)
        }
      }
      .navigationTitle("Folders")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Done") { dismiss() }
        }
      }
      .confirmationDialog(
        "Disconnect \(pendingRemoval?.name ?? "")?",
        isPresented: Binding(
          get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
        titleVisibility: .visible
      ) {
        Button("Disconnect", role: .destructive) {
          guard let source = pendingRemoval else { return }
          Task {
            do { try await library.disconnectSource(id: source.id) } catch {
              library.errorMessage = error.localizedDescription
            }
          }
        }
      }
    }
  }
}
