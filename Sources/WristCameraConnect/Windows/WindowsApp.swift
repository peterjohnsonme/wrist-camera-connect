#if os(Windows)
import Foundation
import WinSDK
import WQVKit
import WristCameraConnectCore

/// The Windows app: one main window, a download window, and two text windows, all on the
/// process's main thread. The download itself runs on its own thread (DownloadJob) and posts
/// its updates back to the main window.
enum WindowsApp {
    nonisolated(unsafe) static var main: MainWindow!
    /// The window keyboard navigation (Tab, Enter, Esc) currently applies to.
    nonisolated(unsafe) static var dialog: HWND?

    static var libraryRoot: URL {
        (Shell.knownFolder(Shell.pictures)
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures", isDirectory: true))
            .appendingPathComponent(AppInfo.shortName, isDirectory: true)
    }

    /// %LOCALAPPDATA%\Wrist Camera Connect
    static var dataFolder: URL {
        (Shell.knownFolder(Shell.localAppData) ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent(AppInfo.shortName, isDirectory: true)
    }

    static func run() {
        _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT(bitPattern: -4))   // per-monitor v2
        enableVisualStyles()
        var icc = INITCOMMONCONTROLSEX()
        icc.dwSize = DWORD(MemoryLayout<INITCOMMONCONTROLSEX>.size)
        icc.dwICC = Win.ICC_LISTVIEW_CLASSES | Win.ICC_BAR_CLASSES | Win.ICC_PROGRESS_CLASS | Win.ICC_STANDARD_CLASSES
        _ = InitCommonControlsEx(&icc)

        let settings = JSONSettingsStore(url: dataFolder.appendingPathComponent("settings.json"))
        main = MainWindow(settings: settings, root: libraryRoot)
        main.open()

        var accelerators = [
            ACCEL(fVirt: Win.FVIRTKEY | Win.FCONTROL, key: WORD(UInt8(ascii: "D")), cmd: WORD(MainWindow.Command.download.rawValue)),
            ACCEL(fVirt: Win.FVIRTKEY | Win.FCONTROL | Win.FSHIFT, key: WORD(UInt8(ascii: "O")),
                  cmd: WORD(MainWindow.Command.openFolder.rawValue)),
        ]
        let table = CreateAcceleratorTableW(&accelerators, Int32(accelerators.count))
        var msg = MSG()
        while GetMessageW(&msg, nil, 0, 0) {
            if TranslateAcceleratorW(main.hwnd, table, &msg) != 0 { continue }
            if let dialog, IsDialogMessageW(dialog, &msg) { continue }
            TranslateMessage(&msg)
            DispatchMessageW(&msg)
        }
        DestroyAcceleratorTable(table)
    }

    /// Common Controls 6, for current-looking buttons, lists and progress bars. An app
    /// normally asks for it in a manifest embedded in its .exe; Swift Package Manager doesn't
    /// embed one, so the app activates the same manifest itself, as .NET's EnableVisualStyles does.
    private static func enableVisualStyles() {
        let manifest = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
          <dependency><dependentAssembly>
            <assemblyIdentity type="win32" name="Microsoft.Windows.Common-Controls" version="6.0.0.0"
              processorArchitecture="*" publicKeyToken="6595b64144ccf1df" language="*"/>
          </dependentAssembly></dependency>
        </assembly>
        """
        let url = dataFolder.appendingPathComponent("CommonControls6.manifest")
        do {
            try FileManager.default.createDirectory(at: dataFolder, withIntermediateDirectories: true)
            if (try? String(contentsOf: url, encoding: .utf8)) != manifest {
                try manifest.write(to: url, atomically: true, encoding: .utf8)
            }
        } catch {
            return
        }
        url.nativePath.withWide { path in
            var ctx = ACTCTXW()
            ctx.cbSize = ULONG(MemoryLayout<ACTCTXW>.size)
            ctx.lpSource = path
            guard let handle = CreateActCtxW(&ctx), handle != INVALID_HANDLE_VALUE else { return }
            var cookie: ULONG_PTR = 0
            _ = ActivateActCtx(handle, &cookie)          // for the life of the process
        }
    }
}
#endif
