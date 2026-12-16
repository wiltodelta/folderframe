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
  static let background = Color(uiColor: .systemGroupedBackground)
  static let secondaryText = Color(uiColor: .label).opacity(0.72)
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

  /// Liquid Glass on iOS 26, a material on earlier systems, as Foldertone draws its picker.
  @ViewBuilder
  func frameGlassSurface(cornerRadius: CGFloat) -> some View {
    if #available(iOS 26, *) {
      glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
    } else {
      background(.regularMaterial, in: .rect(cornerRadius: cornerRadius))
        .overlay(RoundedRectangle(cornerRadius: cornerRadius).stroke(.primary.opacity(0.05)))
    }
  }

  /// The one filled call to action on a screen.
  func framePrimaryButton() -> some View {
    font(.headline).frameGlassButton(prominent: true).buttonBorderShape(.capsule)
      .controlSize(.large)
  }
}

/// Served by the personal website, as App Review Guideline 5.1.1 requires.
enum AppLinks {
  static let privacy = URL(string: "https://wiltodelta.com/projects/folderframe/privacy/")!
  static let support = URL(string: "https://wiltodelta.com/projects/folderframe/support/")!
  static let tmdb = URL(string: "https://www.themoviedb.org")!
  static let tvmaze = URL(string: "https://www.tvmaze.com")!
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
      ? library.movies : library.movies.filter { $0.displayTitle.localizedStandardContains(query) }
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
          if !library.connections.isEmpty {
            Button("Folders", systemImage: "folder") { showingFolders = true }
          }
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button("Add from Files", systemImage: "plus") { importing = true }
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

  /// Scrolls at accessibility text sizes, where the message pushes the button off screen.
  private var emptyState: some View {
    ScrollView {
      VStack(spacing: 22) {
        FilmArtwork().frame(width: 168, height: 168).padding(.top, 30)
        VStack(spacing: 10) {
          Text("A home for your videos.")
            .font(.title2.weight(.semibold)).multilineTextAlignment(.center)
          Text(
            "Shows and seasons are recognized from file names, and new episodes appear as you add them."
          )
          .foregroundStyle(Palette.secondaryText).multilineTextAlignment(.center)
        }
        Button("Choose files or folders", systemImage: "folder") { importing = true }
          .framePrimaryButton()
        Link("Privacy Policy", destination: AppLinks.privacy).font(.footnote).tint(.primary)
      }
      .frame(maxWidth: 680).frame(maxWidth: .infinity).padding(.horizontal, 24).padding(.bottom, 24)
    }
    .scrollBounceBehavior(.basedOnSize)
    .background(Palette.background)
  }

  private var folderTitle: String {
    library.selectedFolder?.name ?? String(localized: "All videos")
  }

  /// Chooses all videos or one folder's, as Foldertone chooses a playlist.
  private var folderPicker: some View {
    Menu {
      Picker(
        "Folders",
        selection: Binding(
          get: { library.selectedFolder?.id ?? "" },
          set: { library.selectedFolderID = $0.isEmpty ? nil : $0 })
      ) {
        Text("All videos").tag("")
        ForEach(library.folders) { folder in Text(folder.name).tag(folder.id) }
      }
      .pickerStyle(.inline)
      Divider()
      Button("Folders", systemImage: "folder.badge.gearshape") { showingFolders = true }
    } label: {
      HStack(spacing: 6) {
        Text(folderTitle).font(.headline).lineLimit(2)
        Image(systemName: "chevron.down").font(.caption.weight(.semibold))
      }
      .padding(.horizontal, 14).padding(.vertical, 10)
    }
    .buttonStyle(.plain).frameGlassSurface(cornerRadius: 24)
    // Named colors: a section header dims the hierarchical styles by one level.
    .foregroundStyle(Color.primary)
    .accessibilityLabel("Folders")
    .accessibilityValue(folderTitle)
    .accessibilityIdentifier("folderPicker")
  }

  private var list: some View {
    List {
      if !library.folders.isEmpty {
        // A List stretches a lone control across its width, where VoiceOver's tap misses the
        // capsule; the count beside it, as in Foldertone, keeps the capsule its own size.
        Section {
        } header: {
          HStack {
            folderPicker
            Text(library.videos.count, format: .number)
              .font(.subheadline.monospacedDigit()).foregroundStyle(Color.secondary)
            Spacer(minLength: 0)
          }
          .textCase(nil)
          .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        }
      }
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
            .modifier(WatchedActions(video: video, progress: progress))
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
      if query.isEmpty, shows.isEmpty, movies.isEmpty, !library.isRefreshing {
        Text("No videos in the connected folders yet.").foregroundStyle(.secondary)
      }
    }
    // Over the list rather than in a row, so it reads as the system's full-screen search state.
    .overlay {
      if !query.isEmpty, shows.isEmpty, movies.isEmpty {
        ContentUnavailableView.search(text: query)
      }
    }
    .searchable(text: $search, prompt: Text("Shows and movies"))
    .refreshable { await library.refresh() }
  }
}

/// A film strip on a coral tile, drawn for the empty library as Foldertone draws a record.
struct FilmArtwork: View {
  /// The side the drawing is laid out in, scaled to the view's size.
  private static let side = 168.0

