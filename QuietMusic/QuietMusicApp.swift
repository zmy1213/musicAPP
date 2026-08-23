import SwiftUI
import UIKit

final class QuietMusicAppDelegate: NSObject, UIApplicationDelegate {
    static var current: QuietMusicAppDelegate?
    var backgroundSessionCompletionHandler: (() -> Void)?
    private var supportedOrientations: UIInterfaceOrientationMask = .portrait

    override init() {
        super.init()
        Self.current = self
    }

    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        backgroundSessionCompletionHandler = completionHandler
    }

    func finishBackgroundDownloadEvents() {
        let completion = backgroundSessionCompletionHandler
        backgroundSessionCompletionHandler = nil
        completion?()
    }

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        supportedOrientations
    }

    func setMVPlaybackOrientation(landscape: Bool) {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        supportedOrientations = landscape ? .landscape : .portrait
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })
        else { return }
        scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        let preferences = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: supportedOrientations)
        scene.requestGeometryUpdate(preferences) { error in
            print("MV orientation update failed: \(error.localizedDescription)")
        }
    }
}

@main
struct QuietMusicApp: App {
    @UIApplicationDelegateAdaptor(QuietMusicAppDelegate.self) private var appDelegate
    @StateObject private var library = MusicLibrary()
    @StateObject private var player = PlayerController()
    @StateObject private var bilibiliSession = BilibiliSession()
    @StateObject private var settings = AppSettings()
    @StateObject private var downloads = DownloadManager()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(bilibiliSession)
                .environmentObject(settings)
                .environmentObject(downloads)
                .preferredColorScheme(settings.preferredColorScheme)
                .task {
                    await library.load()
                    player.connect(to: library)
                    downloads.connect(to: library)
                    await bilibiliSession.refreshLoginState()
                    await library.scanWatchedFolder()
                }
        }
    }

}
