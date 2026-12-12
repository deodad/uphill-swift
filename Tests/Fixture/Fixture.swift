import SwiftUI
import Darwin

@main struct Fixture: App {
  init() {
    #if DELAY
    usleep(1_000_000)
    #endif
  }

  var body: some Scene {
    WindowGroup {
      Text("Trail conditions").font(.title).accessibilityIdentifier("trail")
    }
  }
}
