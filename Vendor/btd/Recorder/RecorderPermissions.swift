import Foundation
import Observation

/// An observable snapshot of the permission check made by this app process.
/// Refreshing never requests or changes a macOS grant.
@Observable @MainActor final class RecorderPermissions {
    private(set) var accessibilityGranted: Bool
    private(set) var deniedBrowsers: [String] = []
    private(set) var checkedAt: Date
    @ObservationIgnored private let checkAccessibility: () -> Bool

    init(checkAccessibility: @escaping () -> Bool) {
        self.checkAccessibility = checkAccessibility
        accessibilityGranted = checkAccessibility()
        checkedAt = .now
    }

    func refresh(deniedBrowsers: [String]) {
        accessibilityGranted = checkAccessibility()
        self.deniedBrowsers = deniedBrowsers.sorted()
        checkedAt = .now
    }
}
