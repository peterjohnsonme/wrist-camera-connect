import AppKit
import SwiftUI

@main
struct WristCameraConnectApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    private var model: AppModel { delegate.model }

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

/// AppKit-level behaviour SwiftUI doesn't cover: reopening the window from the Dock, and not
/// quitting halfway through a download.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    /// Clicking the Dock icon with no window open brings the main window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { model.openMainWindow?() }
        return true
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// Quitting mid-download would cut the watch off and lose the photo in progress, so ask
    /// first, and if the user goes ahead, cancel cleanly (keeping every whole photo) before quitting.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let download = model.download
        guard download.isRunning else { return .terminateNow }
        model.openMainWindow?()
        let alert = NSAlert()
        alert.messageText = "A download is in progress"
        alert.informativeText = "If you quit now, the download stops. Photos that have arrived in full are kept."
        alert.addButton(withTitle: "Keep Downloading")
        alert.addButton(withTitle: "Stop and Quit")
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        download.cancel()
        Task { @MainActor in
            // The download thread saves what it has and ends politely; give it a few seconds.
            for _ in 0..<50 where download.isRunning {
                try? await Task.sleep(for: .milliseconds(100))
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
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
            Divider()
            Button("Move All Downloads to Trash…") {
                model.openMainWindow?()
                model.requestRemoval(Set(model.library.runs.map(\.id)))
            }
            .disabled(model.library.runs.isEmpty)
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
