import Foundation
import Combine

/// The fork never installs an official update over its separate helper and data.
@MainActor
final class UpdaterService: ObservableObject {
    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var automaticallyChecksForUpdates = false
    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {}
    func checkForUpdates() {}
}
