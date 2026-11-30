import SwiftUI

@main
struct SpacectlUIApp: App {
    private let model = StacksViewModel()

    var body: some Scene {
        WindowGroup("Spacelift Stacks") {
            ContentView(model: model)
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.toggleSettings() }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(after: .sidebar) {
                Button(model.sidebarCollapsed ? "Expand Sidebar" : "Collapse Sidebar") {
                    withAnimation(.easeOut(duration: 0.14)) { model.toggleSidebar() }
                }
                .keyboardShortcut("s", modifiers: [.command, .control])
            }
            CommandGroup(after: .textEditing) {
                Button("Command Palette…") { model.togglePalette() }
                    .keyboardShortcut("k", modifiers: .command)
            }
        }
    }
}