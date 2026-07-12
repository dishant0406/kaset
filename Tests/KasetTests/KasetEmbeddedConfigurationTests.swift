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
}