  var body: some View {
    Canvas { context, size in
      context.scaleBy(x: size.width / Self.side, y: size.height / Self.side)
      context.fill(
        Path(
          roundedRect: CGRect(x: 0, y: 0, width: Self.side, height: Self.side), cornerRadius: 36),
        with: .linearGradient(
          Gradient(colors: [
            Color(red: 1, green: 0.72, blue: 0.64), Color(red: 0.86, green: 0.42, blue: 0.34),
          ]),
          startPoint: .zero, endPoint: CGPoint(x: Self.side, y: Self.side)))
      context.fill(
        Path(roundedRect: CGRect(x: 18, y: 42, width: 132, height: 84), cornerRadius: 10),
        with: .color(Color(white: 0.13)))
      for y in [48.0, 113.0] {
        for index in 0..<6 {
          let hole = CGRect(x: 26 + Double(index) * 21.2, y: y, width: 10, height: 7)
          context.fill(Path(roundedRect: hole, cornerRadius: 2), with: .color(.white.opacity(0.85)))
        }
      }
      for index in 0..<3 {
        let frame = CGRect(x: 26 + Double(index) * 40, y: 61, width: 36, height: 46)
        context.fill(
          Path(roundedRect: frame, cornerRadius: 5),
          with: .color(Color(red: 1, green: 0.80, blue: 0.76)))
      }
    }
    .accessibilityHidden(true)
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
    ThumbnailRow(video: progress.nextUp(in: show)) {
      VStack(alignment: .leading, spacing: 2) {
        Text(show.name).font(.body)
        Text(details).font(.subheadline).foregroundStyle(.secondary)
      }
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
    if let year = video.year { return String(year) }
    return nil
  }

  var body: some View {
    ThumbnailRow(video: video) {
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
      // Blue, as Mail marks messages read; red would read as deleting.
      .swipeActions(edge: .leading) { toggle(watched).tint(.blue) }
      .contextMenu { toggle(watched) }
  }

  private func toggle(_ watched: Bool) -> some View {
    Button {
      progress.setWatched(video, !watched)
    } label: {
      watched
        ? Label("Mark Unwatched", systemImage: "arrow.uturn.backward.circle")
        : Label("Mark Watched", systemImage: "checkmark.circle")
    }
  }
}

struct ShowView: View {
  let show: Show
  let library: VideoLibrary
  let progress: WatchProgress
  let player: VideoPlayer

  var body: some View {
    List {
      if let nextUp = progress.nextUp(in: show) {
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
      // A List row tints a label's icon with the accent, which vanishes on the filled button.
      Label(title, systemImage: "play.fill").labelStyle(.titleAndIcon)
        .foregroundStyle(.white).frame(maxWidth: .infinity)
    }
    .framePrimaryButton()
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
  @Bindable var library: VideoLibrary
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
          Toggle("Episode details", isOn: $library.onlineMetadataEnabled)
        } footer: {
          if library.usesTMDB {
            Text("Looks up titles and preview images on TMDB by show or movie name.")
          } else {
            Text("Looks up episode titles and preview images on TVmaze by show name.")
          }
        }
        Section {
          if library.usesTMDB {
            Link(destination: AppLinks.tmdb) {
              HStack(spacing: 8) {
                TMDBBadge()
                Text("TMDB")
              }
            }
          } else {
            Link("TVmaze", destination: AppLinks.tvmaze)
          }
          Link("Privacy Policy", destination: AppLinks.privacy)
          Link("Support", destination: AppLinks.support)
        } footer: {
          if library.usesTMDB {
            Text("This product uses the TMDB API but is not endorsed or certified by TMDB.")
          }
        }
      }
      // A sheet does not inherit the library's tint; the toolbar's Close keeps the system color.
      .tint(Palette.accent)
      .navigationTitle("Folders")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          if #available(iOS 26, *) {
            Button(role: .close) { dismiss() }
          } else {
            Button("Done") { dismiss() }
          }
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
      } message: {
        Text("Disconnecting removes a folder from Folderframe only. Its files stay in Files.")
      }
    }
  }
}

/// Compact TMDB blue-teal pill mark used beside the attribution link in Folders.
private struct TMDBBadge: View {
  var body: some View {
    Capsule()
      .fill(
        LinearGradient(
          colors: [
            Color(red: 0.56, green: 0.81, blue: 0.63), Color(red: 0.00, green: 0.71, blue: 0.89),
          ],
          startPoint: .leading, endPoint: .trailing)
      )
      .frame(width: 24, height: 10)
      .accessibilityHidden(true)
  }
}

/// A preview beside the row's text, or above it at accessibility sizes, where a side-by-side
/// preview would squeeze the title into a narrow column.
struct ThumbnailRow<Content: View>: View {
  let video: Video?
  @ViewBuilder let content: Content
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    let layout =
      dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
      : AnyLayout(HStackLayout(spacing: 12))
    layout {
      VideoThumbnail(video: video)
      content
    }
  }
}

/// A 16:9 frame from the video, or a film glyph until VLC has taken one.
struct VideoThumbnail: View {
  private struct PreviewKey: Equatable {
    let id: String
    let size: Int64
    let inCloud: Bool?
    let stillURL: String?
  }

  let video: Video?
  @Environment(Thumbnails.self) private var thumbnails
  @State private var image: UIImage?
  @State private var loadedID: String?

  private var previewKey: PreviewKey? {
    video.map {
      PreviewKey(id: $0.id, size: $0.size, inCloud: $0.inCloud, stillURL: $0.catalogStillURL)
    }
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 8)
    shape.fill(Color(uiColor: .tertiarySystemFill))
      .overlay {
        if let image {
          Image(uiImage: image).resizable().scaledToFill()
        } else {
          Image(systemName: "film").foregroundStyle(.secondary)
        }
      }
      .frame(width: 96, height: 54)
      .clipShape(shape)
      .accessibilityHidden(true)
      .task(id: previewKey) {
        if loadedID != video?.id { image = nil }
        loadedID = video?.id
        if let video { image = await thumbnails.image(for: video) }
      }
  }
}
