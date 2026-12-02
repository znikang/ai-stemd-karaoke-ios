import SwiftUI
import UIKit
import UniformTypeIdentifiers

@main
struct KaraokeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = KaraokeModel.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

/// A TV (AirPlay, HDMI adapter) gets its own scene showing just the stage (ExternalDisplay.swift).
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: nil, sessionRole: session.role)
        if session.role == .windowExternalDisplayNonInteractive {
            c.delegateClass = TVSceneDelegate.self
        }
        return c
    }
}

/// Portrait: the stage on top, the controls, then 歌單 / 曲庫 / 處理中 / Mac.
/// Landscape (and an iPad): the stage full screen; a tap brings the controls up.
struct RootView: View {
    @EnvironmentObject var model: KaraokeModel
    @StateObject private var tv = TVStatus.shared
    @State private var showLyrics = false
    @State private var showSettings = false
    @State private var showPanel = false
    @State private var overlay = false

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            Group {
                if landscape {
                    ZStack(alignment: .bottom) {
                        stage
                            .ignoresSafeArea()
                            .onTapGesture { withAnimation { overlay.toggle() } }
                        if overlay {
                            VStack(spacing: 0) {
                                HStack {
                                    Button { showPanel = true } label: { Label("點歌", systemImage: "music.note.list") }
                                    Spacer()
                                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                                    Button { withAnimation { overlay = false } } label: { Image(systemName: "xmark") }
                                }
                                .buttonStyle(.bordered)
                                .padding()
                                Spacer()
                                ControlsView(model: model, showLyrics: $showLyrics)
                                    .frame(maxWidth: 720)
                                    .clipShape(RoundedRectangle(cornerRadius: 16))
                                    .padding(.bottom)
                            }
                            .transition(.opacity)
                        }
                    }
                } else {
                    VStack(spacing: 0) {
                        stage
                            .frame(height: min(geo.size.width * 9 / 16, geo.size.height * 0.36))
                            .overlay(alignment: .topTrailing) {
                                Button { showSettings = true } label: {
                                    Image(systemName: "gearshape.fill").padding(8).background(.black.opacity(0.35), in: Circle())
                                }
                                .tint(.white)
                                .padding(8)
                            }
                        ControlsView(model: model, showLyrics: $showLyrics)
                        SongPanel(model: model)
                    }
                }
            }
        }
        .background(Theme.bg)
        .fileImporter(isPresented: $model.showPicker, allowedContentTypes: [.audio], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { model.add(urls) }
        }
        .onOpenURL { model.add([$0]) }
        .sheet(isPresented: $showLyrics) { LyricsSheet(model: model) }
        .sheet(isPresented: $showSettings) { SettingsView(model: model) }
        .sheet(isPresented: $showPanel) {
            NavigationStack {
                SongPanel(model: model)
                    .navigationTitle("點歌")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("好") { showPanel = false } } }
            }
        }
        .alert(model.message ?? "", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("好") {}
        }
    }

    /// The stage here; while a TV shows it, a note instead (the phone is the remote).
    @ViewBuilder
    private var stage: some View {
        if tv.connected {
            ZStack {
                Theme.bg
                VStack(spacing: 8) {
                    Image(systemName: "tv").font(.largeTitle)
                    Text("畫面在電視上").font(.headline)
                    Text(model.current == nil ? "點一首歌開始" : model.title).font(.subheadline).foregroundStyle(Theme.dim)
                }
                .foregroundStyle(Theme.text)
            }
        } else {
            StageView(model: model)
        }
    }
}
