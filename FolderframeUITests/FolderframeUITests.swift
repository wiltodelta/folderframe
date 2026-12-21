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
  private func launch(_ fixtures: String? = nil) {
    app = XCUIApplication()
    app.launchArguments =
      ["--isolated-storage", "--keep-controls", "-onlineMetadataEnabled", "NO"]
      + (fixtures.map { ["--library-folder", $0] } ?? [])
    app.launch()
  }

  private func launchWithFixtures() throws {
    guard let fixtures = ProcessInfo.processInfo.environment["FOLDERFRAME_FIXTURES"] else {
      throw XCTSkip("Run through scripts/check-ui.sh, which generates the video fixtures.")
    }
    launch(fixtures)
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

  /// VLC reports an unreadable file as ended; the player must say it failed, not mark it watched.
  func testUnplayableVideoReportsFailure() throws {
    try launchWithFixtures()
    let broken = row("Broken Reel")
    XCTAssertTrue(broken.waitForExistence(timeout: 15))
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
    try launchWithFixtures()
    let show = row("Night Signal")
    XCTAssertTrue(show.waitForExistence(timeout: 15))
    keep("library")

    // The picker shows all videos or one connected folder's, as Foldertone's playlist menu does.
    let picker = app.buttons["folderPicker"]
    XCTAssertEqual(picker.value as? String, "All videos")
    XCTAssertLessThan(picker.frame.width, app.frame.width / 2, "the capsule is stretched")
    let folder = URL(
      fileURLWithPath: ProcessInfo.processInfo.environment["FOLDERFRAME_FIXTURES"] ?? ""
    ).lastPathComponent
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
