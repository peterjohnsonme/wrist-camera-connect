#if os(Windows)
import Foundation
import WinSDK
import WQVKit
import WristCameraConnectCore

/// The download window, the Windows counterpart of the Mac app's download sheet: it guides
/// the user through setting up the watch, shows progress and the photos as they arrive, and
/// what happened at the end. It's modal: the main window is disabled while it's open.
final class DownloadWindow: Window {
    private enum ID {
        static let title = 200, detail = 201, combo = 202, adapterName = 203, adapterNote = 204, steps = 205
        static let progress = 206, progressLeft = 207, progressRight = 208, strip = 209, footnote = 210
        static let left = 220, secondary = 221, primary = 222
    }

    private unowned let owner: MainWindow
    private var fonts: Fonts!
    private var dpi: UINT = 96
    private var title, detail, combo, adapterName, adapterNote, steps, progress, progressLeft, progressRight: HWND?
    private var footnote, leftButton, secondaryButton, primaryButton: HWND?
    private var strip: StripView!
    private var stripCount = -1
    private var comboPorts: [String] = []

    private var leftAction: (() -> Void)?
    private var secondaryAction: (() -> Void)?
    private var primaryAction: (() -> Void)?

    init(owner: MainWindow) { self.owner = owner }

    private var state: DownloadState { owner.download }

    func open() {
        let dpi = GetDpiForWindow(owner.hwnd)
        var rc = RECT()
        GetWindowRect(owner.hwnd, &rc)
        let width = scaled(580, dpi), height = scaled(520, dpi)
        EnableWindow(owner.hwnd, false)
        create(className: "WristCameraConnectDownload", title: DownloadText.title,
               style: Win.WS_POPUP | Win.WS_CAPTION | Win.WS_SYSMENU | Win.WS_CLIPCHILDREN,
               exStyle: Win.WS_EX_DLGMODALFRAME | Win.WS_EX_CONTROLPARENT,
               x: rc.left + (rc.right - rc.left - width) / 2, y: rc.top + (rc.bottom - rc.top - height) / 3,
               width: width, height: height, parent: owner.hwnd)
        ShowWindow(hwnd, Win.SW_SHOW)
        WindowsApp.dialog = hwnd
    }

    private func build() {
        dpi = GetDpiForWindow(hwnd)
        fonts = Fonts(dpi: dpi)
        let label = Win.SS_NOPREFIX
        title = control("STATIC", style: label, parent: hwnd, id: ID.title)
        detail = control("STATIC", style: label, parent: hwnd, id: ID.detail)
        combo = control("COMBOBOX", style: Win.WS_TABSTOP | Win.CBS_DROPDOWNLIST | Win.WS_VSCROLL, parent: hwnd, id: ID.combo)
        adapterName = control("STATIC", style: label, parent: hwnd, id: ID.adapterName)
        adapterNote = control("STATIC", style: label, parent: hwnd, id: ID.adapterNote)
        steps = control("STATIC", style: label, parent: hwnd, id: ID.steps)
        progress = control("msctls_progress32", style: Win.PBS_SMOOTH, parent: hwnd, id: ID.progress)
        send(progress, Win.PBM_SETRANGE32, 0, 1000)
        progressLeft = control("STATIC", style: label, parent: hwnd, id: ID.progressLeft)
        progressRight = control("STATIC", style: label | 0x2, parent: hwnd, id: ID.progressRight)   // SS_RIGHT
        strip = StripView()
        strip.create(className: "WristCameraConnectStrip", title: "", style: Win.WS_CHILD | Win.WS_VISIBLE,
                     width: 10, height: 10, parent: hwnd, id: ID.strip)
        footnote = control("STATIC", style: label, parent: hwnd, id: ID.footnote)
        leftButton = control("BUTTON", style: Win.WS_TABSTOP | Win.BS_PUSHBUTTON, parent: hwnd, id: ID.left)
        secondaryButton = control("BUTTON", style: Win.WS_TABSTOP | Win.BS_PUSHBUTTON, parent: hwnd, id: ID.secondary)
        primaryButton = control("BUTTON", style: Win.WS_TABSTOP | Win.BS_DEFPUSHBUTTON, parent: hwnd, id: ID.primary)
        applyFonts()
        refresh()
    }

