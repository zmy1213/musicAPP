import Foundation
import SwiftUI

@MainActor
final class AppSettings: ObservableObject {
    @Published var theme: AppThemePreference {
        didSet { defaults.set(theme.rawValue, forKey: Keys.theme) }
    }

    @Published var sort: LibrarySort {
        didSet { defaults.set(sort.rawValue, forKey: Keys.sort) }
    }

    @Published var sortAscending: Bool {
        didSet { defaults.set(sortAscending, forKey: Keys.sortAscending) }
    }

    @Published var showsSystemNowPlaying: Bool {
        didSet { defaults.set(showsSystemNowPlaying, forKey: Keys.showsSystemNowPlaying) }
    }

    @Published var swipeDownToDismissPlayer: Bool {
        didSet { defaults.set(swipeDownToDismissPlayer, forKey: Keys.swipeDownToDismissPlayer) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        theme = AppThemePreference(
            rawValue: defaults.string(forKey: Keys.theme) ?? ""
        ) ?? .system
        sort = LibrarySort(
            rawValue: defaults.string(forKey: Keys.sort) ?? ""
        ) ?? .dateAdded
        sortAscending = defaults.object(forKey: Keys.sortAscending) as? Bool ?? false
        showsSystemNowPlaying = defaults.object(forKey: Keys.showsSystemNowPlaying) as? Bool ?? true
        swipeDownToDismissPlayer = defaults.object(forKey: Keys.swipeDownToDismissPlayer) as? Bool ?? true
    }

    var preferredColorScheme: ColorScheme? {
        switch theme {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    private enum Keys {
        static let theme = "QuietMusic.theme"
        static let sort = "QuietMusic.librarySort"
        static let sortAscending = "QuietMusic.librarySortAscending"
        static let showsSystemNowPlaying = "QuietMusic.systemNowPlayingEnabled"
        static let swipeDownToDismissPlayer = "QuietMusic.swipeDownToDismissPlayer"
    }
}
