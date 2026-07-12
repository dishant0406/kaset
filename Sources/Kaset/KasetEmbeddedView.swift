import Observation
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

// MARK: - KasetNowPlayingSnapshot

public struct KasetNowPlayingSnapshot: Equatable, Sendable {
    public var title: String
    public var subtitle: String
    public var isPlaying: Bool
    public var progress: TimeInterval
    public var duration: TimeInterval
    public var hasActiveItem: Bool

    public init(
        title: String = "Not Playing",
        subtitle: String = "Kaset",
        isPlaying: Bool = false,
        progress: TimeInterval = 0,
        duration: TimeInterval = 0,
        hasActiveItem: Bool = false
    ) {
        self.title = title
        self.subtitle = subtitle
        self.isPlaying = isPlaying
        self.progress = progress
        self.duration = duration
        self.hasActiveItem = hasActiveItem
    }
}

// MARK: - KasetQueueItemSnapshot

public struct KasetQueueItemSnapshot: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let subtitle: String
    public let durationText: String
    public let isCurrent: Bool
    public let isSuggested: Bool

    public init(
        id: UUID,
        title: String,
        subtitle: String,
        durationText: String,
        isCurrent: Bool,
        isSuggested: Bool
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.durationText = durationText
        self.isCurrent = isCurrent
        self.isSuggested = isSuggested
    }
}

// MARK: - KasetEmbeddedController

@MainActor
@Observable
public final class KasetEmbeddedController {
    public let id = UUID()
    public let configuration: KasetEmbeddedConfiguration
    public private(set) var nowPlaying = KasetNowPlayingSnapshot()
    public private(set) var queueItems: [KasetQueueItemSnapshot] = []
    public private(set) var isInitialized = false
    public var shouldMountPlaybackHost: Bool {
        self.playerService.pendingPlayVideoId != nil || self.playerService.currentTrack != nil
    }

    @ObservationIgnored private var embeddedPlaybackGeneration = 0
    @ObservationIgnored private var queuePlaybackTask: Task<Void, Never>?
    @ObservationIgnored let authService: AuthService
    @ObservationIgnored let webKitManager: WebKitManager
    @ObservationIgnored let playerService: PlayerService
    @ObservationIgnored let youtubePlayerService: YouTubePlayerService
    @ObservationIgnored let playbackArbiter: PlaybackArbiter
    @ObservationIgnored let sharedClient: any YTMusicClientProtocol
    @ObservationIgnored let sharedYouTubeClient: any YouTubeClientProtocol
    @ObservationIgnored let favoritesManager = FavoritesManager.shared
    @ObservationIgnored let sidebarPinnedItemsManager = SidebarPinnedItemsManager.shared
    @ObservationIgnored let likeStatusManager = SongLikeStatusManager.shared
    @ObservationIgnored let accountService: AccountService
    @ObservationIgnored let scrobblingCoordinator: ScrobblingCoordinator
    @ObservationIgnored let syncedLyricsService: SyncedLyricsService
    @ObservationIgnored let equalizerService = EqualizerService.shared
    @ObservationIgnored let settings = SettingsManager.shared
    @ObservationIgnored let podcastsAvailabilityService = PodcastsAvailabilityService()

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

        let syncedLyrics = SyncedLyricsService(providers: [
            YTMusicSyncedProvider(client: client),
            LRCLibProvider(),
        ])
        let lastFMService = LastFMService(credentialStore: KeychainCredentialStore())
        let mixTracklistParser = MixTracklistParser(youTubeClient: youtubeClient)
        let scrobbling = ScrobblingCoordinator(
            playerService: player,
            services: [lastFMService],
            mixTracklistParser: mixTracklistParser
        )
        scrobbling.restoreAuthState()
        scrobbling.startMonitoring()

        self.authService = auth
        self.webKitManager = webkit
        self.playerService = player
        self.youtubePlayerService = youtubePlayer
        self.playbackArbiter = arbiter
        self.sharedClient = client
        self.sharedYouTubeClient = youtubeClient
        self.accountService = account
        self.scrobblingCoordinator = scrobbling
        self.syncedLyricsService = syncedLyrics

