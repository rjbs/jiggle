import JiggleUI
import SwiftUI

@main
struct JiggleApp: App {
  @State private var model = AppModel()

  var body: some Scene {
    #if os(macOS)
    // One window: Window → Jiggle, or ⌘0, brings it back after it is
    // closed, without syncing afresh.
    Window("Jiggle", id: "main") {
      JiggleRootView(model: model)
    }
    .keyboardShortcut("0")
    .commands { JiggleCommands() }

    Settings {
      JiggleSettingsView(model: model)
    }
    #else
    WindowGroup {
      JiggleRootView(model: model)
    }
    .commands { JiggleCommands() }
    #endif
  }
}
