import XCTest

/// Drives real playback through VLC. scripts/check-ui.sh generates the synthetic MKV fixtures on
/// the host and passes their folder as TEST_RUNNER_FOLDERFRAME_FIXTURES.
final class FolderframeUITests: XCTestCase {
  private var app: XCUIApplication!

  override func setUpWithError() throws {
    continueAfterFailure = false
    XCUIDevice.shared.orientation = .portrait
  }

  override func tearDown() {
    XCUIDevice.shared.orientation = .portrait
  }

  /// Every launch isolates storage, so a run on the owner's iPhone never touches the library.
  private func launch(_ fixtures: String? = nil, extra: [String] = ["--keep-controls"]) {
    app = XCUIApplication()
    app.launchArguments =
      ["--isolated-storage", "-onlineMetadataEnabled", "NO"] + extra
      + (fixtures.map { ["--library-folder", $0] } ?? [])
    app.launch()
  }

  @discardableResult
  private func launchWithFixtures(extra: [String] = ["--keep-controls"]) throws -> URL {
    guard let fixtures = ProcessInfo.processInfo.environment["FOLDERFRAME_FIXTURES"] else {
      throw XCTSkip("Run through scripts/check-ui.sh, which generates the video fixtures.")
    }
    launch(fixtures, extra: extra)
    return URL(fileURLWithPath: fixtures)
  }

  func testEmptyLibraryOffersFolderAndPrivacyPolicy() {
    launch()
    let add = app.scrollViews.buttons["Choose files or folders"]
    XCTAssertTrue(add.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["Folders"].exists, "Folders shows before any source is connected")
    keep("empty")
    reveal(add)
    XCTAssertTrue(add.isHittable, "the file picker button cannot be reached")
    let privacy = app.links["Privacy Policy"]
    reveal(privacy)
    XCTAssertTrue(privacy.isHittable, "the privacy policy link cannot be reached")
  }

  /// Scrolls until the element is on screen, as large text sizes push rows below the fold.
  private func reveal(_ element: XCUIElement) {
    for _ in 0..<8 where !(element.exists && element.isHittable) {
      app.swipeUp()
    }
  }