        self.updateNowPlaying()
        self.updateQueueSnapshot()
        self.observePlayerState()
    }

    public func initializeIfNeeded() async {
        guard !self.isInitialized else { return }
        await self.authService.checkLoginStatus()
        if self.authService.state.isLoggedIn {
            self.playerService.clearGuestPlaybackForAuthenticatedStartup()
        } else {
            self.playerService.clearPlaybackForGuestStartup()
            self.youtubePlayerService.stop()
        }
        await self.accountService.fetchAccounts()
        self.isInitialized = true
        self.updateNowPlaying()
        self.updateQueueSnapshot()
    }

    public func playPause() {
        Task { @MainActor in
            await self.playerService.playPause()
            self.updateNowPlaying()
            self.updateQueueSnapshot()
        }
    }

    public func next() {
        Task { @MainActor in
            await self.playerService.next()
            self.updateNowPlaying()
            self.updateQueueSnapshot()
        }
    }

    public func previous() {
        Task { @MainActor in
            await self.playerService.previous()
            self.updateNowPlaying()
            self.updateQueueSnapshot()
        }
    }

    public func seek(to time: TimeInterval) {
        Task { @MainActor in
            await self.playerService.seek(to: time)
            self.updateNowPlaying()
            self.updateQueueSnapshot()
        }
    }

    public func playQueueItem(id: UUID) {
        guard let index = self.playerService.queueEntries.firstIndex(where: { $0.id == id }) else { return }
        let songs = self.playerService.queueEntries.map(\.song)
        self.embeddedPlaybackGeneration &+= 1
        let generation = self.embeddedPlaybackGeneration
        self.queuePlaybackTask?.cancel()
        self.queuePlaybackTask = Task { @MainActor [weak self] in
            guard let self else { return }
            guard generation == self.embeddedPlaybackGeneration else { return }
            await self.playerService.playQueue(songs, startingAt: index)
            guard !Task.isCancelled, generation == self.embeddedPlaybackGeneration else { return }
            self.updateNowPlaying()
            self.updateQueueSnapshot()
        }
    }

    public func stopPlayback() {
        self.embeddedPlaybackGeneration &+= 1
        self.queuePlaybackTask?.cancel()
        self.queuePlaybackTask = nil
        self.playerService.clearPlaybackForEmbeddedShutdown()
        self.youtubePlayerService.stop()
        SingletonPlayerWebView.shared.tearDown()
        YouTubeWatchWebView.shared.tearDown()
        VideoWindowController.shared.close()
        YouTubeVideoWindowController.shared.close()
        MiniPlayerWindowController.shared.close()
        self.updateNowPlaying()
        self.updateQueueSnapshot()
    }

    public func shutdown() {
        self.stopPlayback()
        self.scrobblingCoordinator.stopMonitoring(finalizeCurrentTrack: true)
        MiniPlayerWindowController.shared.close()
    }

    func updateNowPlaying() {
        let track = self.playerService.currentTrack
        self.nowPlaying = KasetNowPlayingSnapshot(
            title: track?.title ?? String(localized: "Not Playing"),
            subtitle: track?.artistsDisplay ?? String(localized: "Kaset"),
            isPlaying: self.playerService.isPlaying,
            progress: self.playerService.progress,
            duration: self.playerService.duration,
            hasActiveItem: track != nil
        )
    }

    func updateQueueSnapshot() {
        let currentID = self.playerService.currentQueueEntryID
        self.queueItems = self.playerService.queueEntries.map { entry in
            KasetQueueItemSnapshot(
                id: entry.id,
                title: entry.song.title,
                subtitle: entry.song.artistsDisplay,
                durationText: entry.song.durationDisplay,
                isCurrent: entry.id == currentID,
                isSuggested: entry.source == .suggested
            )
        }
    }

    private func observePlayerState() {
        withObservationTracking {
            _ = self.playerService.currentTrack?.title
            _ = self.playerService.currentTrack?.artistsDisplay
            _ = self.playerService.isPlaying
            _ = self.playerService.progress
            _ = self.playerService.duration
            _ = self.playerService.queueEntries
            _ = self.playerService.currentQueueEntryID
        } onChange: {
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.updateNowPlaying()
                self.updateQueueSnapshot()
                self.observePlayerState()
            }
        }
    }
}

// MARK: - KasetEmbeddedView