    private func applyFonts() {
        for h in [detail, combo, adapterNote, steps, progressLeft, progressRight, footnote, leftButton, secondaryButton,
                  primaryButton] {
            setFont(h, fonts.body)
        }
        setFont(title, fonts.title)
        setFont(adapterName, fonts.heading)
    }

    // MARK: State

    /// Shows the current phase of the download.
    func refresh() {
        guard hwnd != nil else { return }
        let port = owner.selectedPortInfo
        var detailText = "", footnoteText = ""
        var showAdapter = false, showSteps = false, showProgress = false, showStrip = false
        var left: (String, () -> Void)?
        var secondary: (String, () -> Void)?
        var primary: (text: String, enabled: Bool, action: () -> Void) = ("", false, {})
        let titleText: String

        switch state.phase {
        case .ready:
            if port == nil {
                titleText = DownloadText.noAdapterTitle
                detailText = DownloadText.noAdapterDetail + "\n\nYou need:\n\n"
                    + DownloadText.needs.map { "•  \($0.title)\n    \($0.detail)" }.joined(separator: "\n\n")
                footnoteText = DownloadText.updatesWhenPlugged
            } else {
                titleText = DownloadText.title
                showAdapter = true
                showSteps = true
                footnoteText = DownloadText.readOnly
            }
            secondary = ("Cancel", { [unowned self] in close(nil) })
            primary = ("Start Download", port != nil, { [unowned self] in owner.startDownload() })
        case .waiting(let secondsLeft):
            titleText = DownloadText.waitingTitle
            detailText = DownloadText.waitingDetail(secondsLeft)
            primary = (state.cancelling ? "Cancelling…" : "Cancel", !state.cancelling, { [unowned self] in owner.cancelDownload() })
        case .downloading:
            titleText = DownloadText.downloadingTitle
            showProgress = true
            showStrip = true
            footnoteText = DownloadText.keepStill
            primary = (state.cancelling ? "Cancelling…" : "Cancel", !state.cancelling, { [unowned self] in owner.cancelDownload() })
        case .finished(let n, let folder):
            titleText = DownloadText.finishedTitle(n)
            detailText = DownloadText.finishedDetail
            showStrip = true
            secondary = ("Open Folder", { Shell.openFolder(folder) })
            primary = ("Done", true, { [unowned self] in close(folder) })
        case .failed(let message, let saved, let folder):
            titleText = DownloadText.failedTitle
            detailText = DownloadText.failedDetail(message, saved: saved)
            showStrip = true
            (left, secondary, primary) = endButtons(saved: saved, folder: folder, canRetry: port != nil)
        case .cancelled(let saved, let folder):
            titleText = DownloadText.cancelledTitle
            detailText = DownloadText.cancelledDetail(saved: saved)
            showStrip = true
            (left, secondary, primary) = endButtons(saved: saved, folder: folder, canRetry: port != nil)
        }

        setText(title, titleText)
        setText(detail, detailText.crlf)
        setText(footnote, footnoteText)
        show(detail, !detailText.isEmpty)
        show(footnote, !footnoteText.isEmpty)

        // The adapter, and a choice when there's more than one.
        show(adapterName, showAdapter)
        show(adapterNote, showAdapter)
        let paths = owner.ports.map(\.path)
        if paths != comboPorts {
            comboPorts = paths
            send(combo, Win.CB_RESETCONTENT)
            for p in owner.ports { send(combo, Win.CB_ADDSTRING, text: "\(p.displayName) (\(p.path))") }
        }
        send(combo, Win.CB_SETCURSEL, WPARAM(bitPattern: Int64(comboPorts.firstIndex { $0 == owner.selectedPort } ?? -1)))
        show(combo, showAdapter && comboPorts.count > 1)
        if let port {
            setText(adapterName, port.displayName)
            setText(adapterNote, AdapterText.connection(port))
        }
        setText(steps, DownloadText.steps.enumerated().map { "\($0.offset + 1).   \($0.element)" }.joined(separator: "\n\n").crlf)
        show(steps, showSteps)

        // Progress.
        show(progress, showProgress)
        show(progressLeft, showProgress)
        show(progressRight, showProgress)
        if let p = state.progress {
            send(progress, Win.PBM_SETPOS, WPARAM(Int(p.fraction * 1000)))
            setText(progressLeft, DownloadText.photoOf(p))
            setText(progressRight, DownloadText.timeLeft(p) ?? "")
        }
        if state.arrived.count != stripCount {
            stripCount = state.arrived.count
            strip.photos = state.arrived.map { bgra($0.grey()) }
        }
        show(strip.hwnd, showStrip && !state.arrived.isEmpty)

        // Buttons.
        leftAction = left?.1
        secondaryAction = secondary?.1
        primaryAction = primary.action
        setText(leftButton, left?.0 ?? "")
        setText(secondaryButton, secondary?.0 ?? "")
        setText(primaryButton, primary.text)
        show(leftButton, left != nil)
        show(secondaryButton, secondary != nil)
        EnableWindow(primaryButton, primary.enabled)
        layout()
    }

