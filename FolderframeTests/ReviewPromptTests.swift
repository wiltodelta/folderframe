import Foundation
import XCTest

@testable import Folderframe

final class ReviewPromptTests: XCTestCase {
  private var suiteName: String!
  private var defaults: UserDefaults!

  override func setUp() {
    super.setUp()
    suiteName = "com.wiltodelta.folderframe.tests.review.\(UUID().uuidString)"
    defaults = UserDefaults(suiteName: suiteName)!
  }

  override func tearDown() {
    defaults.removePersistentDomain(forName: suiteName)
    super.tearDown()
  }

  func testRequestsOnceAfterThresholdAndRespectsCooldownAndIsolation() {
    var now = Date(timeIntervalSince1970: 1_700_000_000)

    ReviewPrompt.recordCompletedVideo(defaults: defaults)
    XCTAssertFalse(
      ReviewPrompt.consumePromptIfEligible(
        defaults: defaults, version: "1.7.1", now: now, isolated: false))

    ReviewPrompt.recordCompletedVideo(defaults: defaults)
    XCTAssertFalse(
      ReviewPrompt.consumePromptIfEligible(
        defaults: defaults, version: "1.7.1", now: now, isolated: true))
    XCTAssertTrue(
      ReviewPrompt.consumePromptIfEligible(
        defaults: defaults, version: "1.7.1", now: now, isolated: false))

    // Same version never prompts twice.
    XCTAssertFalse(
      ReviewPrompt.consumePromptIfEligible(
        defaults: defaults, version: "1.7.1", now: now, isolated: false))

    // Newer version inside cooldown waits.
    now = now.addingTimeInterval(30 * 24 * 60 * 60)
    XCTAssertFalse(
      ReviewPrompt.consumePromptIfEligible(
        defaults: defaults, version: "1.7.2", now: now, isolated: false))

    // Newer version past cooldown prompts again.
    now = now.addingTimeInterval(61 * 24 * 60 * 60)
    XCTAssertTrue(
      ReviewPrompt.consumePromptIfEligible(
        defaults: defaults, version: "1.7.2", now: now, isolated: false))
  }
}
