import SwiftUI
import UIKit

/// Whether a TV shows the stage now (the phone then shows only the controls).
@MainActor
final class TVStatus: ObservableObject {
    static let shared = TVStatus()
    @Published var connected = false
}

/// 接電視: a TV connected over AirPlay (or an HDMI adapter) gets the stage full screen —
/// background, subtitles, pitch lane and scores — while the phone stays the remote.
/// AirPlay: Control Center → 螢幕鏡像輸出 → the TV.
final class TVSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        MainActor.assumeIsolated {
            let w = UIWindow(windowScene: ws)
            let host = UIHostingController(rootView: TVStage(model: KaraokeModel.shared).preferredColorScheme(.dark))
            host.view.backgroundColor = .black
            w.rootViewController = host
            w.isHidden = false
            window = w
            TVStatus.shared.connected = true
        }
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        MainActor.assumeIsolated {
            window = nil
            TVStatus.shared.connected = false
        }
    }
}

private struct TVStage: View {
    @ObservedObject var model: KaraokeModel

    var body: some View {
        StageView(model: model)
            .ignoresSafeArea()
    }
}