    /// Show Log, Close and Try Again, after a download that didn't finish.
    private func endButtons(saved: Int, folder: URL?, canRetry: Bool)
        -> ((String, () -> Void)?, (String, () -> Void)?, (text: String, enabled: Bool, action: () -> Void)) {
        let log: (String, () -> Void)? = folder.map { folder in
            ("Show Log", { Shell.showInExplorer(folder.appendingPathComponent("session.log")) })
        }
        return (log,
                ("Close", { [unowned self] in close(saved > 0 ? folder : nil) }),
                ("Try Again", canRetry, { [unowned self] in owner.startDownload() }))
    }

    private func layout() {
        guard let strip, fonts != nil else { return }      // not built yet
        var rc = RECT()
        GetClientRect(hwnd, &rc)
        let s = { (v: Int) in scaled(v, self.dpi) }
        let m = s(24), w = rc.right - 2 * m
        var y = m
        func place(_ h: HWND?, _ height: Int32, gap: Int32? = nil) {
            guard IsWindowVisible(h) else { return }
            move(h, m, y, w, height)
            y += height + (gap ?? s(14))
        }
        func textOf(_ h: HWND?) -> String {
            var buffer = [WCHAR](repeating: 0, count: 2048)
            GetWindowTextW(h, &buffer, Int32(buffer.count))
            return String(decoding: buffer.prefix { $0 != 0 }, as: UTF16.self)
        }
        func fit(_ h: HWND?, _ font: HFONT?) -> Int32 { textHeight(textOf(h), width: w, font: font, hwnd: h) }

        place(title, fit(title, fonts.title), gap: s(10))
        place(detail, fit(detail, fonts.body), gap: s(18))
        if IsWindowVisible(combo) {
            move(combo, m, y, w, s(200))        // a drop-down list's height includes the open list
            y += s(36)
        }
        place(adapterName, fit(adapterName, fonts.heading), gap: s(2))
        place(adapterNote, fit(adapterNote, fonts.body), gap: s(20))
        place(steps, fit(steps, fonts.body))
        if IsWindowVisible(progress) {
            place(progress, s(14), gap: s(8))
            move(progressLeft, m, y, w / 2, s(20))
            move(progressRight, m + w / 2, y, w / 2, s(20))
            y += s(34)
        }
        place(strip.hwnd, s(84))

        let buttonHeight = s(30), buttonWidth = s(130)
        let by = rc.bottom - s(16) - buttonHeight
        move(primaryButton, rc.right - s(16) - buttonWidth, by, buttonWidth, buttonHeight)
        move(secondaryButton, rc.right - s(16) - 2 * buttonWidth - s(8), by, buttonWidth, buttonHeight)
        move(leftButton, s(16), by, buttonWidth, buttonHeight)
        let footHeight = fit(footnote, fonts.body)
        move(footnote, m, by - s(18) - footHeight, w, footHeight)
        InvalidateRect(hwnd, nil, true)
    }