public struct KasetEmbeddedView: View {
    private let configuration: KasetEmbeddedConfiguration
    @State private var controller: KasetEmbeddedController
    @State private var searchFocusTrigger = false
    @State private var navigationSelection: NavigationItem? = SettingsManager.shared.launchNavigationItem
    @State private var youtubeNavigationSelection: YouTubeNavigationItem? = .home
    @State private var showCommandBar = false
    @State private var showWhatsNew = false
    @State private var didCompleteStartupPlaybackCleanup = false

    public init(configuration: KasetEmbeddedConfiguration = .standalone) {
        let controller = KasetEmbeddedController(configuration: configuration)
        self.configuration = configuration
        _controller = State(initialValue: controller)
    }

    public init(controller: KasetEmbeddedController, configuration: KasetEmbeddedConfiguration = .standalone) {
        self.configuration = configuration
        _controller = State(initialValue: controller)
    }

    public var body: some View {
        MainWindow(
            navigationSelection: self.$navigationSelection,
            youtubeNavigationSelection: self.$youtubeNavigationSelection,
            didCompleteStartupPlaybackCleanup: self.$didCompleteStartupPlaybackCleanup,
            client: self.controller.sharedClient,
            youtubeClient: self.controller.sharedYouTubeClient
        )
        .id(self.controller.settings.contentLanguage)
        .environment(\.locale, self.controller.settings.contentLanguage.locale)
        .environment(self.controller.authService)
        .environment(self.controller.webKitManager)
        .environment(self.controller.playerService)
        .environment(self.controller.youtubePlayerService)
        .environment(self.controller.favoritesManager)
        .environment(self.controller.sidebarPinnedItemsManager)
        .environment(self.controller.likeStatusManager)
        .environment(self.controller.accountService)
        .environment(self.controller.scrobblingCoordinator)
        .environment(self.controller.syncedLyricsService)
        .environment(self.controller.equalizerService)
        .environment(self.controller.podcastsAvailabilityService)
        .environment(\.searchFocusTrigger, self.$searchFocusTrigger)
        .environment(\.navigationSelection, self.$navigationSelection)
        .environment(\.showCommandBar, self.$showCommandBar)
        .environment(\.showWhatsNew, self.$showWhatsNew)
        .environment(\.usesLegacyMacOS15UI, self.controller.settings.useLegacyMacOS15UI)
        .environment(\.kasetPresentationMode, self.configuration.presentationMode)
        .task {
            await self.initializeSession()
        }
        .onChange(of: self.controller.playerService.isPlaying) { _, isPlaying in
            if isPlaying {
                self.controller.equalizerService.retryStartIfEnabled()
                self.controller.playbackArbiter.musicDidStartPlaying()
            }
            self.controller.updateNowPlaying()
        }
        .onChange(of: self.controller.youtubePlayerService.surfaceLocation) { _, location in
            if location == .floating {
                YouTubeVideoWindowController.shared.show(
                    youtubePlayerService: self.controller.youtubePlayerService,
                    authService: self.controller.authService
                )
            } else {
                YouTubeVideoWindowController.shared.close()
            }
        }
        .onChange(of: self.controller.youtubePlayerService.popInRequest) { _, request in
            guard request != nil else { return }
            self.controller.settings.appSource = .video
        }
        .task {
            NowPlayingManager.shared.configureYouTubeRouting(
                youtubePlayerService: self.controller.youtubePlayerService,
                arbiter: self.controller.playbackArbiter
            )
        }
    }

    private func initializeSession() async {
        await self.controller.initializeIfNeeded()
        self.didCompleteStartupPlaybackCleanup = self.controller.isInitialized
    }
}

// MARK: - KasetEmbeddedPlaybackHost

public struct KasetEmbeddedPlaybackHost: View {
    @State private var controller: KasetEmbeddedController

    public init(controller: KasetEmbeddedController) {
        _controller = State(initialValue: controller)
    }

    public var body: some View {
        @Bindable var player = self.controller.playerService

        Group {
            if let videoId = player.pendingPlayVideoId {
                PersistentPlayerView(videoId: videoId, isExpanded: false)
                    .frame(width: 1, height: 1)
                    .opacity(0)
                    .allowsHitTesting(false)
            }
        }
        .environment(self.controller.authService)
        .environment(self.controller.webKitManager)
        .environment(self.controller.playerService)
        .transaction { transaction in
            transaction.animation = nil
        }
    }
}
