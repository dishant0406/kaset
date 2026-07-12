import Kaset
import SwiftUI

@main
struct KasetApp: App {
    var body: some Scene {
        Window("Kaset", id: "main") {
            KasetEmbeddedView()
        }
    }
}