    private func close(_ folder: URL?) {
        guard !state.isRunning else { return }
        let owner = self.owner
        withExtendedLifetime(self) {
            EnableWindow(owner.hwnd, true)        // before destroying, so the main window gets the focus back
            DestroyWindow(hwnd)
            owner.downloadWindowClosed(selecting: folder)
        }
    }

    private var finishedFolder: URL? {
        if case .finished(_, let folder) = state.phase { return folder }
        return nil
    }

    // MARK: Messages

    override func handle(_ msg: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT? {
        switch msg {
        case Win.WM_CREATE:
            build()
            return 0
        case Win.WM_PAINT:
            // A line above the buttons.
            var ps = PAINTSTRUCT()
            let dc = BeginPaint(hwnd, &ps)
            var rc = RECT()
            GetClientRect(hwnd, &rc)
            var bar = RECT(left: 0, top: rc.bottom - scaled(62, dpi), right: rc.right, bottom: rc.bottom)
            FillRect(dc, &bar, GetSysColorBrush(Win.COLOR_BTNFACE))
            EndPaint(hwnd, &ps)
            return 0
        case Win.WM_ACTIVATE:
            if lowWord(wParam) != Win.WA_INACTIVE { WindowsApp.dialog = hwnd }
            return nil
        case Win.WM_COMMAND:
            let id = lowWord(wParam), code = highWord(wParam)
            switch Int(id) {
            case ID.primary, Int(Win.IDOK):
                if IsWindowEnabled(primaryButton) { primaryAction?() }
            case ID.secondary: secondaryAction?()
            case ID.left: leftAction?()
            case Int(Win.IDCANCEL):
                if state.isRunning { owner.cancelDownload() } else { close(finishedFolder) }
            case ID.combo where code == Win.CBN_SELCHANGE:
                let i = Int(send(combo, Win.CB_GETCURSEL))
                if i >= 0 && i < comboPorts.count {
                    owner.selectedPort = comboPorts[i]
                    refresh()
                }
            default: break
            }
            return 0
        case Win.WM_CLOSE:
            if state.isRunning { owner.cancelDownload() } else { close(finishedFolder) }
            return 0
        case Win.WM_CTLCOLORSTATIC:
            let dc = HDC(bitPattern: Int(truncatingIfNeeded: wParam))
            let id = Int(GetDlgCtrlID(HWND(bitPattern: Int(truncatingIfNeeded: lParam))))
            let grey = [ID.detail, ID.adapterNote, ID.progressLeft, ID.progressRight, ID.footnote].contains(id)
            SetBkColor(dc, GetSysColor(Win.COLOR_WINDOW))
            SetTextColor(dc, GetSysColor(grey ? Win.COLOR_GRAYTEXT : Win.COLOR_WINDOWTEXT))
            return LRESULT(Int(bitPattern: GetSysColorBrush(Win.COLOR_WINDOW)))
        case Win.WM_DPICHANGED:
            dpi = UINT(highWord(wParam))
            fonts = Fonts(dpi: dpi)
            applyFonts()
            if let r = UnsafePointer<RECT>(bitPattern: Int(truncatingIfNeeded: lParam))?.pointee {
                SetWindowPos(hwnd, nil, r.left, r.top, r.right - r.left, r.bottom - r.top, 0x0004 | 0x0010)
            }
            layout()
            return 0
        default:
            return nil
        }
    }
}
#endif
