import AppKit
import SwiftUI

@main
struct WristCameraConnectApp: App {
    @State private var model = AppModel()

    init() {
        // Also behave as a normal app when run straight from `swift run`, outside an .app bundle.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        Window(AppInfo.name, id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 860, minHeight: 540)
        }
        .defaultSize(width: 1180, height: 760)
        .commands { AppCommands(model: model) }

        Window("Acknowledgements", id: "acknowledgements") {
            AcknowledgementsView()
                .frame(minWidth: 560, minHeight: 520)
        }
        .windowResizability(.contentSize)
    }
}

struct AppCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About \(AppInfo.name)") { showAboutPanel() }
        }
        CommandGroup(replacing: .newItem) {}
        CommandGroup(after: .newItem) {
            Button("Show Photos Folder in Finder") {
                try? FileManager.default.createDirectory(at: model.library.root, withIntermediateDirectories: true)
                NSWorkspace.shared.open(model.library.root)
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .help) {
            Button("Acknowledgements") { openWindow(id: "acknowledgements") }
        }
    }

    private func showAboutPanel() {
        let credits = NSMutableAttributedString()
        let small = [NSAttributedString.Key.font: NSFont.systemFont(ofSize: 11),
                     .foregroundColor: NSColor.secondaryLabelColor]
        credits.append(NSAttributedString(string: Credits.aboutBlurb, attributes: small))
        NSApplication.shared.orderFrontStandardAboutPanel(options: [
            .applicationName: AppInfo.name,
            .credits: credits,
        ])
        NSApplication.shared.activate()
    }
}
