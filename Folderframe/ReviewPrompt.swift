import Foundation

/// Decides when Folderframe should ask iOS to show an App Store rating prompt.
enum ReviewPrompt {
  static let threshold = 2
  static let cooldown: TimeInterval = 90 * 24 * 60 * 60

  private static let countKey = "reviewPromptCompletedVideos"
  private static let lastVersionKey = "reviewPromptLastVersion"
  private static let lastDateKey = "reviewPromptLastDate"

  static var currentVersion: String {
    Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
  }

  static func recordCompletedVideo(defaults: UserDefaults = Storage.defaults) {
    let completed = defaults.integer(forKey: countKey)
    guard completed < threshold else { return }
    defaults.set(completed + 1, forKey: countKey)
  }

  static func consumePromptIfEligible(
    defaults: UserDefaults = Storage.defaults,
    version: String = currentVersion,
    now: Date = Date(),
    isolated: Bool = Storage.isolated
  ) -> Bool {
    guard !isolated, !version.isEmpty else { return false }
    guard defaults.integer(forKey: countKey) >= threshold else { return false }
    if defaults.string(forKey: lastVersionKey) == version { return false }
    if let lastDate = defaults.object(forKey: lastDateKey) as? Date,
      now.timeIntervalSince(lastDate) < cooldown
    {
      return false
    }
    defaults.set(version, forKey: lastVersionKey)
    defaults.set(now, forKey: lastDateKey)
    return true
  }
}
