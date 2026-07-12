import SwiftUI

// MARK: - KasetEmbeddedConfiguration

public struct KasetEmbeddedConfiguration: Sendable {
    public var presentationMode: KasetPresentationMode

    public init(presentationMode: KasetPresentationMode = .standalone) {
        self.presentationMode = presentationMode
    }

    public static let standalone = Self(presentationMode: .standalone)
    public static let sidePanel = Self(presentationMode: .sidePanel)
}

// MARK: - KasetPresentationMode

public enum KasetPresentationMode: Sendable {
    case standalone
    case sidePanel
}

// MARK: - KasetEmbeddedView

public struct KasetEmbeddedView: View {
    private let configuration: KasetEmbeddedConfiguration
    @State private var authService = AuthService()
    @State private var webKitManager = WebKitManager.shared
    @State private var playerService = PlayerService()
    @State private var youtubePlayerService: YouTubePlayerService
    @State private var playbackArbiter: PlaybackArbiter
    @State private var sharedClient: any YTMusicClientProtocol
    @State private var sharedYouTubeClient: any YouTubeClientProtocol
    @State private var favoritesManager = FavoritesManager.shared
    @State private var sidebarPinnedItemsManager = SidebarPinnedItemsManager.shared
    @State private var likeStatusManager = SongLikeStatusManager.shared
    @State private var accountService: AccountService?
    @State private var scrobblingCoordinator: ScrobblingCoordinator
    @State private var syncedLyricsService: SyncedLyricsService
    @State private var equalizerService = EqualizerService.shared
    @State private var settings = SettingsManager.shared
    @State private var podcastsAvailabilityService = PodcastsAvailabilityService()
    @State private var searchFocusTrigger = false
    @State private var navigationSelection: NavigationItem? = SettingsManager.shared.launchNavigationItem
    @State private var youtubeNavigationSelection: YouTubeNavigationItem? = .home
    @State private var showCommandBar = false
    @State private var showWhatsNew = false
    @State private var didCompleteStartupPlaybackCleanup = false

    public init(configuration: KasetEmbeddedConfiguration = .standalone) {
        self.configuration = configuration
        Bundle.enableAppLocalizationOverride()

        let auth = AuthService()
        let webkit = WebKitManager.shared
        let player = PlayerService()
        let realClient = YTMusicClient(authService: auth, webKitManager: webkit)
        let client: YTMusicClientProtocol = UITestConfig.isUITestMode ? MockUITestYTMusicClient() : realClient

        player.setYTMusicClient(client)
        player.setAuthService(auth)
        SongLikeStatusManager.shared.setClient(client)
        PlayerService.shared = player

        let account = AccountService(ytMusicClient: client, authService: auth, webKitManager: webkit)
        realClient.brandIdProvider = { [weak account] in
            account?.currentBrandId
        }

        let realYouTubeClient = YouTubeClient(authService: auth, webKitManager: webkit)
        realYouTubeClient.brandIdProvider = { [weak account] in
            account?.currentBrandId
        }
        realYouTubeClient.accountCacheIdentityProvider = { [weak account] in
            account?.currentAccount?.cacheIdentity
        }
        let youtubeClient: YouTubeClientProtocol = UITestConfig.isUITestMode ? MockUITestYouTubeClient() : realYouTubeClient

        let youtubePlayer = YouTubePlayerService(webKitManager: webkit)
        youtubePlayer.youtubeClient = youtubeClient
        let arbiter = PlaybackArbiter(playerService: player, youtubePlayerService: youtubePlayer)

        _authService = State(initialValue: auth)
        _webKitManager = State(initialValue: webkit)
        _playerService = State(initialValue: player)
        _youtubePlayerService = State(initialValue: youtubePlayer)
        _playbackArbiter = State(initialValue: arbiter)
        _sharedClient = State(initialValue: client)
        _sharedYouTubeClient = State(initialValue: youtubeClient)
        _syncedLyricsService = State(initialValue: SyncedLyricsService(providers: [
            YTMusicSyncedProvider(client: client),
            LRCLibProvider(),
        ]))
        _accountService = State(initialValue: account)

        let lastFMService = LastFMService(credentialStore: KeychainCredentialStore())
        let mixTracklistParser = MixTracklistParser(youTubeClient: youtubeClient)
        let scrobblingCoordinator = ScrobblingCoordinator(
            playerService: player,
            services: [lastFMService],
            mixTracklistParser: mixTracklistParser
        )
        scrobblingCoordinator.restoreAuthState()
        scrobblingCoordinator.startMonitoring()
        _scrobblingCoordinator = State(initialValue: scrobblingCoordinator)
    }

    public var body: some View {
        MainWindow(
            navigationSelection: self.$navigationSelection,
            youtubeNavigationSelection: self.$youtubeNavigationSelection,
            didCompleteStartupPlaybackCleanup: self.$didCompleteStartupPlaybackCleanup,
            client: self.sharedClient,
            youtubeClient: self.sharedYouTubeClient
        )
        .id(self.settings.contentLanguage)
        .environment(\.locale, self.settings.contentLanguage.locale)
        .environment(self.authService)
        .environment(self.webKitManager)
        .environment(self.playerService)
        .environment(self.youtubePlayerService)
        .environment(self.favoritesManager)
        .environment(self.sidebarPinnedItemsManager)
        .environment(self.likeStatusManager)
        .environment(self.accountService)
        .environment(self.scrobblingCoordinator)
        .environment(self.syncedLyricsService)
        .environment(self.equalizerService)
        .environment(self.podcastsAvailabilityService)
        .environment(\.searchFocusTrigger, self.$searchFocusTrigger)
        .environment(\.navigationSelection, self.$navigationSelection)
        .environment(\.showCommandBar, self.$showCommandBar)
        .environment(\.showWhatsNew, self.$showWhatsNew)
        .environment(\.usesLegacyMacOS15UI, self.settings.useLegacyMacOS15UI)
        .environment(\.kasetPresentationMode, self.configuration.presentationMode)
        .task {
            await self.initializeSession()
        }
        .onChange(of: self.playerService.isPlaying) { _, isPlaying in
            if isPlaying {
                self.equalizerService.retryStartIfEnabled()
                self.playbackArbiter.musicDidStartPlaying()
            }
        }
        .onChange(of: self.youtubePlayerService.surfaceLocation) { _, location in
            if location == .floating {
                YouTubeVideoWindowController.shared.show(youtubePlayerService: self.youtubePlayerService, authService: self.authService)
            } else {
                YouTubeVideoWindowController.shared.close()
            }
        }
        .onChange(of: self.youtubePlayerService.popInRequest) { _, request in
            guard request != nil else { return }
            self.settings.appSource = .video
        }
        .task {
            NowPlayingManager.shared.configureYouTubeRouting(
                youtubePlayerService: self.youtubePlayerService,
                arbiter: self.playbackArbiter
            )
        }
    }

    private func initializeSession() async {
        await self.authService.checkLoginStatus()
        if !self.didCompleteStartupPlaybackCleanup {
            if self.authService.state.isLoggedIn {
                self.playerService.clearGuestPlaybackForAuthenticatedStartup()
            } else {
                self.playerService.clearPlaybackForGuestStartup()
                self.youtubePlayerService.stop()
            }
            self.didCompleteStartupPlaybackCleanup = true
        }
        await self.accountService?.fetchAccounts()
    }
}