  private func keep(_ name: String) {
    let attachment = XCTAttachment(screenshot: app.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  /// A library row, whose accessibility label joins its title and details.
  private func row(_ title: String) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
  }

  private func waitForPlayback(_ label: String) {
    XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 30), "\(label) never played")
    let position = app.sliders["Playback position"]
    XCTAssertTrue(position.waitForExistence(timeout: 15), "\(label) has no duration")
    let first = position.value as? String
    let advanced = NSPredicate { _, _ in position.value as? String != first }
    XCTAssertEqual(
      XCTWaiter.wait(
        for: [XCTNSPredicateExpectation(predicate: advanced, object: nil)], timeout: 10),
      .completed, "\(label) position did not advance")
  }

  /// Faded controls stay in the accessibility tree but take no touches.
  private func waitForControlsToFade() {
    XCTAssertTrue(
      app.buttons["Close"].wait(for: \.isHittable, toEqual: false, timeout: 15),
      "the controls never fade")
  }

  private func open(_ title: String) {
    let item = row(title)
    XCTAssertTrue(item.waitForExistence(timeout: 15))
    reveal(item)
    item.tap()
  }

  /// VLC reports an unreadable file as ended; the player must say it failed, not mark it watched.
  func testUnplayableVideoReportsFailure() throws {
    try launchWithFixtures()
    let broken = row("Broken Reel")
    XCTAssertTrue(row("Night Signal").waitForExistence(timeout: 15))
    // At large text sizes the row exists only once scrolled to.
    reveal(broken)
    broken.tap()
    XCTAssertTrue(
      app.staticTexts["Can't play this video"].waitForExistence(timeout: 20),
      "the failure was not shown")
    keep("player-failed")
    app.buttons["Close"].tap()
    XCTAssertTrue(broken.waitForExistence(timeout: 5))
    // The row's label joins its title, year and, once watched, "Watched".
    XCTAssertFalse(broken.label.contains("Watched"), "an unplayable video was marked watched")
  }

  /// A video that cannot be fetched offers a retry, which plays it once the file is back.
  func testMissingVideoCanBeRetried() throws {
    let fixtures = try launchWithFixtures()
    let next = fixtures.appendingPathComponent(
      "Shows/Night Signal/Season 1/Night.Signal.S01E02.1080p.WEB-DL.mkv")
    let away = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mkv")
    open("Night Signal")
    app.buttons["Play S01E01"].tap()
    waitForPlayback("first episode")
    try FileManager.default.moveItem(at: next, to: away)
    // A failed assertion skips defer; the other tests need the file back.
    addTeardownBlock { try? FileManager.default.moveItem(at: away, to: next) }
    app.buttons["Next episode"].tap()
    let retry = app.buttons["Try Again"]
    XCTAssertTrue(retry.waitForExistence(timeout: 15), "the failure offers no retry")
    XCTAssertFalse(app.sliders["Playback position"].exists, "a failed video shows a timeline")
    XCTAssertLessThanOrEqual(
      app.staticTexts["Night Signal · S01E02"].frame.maxY,
      app.staticTexts["Can't play this video"].frame.minY, "the message covers the title")
    keep("player-retry")
    try FileManager.default.moveItem(at: away, to: next)
    retry.tap()
    waitForPlayback("retried episode")
  }

  /// Leaving the app pauses the video; its controls must be there on return.
  func testControlsReturnWhenPausedFromOutside() throws {
    try launchWithFixtures(extra: [])
    open("Test Pattern")
    let close = app.buttons["Close"]
    XCTAssertTrue(close.waitForExistence(timeout: 15))
    waitForControlsToFade()
    // Home does nothing on the iPhone Duo simulator, so another app takes the screen.
    XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
    XCTAssertTrue(app.wait(for: .runningBackground, timeout: 15), "the app is still on screen")
    app.activate()
    XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 10), "the video did not pause")
    XCTAssertTrue(close.isHittable, "paused without controls")
  }

  /// Neither the fading controls nor time ticks may close a menu the person is reading.
  func testMenuStaysOpenWhilePlaying() throws {
    try launchWithFixtures(extra: [])
    open("Night Signal")
    app.buttons["Play S01E01"].tap()
    let subtitles = app.buttons["Subtitles"]
    XCTAssertTrue(subtitles.waitForExistence(timeout: 20))
    subtitles.tap()
    let off = app.buttons["Off"]
    XCTAssertTrue(off.waitForExistence(timeout: 5), "the menu did not stay open")
    XCTAssertFalse(off.waitForNonExistence(timeout: 6), "the menu closed by itself")
    off.tap()
    waitForControlsToFade()
  }

  /// The timeline runs left to right in every language, and a tap seeks to where it lands.
  func testTimelineSeeksUnderTheFingerInArabic() throws {
    try launchWithFixtures(extra: ["--keep-controls", "-AppleLanguages", "(ar)"])
    open("Test Pattern")
    let pause = app.buttons["إيقاف مؤقت"]
    XCTAssertTrue(pause.waitForExistence(timeout: 30))
    let timeline = app.sliders.firstMatch
    XCTAssertTrue(timeline.waitForExistence(timeout: 15))
    pause.tap()
    timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)).tap()
    keep("player-arabic")
    // The film lasts 20 seconds.
    let seconds = (timeline.value as? String ?? "").compactMap(\.wholeNumberValue)
      .reduce(0) { $0 * 10 + $1 }
    XCTAssertEqual(Double(seconds), 14, accuracy: 1)
    // The bar cannot be read from the hierarchy; the buttons mirror together with it.
    XCTAssertLessThan(
      app.buttons["التخطي للخلف 10 ثوانٍ"].frame.midX,
      app.buttons["التخطي للأمام 10 ثوانٍ"].frame.midX, "the playback controls are mirrored")
    let elapsed = app.staticTexts.matching(
      NSPredicate(format: "label BEGINSWITH '0:1' OR label BEGINSWITH '٠:١'")
    ).firstMatch
    XCTAssertLessThan(elapsed.frame.midX, app.frame.midX, "the timeline is mirrored")
  }

  func testFolderDisconnectsFromItsVisibleButton() throws {
    try launchWithFixtures()
    XCTAssertTrue(row("Night Signal").waitForExistence(timeout: 15))
    app.buttons.matching(
      NSPredicate(format: "label == 'Folders' AND identifier != 'folderPicker'")
    ).firstMatch.tap()
    let disconnect = app.buttons["Disconnect"].firstMatch
    XCTAssertTrue(disconnect.waitForExistence(timeout: 5), "no visible way to disconnect")
    keep("folders")
    disconnect.tap()
    let question = app.staticTexts.matching(
      NSPredicate(format: "label BEGINSWITH 'Disconnect ' AND label ENDSWITH '?'")
    ).firstMatch
    XCTAssertTrue(question.waitForExistence(timeout: 5), "disconnecting did not ask first")
    keep("disconnect-confirmation")
    // The confirmation's button comes after the row's.
    app.buttons.matching(identifier: "Disconnect").allElementsBoundByIndex.last?.tap()
    XCTAssertTrue(disconnect.waitForNonExistence(timeout: 5), "the folder is still connected")
  }

  /// Capture with the original flights from scripts/make-story.py, without catalog lookups.
  func testStoreStory() throws {
    guard let folder = ProcessInfo.processInfo.environment["FOLDERFRAME_STORY"] else {
      throw XCTSkip("Set TEST_RUNNER_FOLDERFRAME_STORY to the generated story folder.")
    }
    launch(folder)
    let show = row("Sky Journal")
    XCTAssertTrue(show.waitForExistence(timeout: 15))
    show.tap()
    app.buttons["Play S01E01"].tap()
    waitForPlayback("First Light")
    app.buttons["Next episode"].tap()
    _ = app.buttons["Subtitles"].waitForExistence(timeout: 20)
    waitForPlayback("Above the Pines")
    for _ in 0..<3 { app.buttons["Forward 10 seconds"].tap() }
    app.buttons["Pause"].tap()
    keep("03-playback")
    app.buttons["Subtitles"].tap()
    let off = app.buttons["Off"]
    _ = off.waitForExistence(timeout: 5)
    keep("subtitle-menu")
    off.tap()
    app.buttons["Close"].tap()
    _ = app.buttons["Resume S01E02"].waitForExistence(timeout: 5)
    keep("02-seasons")
    app.buttons["BackButton"].tap()
    app.buttons["folderPicker"].tap()
    app.buttons[URL(fileURLWithPath: folder).lastPathComponent].tap()
    keep("01-library")
    let film = row("Summer Drift")
    reveal(film)
    film.tap()
    waitForPlayback("Summer Drift")
    for _ in 0..<4 { app.buttons["Forward 10 seconds"].tap() }
    app.buttons["Close"].tap()
    keep("04-continue")
    row("Above the Pines").tap()
    waitForPlayback("Resumed episode")
    app.buttons["Close"].tap()
  }

  func testEpisodeAndMoviePlayThroughVLC() throws {
    let folder = try launchWithFixtures().lastPathComponent
    let show = row("Night Signal")
    XCTAssertTrue(show.waitForExistence(timeout: 15))
    keep("library")

    // The picker shows all videos or one connected folder's, as Foldertone's playlist menu does.
    let picker = app.buttons["folderPicker"]
    XCTAssertEqual(picker.value as? String, "All videos")
    XCTAssertLessThan(picker.frame.width, app.frame.width / 2, "the capsule is stretched")
    picker.tap()
    XCTAssertTrue(app.buttons[folder].waitForExistence(timeout: 5), "the folder is not offered")
    keep("folder-menu")
    app.buttons[folder].tap()
    XCTAssertTrue(
      picker.waitForValue(folder, timeout: 5), "the picker does not name the chosen folder")
    XCTAssertTrue(show.exists, "the folder's show is not listed")
    picker.tap()
    app.buttons["All videos"].tap()
    XCTAssertTrue(picker.waitForValue("All videos", timeout: 5))
    show.tap()

    let play = app.buttons["Play S01E01"]
    XCTAssertTrue(play.waitForExistence(timeout: 5))
    keep("show")
    play.tap()
    waitForPlayback("H.264 episode")
    XCTAssertTrue(app.buttons["Subtitles"].exists, "the sidecar .srt was not offered")
    XCTAssertTrue(app.buttons["Next episode"].exists)
    keep("player-episode")

    // Next episode marks S01E01 watched, so S01E02 becomes the show's Continue Watching pick.
    app.buttons["Next episode"].tap()
    XCTAssertTrue(
      app.staticTexts["Night Signal · S01E02"].waitForExistence(timeout: 10),
      "Next episode did not open S01E02")
    waitForPlayback("next episode")
    app.buttons["Close"].tap()
    XCTAssertTrue(row("Episode 1").waitForExistence(timeout: 5))
    keep("show-after-watching")
    app.buttons["BackButton"].tap()

    let movie = row("Test Pattern")
    reveal(movie)
    XCTAssertTrue(movie.isHittable)
    movie.tap()
    waitForPlayback("HEVC and AC-3 movie")
    keep("player-movie")
    // XCUIDevice cannot rotate the iPhone Duo simulator (iPhone19,4), whose cover screen always
    // lays out in portrait; pose it in Device Hub or with RocketSim instead.
    let canRotate =
      ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] != "iPhone19,4"
    if !canRotate {
      XCTContext.runActivity(named: "Landscape skipped: this simulator cannot rotate") { _ in }
    } else {
      XCUIDevice.shared.orientation = .landscapeLeft
      // Wait for the rotation to settle: the window is wider than tall and the timeline reachable.
      let timeline = app.sliders["Playback position"]
      let settled = NSPredicate { _, _ in
        self.app.frame.width > self.app.frame.height && timeline.isHittable
      }
      XCTAssertEqual(
        XCTWaiter.wait(
          for: [XCTNSPredicateExpectation(predicate: settled, object: nil)], timeout: 20),
        .completed, "landscape hides the timeline")
      XCTAssertTrue(app.buttons["Close"].isHittable)
      keep("player-landscape")
      XCUIDevice.shared.orientation = .portrait
    }
    app.buttons["Close"].tap()

    XCTAssertTrue(app.staticTexts["Continue Watching"].waitForExistence(timeout: 5))
    XCTAssertTrue(row("Episode 2").exists, "S01E02 is not offered to continue")
    keep("continue-watching")
  }
}

extension XCUIElement {
  func waitForValue(_ value: String, timeout: TimeInterval) -> Bool {
    let expectation = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "value == %@", value), object: self)
    return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
  }
}
