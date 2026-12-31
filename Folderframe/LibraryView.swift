import SwiftUI
import UniformTypeIdentifiers

enum Palette {
  static let accent = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 1, green: 0.55, blue: 0.47, alpha: 1)
        : UIColor(red: 0.76, green: 0.22, blue: 0.15, alpha: 1)
    })
  /// Filled buttons keep the deeper red in both appearances so their white label stays legible.
  static let button = Color(red: 0.76, green: 0.22, blue: 0.15)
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

  func libraryErrorAlert(_ library: VideoLibrary, when active: Bool = true) -> some View {
    alert(
      "Something went wrong",
      isPresented: Binding(
        get: { active && library.errorMessage != nil },
        set: { if !$0 { library.errorMessage = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(library.errorMessage ?? "")
    }
  }

  /// Leading cancellation action shared by single-view sheets.
  func frameSheetCloseToolbar() -> some View {
    modifier(SheetCloseToolbar())
  }
}

private struct SheetCloseToolbar: ViewModifier {
  @Environment(\.dismiss) private var dismiss

  func body(content: Content) -> some View {
    content.toolbar {
      ToolbarItem(placement: .cancellationAction) {
        if #available(iOS 26, *) {
          Button(role: .close) { dismiss() }
        } else {
          Button("Done") { dismiss() }
        }
      }
    }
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
  @State private var inspectedMovie: Video?
  @State private var search = ""

  private var query: String { search.trimmingCharacters(in: .whitespaces) }

  private func filteredShows(for query: String) -> [Show] {
    guard !query.isEmpty else { return library.shows }
    return library.shows.filter {
      $0.displayName.localizedStandardContains(query)
        || ($0.displayName != $0.name && $0.name.localizedStandardContains(query))
    }
  }

  private func filteredMovies(for query: String) -> [Video] {
    guard !query.isEmpty else { return library.movies }
    return library.movies.filter {
      $0.displayTitle.localizedStandardContains(query)
        || (!$0.parsed.title.isEmpty && $0.displayTitle != $0.parsed.title
          && $0.parsed.title.localizedStandardContains(query))
    }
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
    .sheet(item: $inspectedMovie) { movie in
      MovieDetailsSheet(video: movie, progress: progress) {
        inspectedMovie = nil
        player.play(movie, library: library, progress: progress)
      }
    }
    // A presented sheet shows the alert itself: one behind it could not appear.
    .libraryErrorAlert(library, when: !showingFolders)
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
          .frame(minHeight: 44).contentShape(.rect)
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
    let query = self.query
    let shows = filteredShows(for: query)
    let movies = filteredMovies(for: query)
    return List {
      if !library.folders.isEmpty {
        // A List stretches a lone control across its width, where VoiceOver's tap misses the
        // capsule; the count beside it, as in Foldertone, keeps the capsule its own size.
        Section {
        } header: {
          HStack {
            folderPicker
            Text(library.videos.count, format: .number)
              .font(.subheadline.monospacedDigit())
              .foregroundStyle(Palette.secondaryText)
              .accessibilityLabel(Text("\(library.videos.count) videos"))
            Spacer(minLength: 0)
          }
          .textCase(nil)
          .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        }
      }
      if let status = library.status {
        Text(status).font(.footnote).foregroundStyle(Palette.secondaryText)
      }
      let upNext = query.isEmpty ? progress.continueWatching(in: library) : []
      if !upNext.isEmpty {
        Section {
          ForEach(upNext) { video in
            Button {
              player.play(video, library: library, progress: progress)
            } label: {
              VideoRow(video: video, progress: progress, showContext: true)
            }
            .buttonStyle(.plain)
            .modifier(WatchedActions(video: video, progress: progress))
          }
        } header: {
          Text("Continue Watching").foregroundStyle(Palette.secondaryText)
        }
      }
      if !shows.isEmpty {
        Section {
          ForEach(shows) { show in
            NavigationLink(value: show.id) {
              ShowRow(show: show, progress: progress)
            }
          }
        } header: {
          Text("Shows").foregroundStyle(Palette.secondaryText)
        }
      }
      if !movies.isEmpty {
        Section {
          ForEach(movies) { video in
            HStack(spacing: 4) {
              Button {
                player.play(video, library: library, progress: progress)
              } label: {
                VideoRow(video: video, progress: progress, showContext: false)
              }
              .buttonStyle(.plain)
              if video.catalogMovie != nil {
                Button {
                  inspectedMovie = video
                } label: {
                  Image(systemName: "info.circle")
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Details")
              }
            }
            .modifier(
              WatchedActions(
                video: video, progress: progress,
                onDetails: video.catalogMovie != nil ? { inspectedMovie = video } : nil))
          }
        } header: {
          Text("Movies").foregroundStyle(Palette.secondaryText)
        }
      }
      // A status already explains an empty list when the folders cannot be read.
      if query.isEmpty, shows.isEmpty, movies.isEmpty, !library.isRefreshing, library.status == nil
      {
        Text("No videos in the connected folders yet.").foregroundStyle(Palette.secondaryText)
      }
    }
    // Over the list rather than in a row, so it reads as the system's full-screen search state.
    .overlay {
      if !query.isEmpty, shows.isEmpty, movies.isEmpty {
        ContentUnavailableView.search(text: query)
      } else if library.isRefreshing, library.videos.isEmpty {
        ProgressView().controlSize(.large)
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

  private func details(unwatched: Int, episodeCount: Int) -> String {
    if unwatched == 0 {
      return String(localized: "All watched")
    }
    // Specials are not one of the show's seasons.
    let seasons = show.seasons.filter { $0.number > 0 }.count
    let size =
      seasons > 1
      ? String(localized: "\(seasons) seasons")
      : String(localized: "\(episodeCount) episodes")
    return "\(size) · " + String(localized: "\(unwatched) unwatched")
  }

  var body: some View {
    let episodes = show.episodes
    let unwatched = episodes.reduce(0) { $0 + (progress.isWatched($1) ? 0 : 1) }
    let nextUp = progress.nextUp(in: episodes)
    ThumbnailRow(itemID: show.id, artworkURL: show.artworkURL, video: nextUp) {
      VStack(alignment: .leading, spacing: 2) {
        Text(show.displayName).font(.body)
        if let year = show.catalog?.year {
          Text(String(year)).font(.subheadline.monospacedDigit()).foregroundStyle(
            Palette.secondaryText)
        }
        Text(details(unwatched: unwatched, episodeCount: episodes.count))
          .font(.subheadline).foregroundStyle(Palette.secondaryText)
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
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  private var subtitle: String? {
    if let show = video.displayShow, let code = video.episodeCode {
      if showContext { return "\(show) · \(code)" }
      if let minutes = video.catalogEpisode?.runtime {
        return String(localized: "\(minutes) min")
      }
      return nil
    }
    if let year = video.year { return String(year) }
    return nil
  }

  var body: some View {
    ThumbnailRow(itemID: video.id, video: video) {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 4) {
          Text(video.displayTitle).font(.body).multilineTextAlignment(.leading)
          if let subtitle {
            Text(subtitle).font(.subheadline).foregroundStyle(Palette.secondaryText)
          }
          if !showContext, let overview = video.catalogOverview {
            Text(overview)
              .font(.footnote)
              .foregroundStyle(Palette.secondaryText)
              .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
              .multilineTextAlignment(.leading)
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
            .foregroundStyle(Palette.secondaryText)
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
  var onDetails: (() -> Void)?

  func body(content: Content) -> some View {
    let watched = progress.isWatched(video)
    content
      // Blue, as Mail marks messages read; red would read as deleting.
      .swipeActions(edge: .leading) { toggle(watched).tint(.blue) }
      .contextMenu {
        if let onDetails {
          Button(action: onDetails) {
            Label("Details", systemImage: "info.circle")
          }
        }
        toggle(watched)
      }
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
      if let catalog = show.catalog, catalog.hasHeaderContent {
        // Placed in a section header rather than a row so iOS insetGrouped row corner masks never
        // clip the bottom-left edge of the overview / More control.
        Section {
        } header: {
          showHeader(catalog)
            .textCase(nil)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 8, trailing: 0))
        }
      }
      if let nextUp = progress.nextUp(in: show) {
        Section { playButton(nextUp) }
      }
      ForEach(show.seasons) { season in
        Section {
          ForEach(season.episodes) { video in
            episodeButton(video)
          }
        } header: {
          seasonTitle(season.number).foregroundStyle(Palette.secondaryText)
        }
      }
    }
    .navigationTitle(show.displayName)
    .navigationBarTitleDisplayMode(.large)
  }

  private func showHeader(_ catalog: CatalogDetails) -> some View {
    ArtworkHeader(urlString: catalog.artworkURL, spacing: 10) {
      VStack(alignment: .leading, spacing: 8) {
        MetadataStrip(year: catalog.year, rating: catalog.rating)
        if let overview = catalog.overview {
          ExpandableOverview(text: overview)
        }
      }
    }
  }

  private func seasonTitle(_ number: Int) -> Text {
    if let custom = show.seasonNames[number] {
      return number == 0 ? Text(custom) : Text("Season \(number) · \(custom)")
    }
    return number == 0 ? Text("Specials") : Text("Season \(number)")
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
    HStack(alignment: .top, spacing: 12) {
      Text(video.episode.map(String.init) ?? "")
        .font(.body.monospacedDigit()).foregroundStyle(Palette.secondaryText)
        .frame(minWidth: 24, alignment: .trailing)
        .padding(.top, 2)
        .accessibilityLabel("Episode \(video.episode ?? 0)")
        // An untitled episode's title already is its number.
        .accessibilityHidden(video.episode == nil || video.effectiveTitle.isEmpty)
      VideoRow(video: video, progress: progress, showContext: false)
    }
  }
}

/// Multi-line synopsis that shows a "More"/"Less" toggle only when the text actually truncates.
private struct ExpandableOverview: View {
  let text: String
  @State private var expanded = false
  @State private var clampedHeight: CGFloat = 0
  @State private var fullHeight: CGFloat = 0

  private var truncated: Bool { clampedHeight > 0 && fullHeight > clampedHeight + 1 }

  var body: some View {
    let bodyText = Text(text)
      .font(.subheadline)
      .foregroundStyle(Palette.secondaryText)
      .multilineTextAlignment(.leading)

    Group {
      if truncated || expanded {
        Button {
          expanded.toggle()
        } label: {
          VStack(alignment: .leading, spacing: 4) {
            bodyText
              .lineLimit(expanded ? nil : 3)
              .fixedSize(horizontal: false, vertical: true)
            Text(expanded ? "Less" : "More")
              .font(.footnote.weight(.semibold))
              .foregroundStyle(Palette.accent)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      } else {
        bodyText
          .lineLimit(3)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .background {
      bodyText
        .lineLimit(3)
        .fixedSize(horizontal: false, vertical: true)
        .hidden()
        .onGeometryChange(for: CGFloat.self) {
          $0.size.height
        } action: { height in
          clampedHeight = height
        }
        .background {
          bodyText
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .hidden()
            .onGeometryChange(for: CGFloat.self) {
              $0.size.height
            } action: { height in
              fullHeight = height
            }
        }
    }
  }
}

/// Full TMDB details sheet for a movie, opened from the trailing info button or context menu.
struct MovieDetailsSheet: View {
  let video: Video
  let progress: WatchProgress
  let onPlay: () -> Void

  private var playTitle: LocalizedStringKey {
    progress.resumePosition(for: video) == nil ? "Play" : "Resume"
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          ArtworkHeader(urlString: video.catalogStillURL, spacing: 16) {
            VStack(alignment: .leading, spacing: 14) {
              VStack(alignment: .leading, spacing: 6) {
                Text(video.displayTitle)
                  .font(.title2.weight(.bold))
                  .fixedSize(horizontal: false, vertical: true)
                MetadataStrip(year: video.year, rating: video.catalogMovie?.rating)
              }
              Button(action: onPlay) {
                Label(playTitle, systemImage: "play.fill").labelStyle(.titleAndIcon)
                  .foregroundStyle(.white).frame(maxWidth: .infinity)
              }
              .framePrimaryButton()
            }
          }
          if let overview = video.catalogOverview {
            Text(overview)
              .font(.body)
              .foregroundStyle(.primary)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .padding(16)
        .frame(maxWidth: 680, alignment: .leading)
        .frame(maxWidth: .infinity)
      }
      .background(Palette.background)
      .tint(Palette.accent)
      .navigationBarTitleDisplayMode(.inline)
      .frameSheetCloseToolbar()
    }
  }
}

/// Compact year and TMDB/TVmaze rating strip shared by ShowView and MovieDetailsSheet.
private struct MetadataStrip: View {
  let year: Int?
  let rating: Double?

  private var formattedRating: String? {
    rating.map { $0.formatted(.number.precision(.fractionLength(1))) }
  }

  var body: some View {
    if year != nil || formattedRating != nil {
      HStack(spacing: 6) {
        if let year {
          Text(String(year))
        }
        if year != nil, formattedRating != nil {
          Text(verbatim: "·").accessibilityHidden(true)
        }
        if let formattedRating {
          HStack(spacing: 3) {
            Image(systemName: "star.fill")
              .font(.caption)
              .accessibilityHidden(true)
            Text(formattedRating)
          }
          .accessibilityElement(children: .ignore)
          .accessibilityLabel("Rated \(formattedRating) out of 10")
        }
      }
      .font(.subheadline.monospacedDigit())
      .foregroundStyle(Palette.secondaryText)
    }
  }
}

/// Responsive artwork + details header: stacks in portrait and sits side-by-side in compact height.
private struct ArtworkHeader<Content: View>: View {
  let urlString: String?
  let spacing: CGFloat
  @ViewBuilder let content: Content
  @Environment(\.verticalSizeClass) private var verticalSizeClass

  var body: some View {
    if verticalSizeClass == .compact, let urlString {
      HStack(alignment: .top, spacing: 16) {
        ArtworkBanner(urlString: urlString).frame(width: 240)
        content.frame(maxWidth: .infinity, alignment: .leading)
      }
    } else {
      VStack(alignment: .leading, spacing: spacing) {
        if let urlString {
          ArtworkBanner(urlString: urlString)
        }
        content
      }
    }
  }
}

/// Full-width 16:9 artwork header used in ShowView and MovieDetailsSheet.
private struct ArtworkBanner: View {
  let urlString: String
  @Environment(Thumbnails.self) private var thumbnails
  @State private var image: UIImage?

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    Color(uiColor: .tertiarySystemFill)
      .aspectRatio(16 / 9, contentMode: .fit)
      .overlay {
        if let image {
          Image(uiImage: image).resizable().scaledToFill()
        }
      }
      .clipShape(shape)
      .overlay(shape.strokeBorder(.quaternary, lineWidth: 0.5))
      .accessibilityHidden(true)
      .task(id: urlString) {
        image = await thumbnails.image(forURL: urlString)
      }
  }
}

struct FoldersView: View {
  @Bindable var library: VideoLibrary

  var body: some View {
    NavigationStack {
      List {
        Section {
          ForEach(library.connections) { source in
            SourceRow(source: source, library: library)
          }
        } footer: {
          Text("Disconnecting removes a folder from Folderframe only. Its files stay in Files.")
            .foregroundStyle(Palette.secondaryText)
        }
        Section {
          Toggle("Episode details", isOn: $library.onlineMetadataEnabled)
        } footer: {
          if library.usesTMDB {
            Text("Looks up titles and preview images on TMDB by show or movie name.")
              .foregroundStyle(Palette.secondaryText)
          } else {
            Text("Looks up episode titles and preview images on TVmaze by show name.")
              .foregroundStyle(Palette.secondaryText)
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
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
          } else {
            Link("TVmaze", destination: AppLinks.tvmaze)
          }
          Link("Privacy Policy", destination: AppLinks.privacy)
          Link("Support", destination: AppLinks.support)
        } footer: {
          if library.usesTMDB {
            Text("This product uses the TMDB API but is not endorsed or certified by TMDB.")
              .foregroundStyle(Palette.secondaryText)
          }
        }
      }
      // A sheet does not inherit the library's tint; the toolbar's Close keeps the system color.
      .tint(Palette.accent)
      .navigationTitle("Folders")
      .navigationBarTitleDisplayMode(.inline)
      .frameSheetCloseToolbar()
      .libraryErrorAlert(library)
    }
  }
}

/// A connected source with a visible Disconnect button, also offered by swiping and by touching
/// and holding the row.
private struct SourceRow: View {
  let source: VideoSource
  let library: VideoLibrary
  @State private var confirming = false

  var body: some View {
    HStack(spacing: 8) {
      Label(source.name, systemImage: source.isFolder ? "folder" : "film")
      Spacer(minLength: 0)
      Button("Disconnect", systemImage: "minus.circle") { confirming = true }
        .labelStyle(.iconOnly).font(.title3)
        .frame(width: 44, height: 44).contentShape(.rect)
        .buttonStyle(.borderless).tint(.red)
        // The touch target reaches into the row's own insets instead of growing the row.
        .padding(.vertical, -11)
        // On the button, so the confirmation points at it.
        .confirmationDialog(
          "Disconnect \(source.name)?", isPresented: $confirming, titleVisibility: .visible
        ) {
          Button("Disconnect", role: .destructive, action: disconnect)
        } message: {
          Text("Disconnecting removes a folder from Folderframe only. Its files stay in Files.")
        }
    }
    .swipeActions {
      Button("Disconnect") { confirming = true }.tint(.red)
    }
    .contextMenu {
      Button("Disconnect", systemImage: "minus.circle", role: .destructive) { confirming = true }
    }
  }

  private func disconnect() {
    Task {
      do {
        try await library.disconnectSource(id: source.id)
      } catch {
        library.errorMessage = error.localizedDescription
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
  let itemID: String
  var artworkURL: String?
  let video: Video?
  @ViewBuilder let content: Content
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    let layout =
      dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
      : AnyLayout(HStackLayout(spacing: 12))
    layout {
      VideoThumbnail(itemID: itemID, artworkURL: artworkURL, video: video)
      content
    }
  }
}

/// A 16:9 frame or show artwork, or a film glyph until an image is available.
struct VideoThumbnail: View {
  private enum PreviewKey: Equatable {
    case artwork(itemID: String, url: String)
    case video(itemID: String, id: String?, size: Int64?, inCloud: Bool?, stillURL: String?)
  }

  let itemID: String
  var artworkURL: String?
  let video: Video?
  @Environment(Thumbnails.self) private var thumbnails
  @State private var image: UIImage?
  @State private var loadedItemID: String?
  @State private var failedArtworkURL: String?

  private var previewKey: PreviewKey {
    if let artworkURL, artworkURL != failedArtworkURL {
      return .artwork(itemID: itemID, url: artworkURL)
    }
    return .video(
      itemID: itemID, id: video?.id, size: video?.size, inCloud: video?.inCloud,
      stillURL: video?.catalogStillURL)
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
        if loadedItemID != itemID {
          image = nil
          failedArtworkURL = nil
        }
        loadedItemID = itemID
        switch previewKey {
        case .artwork(_, let url):
          let loaded = await thumbnails.image(forURL: url)
          guard !Task.isCancelled else { return }
          if let loaded {
            image = loaded
          } else {
            failedArtworkURL = url
          }
        case .video:
          let loaded = if let video { await thumbnails.image(for: video) } else { nil as UIImage? }
          guard !Task.isCancelled else { return }
          image = loaded
        }
      }
  }
}
