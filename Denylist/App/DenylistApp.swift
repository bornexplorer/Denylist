import SwiftUI

@main
struct DenylistApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    // The UI lives in an NSStatusItem popover or an AppDelegate-owned window (see AppDelegate), so
    // there are no regular scenes. The empty Settings scene's menu item is removed in Dock mode.
    var body: some Scene {
        Settings { EmptyView() }
            .commands { CommandGroup(replacing: .appSettings) {} }
    }
}
