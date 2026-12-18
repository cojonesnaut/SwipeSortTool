import AppKit
import Observation
import Sparkle

/// Where the app lives online.
enum AppLinks {
    /// The GitHub repository releases are published to, as `owner/name`. The Sparkle feed
    /// (`SUFeedURL` in Info.plist) points at the same repository.
    static let githubRepository = "cojonesnaut/SwipeSortTool"

    static var repository: URL { URL(string: "https://github.com/\(githubRepository)")! }
    static var releases: URL { repository.appending(path: "releases") }
    static var newIssue: URL { repository.appending(path: "issues/new") }
    static var license: URL { repository.appending(path: "blob/main/LICENSE") }
    static var thirdPartyNotices: URL { repository.appending(path: "blob/main/THIRD_PARTY_NOTICES.md") }
}

/// Checks for and installs new versions with Sparkle. The feed and the key updates must be
/// signed with are `SUFeedURL` and `SUPublicEDKey` in Info.plist; see RELEASING.md.
@MainActor
@Observable
final class Updater {
    static let shared = Updater()

    /// False while Sparkle is busy, so the menu item and button can't start a second check.
    private(set) var canCheckForUpdates = false

    /// Whether Sparkle looks for updates by itself. Sparkle asks on the second launch.
    private(set) var automaticallyChecksForUpdates = false

    @ObservationIgnored
    private let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
    @ObservationIgnored
    private var observations: [NSKeyValueObservation] = []

    private init() {}

    /// Call once, when the app has finished launching.
    func start() {
        controller.startUpdater()
        let updater = controller.updater
        observations = [
            updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
                let value = updater.canCheckForUpdates
                Task { @MainActor in self?.canCheckForUpdates = value }
            },
            // Sparkle changes this itself when the user answers its permission prompt.
            updater.observe(\.automaticallyChecksForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
                let value = updater.automaticallyChecksForUpdates
                Task { @MainActor in self?.automaticallyChecksForUpdates = value }
            },
        ]
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }

    func setAutomaticallyChecksForUpdates(_ on: Bool) {
        controller.updater.automaticallyChecksForUpdates = on
        automaticallyChecksForUpdates = on
    }
}
