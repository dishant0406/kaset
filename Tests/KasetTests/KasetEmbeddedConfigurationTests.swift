import Testing
@testable import Kaset

@Suite("KasetEmbeddedConfiguration")
struct KasetEmbeddedConfigurationTests {
    @Test("defaults to standalone presentation")
    func defaultsToStandalonePresentation() {
        #expect(KasetEmbeddedConfiguration().presentationMode == .standalone)
    }

    @Test("side panel preset selects side panel presentation")
    func sidePanelPresetSelectsSidePanelPresentation() {
        #expect(KasetEmbeddedConfiguration.sidePanel.presentationMode == .sidePanel)
    }

    @Test("detail content inset is compact in side panel mode")
    func detailContentInsetIsCompactInSidePanelMode() {
        #expect(DetailContentLayout.horizontalInset(for: .standalone) == DetailContentLayout.horizontalInset)
        #expect(DetailContentLayout.horizontalInset(for: .sidePanel) < DetailContentLayout.horizontalInset)
    }

    @MainActor
    @Test("controller maps player state into now playing snapshot")
    func controllerMapsPlayerStateIntoNowPlayingSnapshot() {
        let controller = KasetEmbeddedController(configuration: .sidePanel)
        let song = Song(
            id: "song-1",
            title: "Track Title",
            artists: [Artist.inline(name: "Artist Name", namespace: "test")],
            album: nil,
            duration: nil,
            thumbnailURL: nil,
            videoId: "video-1"
        )
        controller.playerService.currentTrack = song
        controller.playerService.state = .playing
        controller.playerService.progress = 42
        controller.playerService.duration = 180
        controller.playerService.setQueue([song])

        controller.updateNowPlaying()
        controller.updateQueueSnapshot()

        #expect(controller.nowPlaying.title == "Track Title")
        #expect(controller.nowPlaying.subtitle == "Artist Name")
        #expect(controller.nowPlaying.isPlaying)
        #expect(controller.nowPlaying.progress == 42)
        #expect(controller.nowPlaying.duration == 180)
        #expect(controller.nowPlaying.hasActiveItem)
        #expect(controller.queueItems.count == 1)
        #expect(controller.queueItems[0].title == "Track Title")
        #expect(controller.queueItems[0].isCurrent)
    }

    @MainActor
    @Test("stopPlayback clears active item, queue, pending video, and WebView state")
    func stopPlaybackClearsActiveState() {
        let controller = KasetEmbeddedController(configuration: .sidePanel)
        let song = Song(
            id: "song-1",
            title: "Track Title",
            artists: [Artist.inline(name: "Artist Name", namespace: "test")],
            album: nil,
            duration: nil,
            thumbnailURL: nil,
            videoId: "video-1"
        )
        controller.playerService.currentTrack = song
        controller.playerService.pendingPlayVideoId = song.videoId
        controller.playerService.state = .paused
        controller.playerService.progress = 42
        controller.playerService.duration = 180
        controller.playerService.setQueue([song])
        controller.updateNowPlaying()
        controller.updateQueueSnapshot()

        controller.stopPlayback()

        #expect(controller.playerService.currentTrack == nil)
        #expect(controller.playerService.pendingPlayVideoId == nil)
        #expect(controller.playerService.queue.isEmpty)
        #expect(controller.queueItems.isEmpty)
        #expect(!controller.nowPlaying.hasActiveItem)
        #expect(controller.nowPlaying.progress == 0)
        #expect(controller.nowPlaying.duration == 0)
        #expect(!controller.shouldMountPlaybackHost)
        #expect(!controller.playerService.acceptsWebPlaybackUpdates)
    }
}
