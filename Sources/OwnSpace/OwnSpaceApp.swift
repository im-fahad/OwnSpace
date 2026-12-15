import AppKit
import SwiftUI

@main
struct OwnSpaceApp: App {
    @State private var model = AppModel()
    @AppStorage("sidebarCompact") private var sidebarCompact = false

    init() {
        // Run straight from `swift run` there is no bundle, so ask for a Dock icon and focus explicitly.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate()
    }

    var body: some Scene {
        WindowGroup("OwnSpace") {
            ContentView()
                .environment(model)
                // Wide enough for Back and the brand next to the open sidebar.
                .frame(minWidth: 920, minHeight: 580)
                .task { await model.scan() }
        }
        .defaultSize(width: 1140, height: 760)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Scan Again") { Task { await model.scan() } }
                    .keyboardShortcut("r")
                    .disabled(model.isBusy)
            }
            CommandGroup(after: .sidebar) {
                Button(sidebarCompact ? "Show Sidebar Titles" : "Show Sidebar Icons Only") {
                    sidebarCompact.toggle()
                }
                .keyboardShortcut("s", modifiers: [.command, .control])
            }
        }
    }
}
