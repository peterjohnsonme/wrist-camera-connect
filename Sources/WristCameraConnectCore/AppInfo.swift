import Foundation

public enum AppInfo {
    /// Display name, used everywhere the user sees the app's name.
    public static let name = "Wrist Camera Connect"
    /// The folder under Pictures where downloads go.
    public static let shortName = "Wrist Camera Connect"
    /// Read by scripts/build-macos-app.sh and scripts/build-windows-app.ps1.
    public static let version = "0.2.1"
    public static let build = 5
    /// The watch gives up after about two minutes.
    public static let helloWait: TimeInterval = 120
    /// Every file we hand out is a PNG at 10x (1200 x 1200): lossless, so the 16 greys and
    /// hard pixel edges survive, and big enough that other apps never smooth it into a blur.
    /// The exact 120 x 120 data is always kept in dump.bin.
    public static let exportScale = 10

    /// What the computer is called in messages.
    public static var computer: String {
        #if os(macOS)
        return "Mac"
        #else
        return "PC"
        #endif
    }

    /// The system's file browser.
    public static var fileBrowser: String {
        #if os(macOS)
        return "Finder"
        #else
        return "File Explorer"
        #endif
    }
}
