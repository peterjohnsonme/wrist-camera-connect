#if os(Windows)
import Foundation
import WinSDK
import WQVKit
import WristCameraConnectCore

/// Updates from the download thread, waiting for the main thread.
final class UpdateQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [DownloadUpdate] = []
    func add(_ u: DownloadUpdate) { lock.lock(); items.append(u); lock.unlock() }
    func drain() -> [DownloadUpdate] { lock.lock(); defer { items.removeAll(); lock.unlock() }; return items }
}

/// The library window: adapter status and the Download button along the top, the
/// Downloads list on the left, the photos in the middle, and the selected photo on the right.
final class MainWindow: Window {
    enum Command: Int {
        case download = 1001, openFolder, clearList, exit, adapterHelp, acknowledgements, about
        case openPhoto, exportPhoto, showPhoto, openRun, removeRun
    }

    private enum ID {
        static let dot = 100, badge = 101, help = 102, download = 103
        static let sidebar = 110, gallery = 120
        static let preview = 130, photoTitle = 131, photoDate = 132, photoInfo = 133
        static let open = 134, export = 135, show = 136, note = 137
    }

    static let updateMessage = Win.WM_APP + 1
    private static let adapterTimer: UINT_PTR = 1
    private static let quitTimer: UINT_PTR = 2

    let library: PhotoLibrary
    let settings: SettingsStore
    private(set) var ports: [SerialPortInfo] = []
    var selectedPort: String?
    private(set) var download = DownloadState()
    private let flag = CancelFlag()
    private let updates = UpdateQueue()
    private var downloadWindow: DownloadWindow?
    private var quitWhenDone = false

    private var fonts: Fonts!
    private var dpi: UINT = 96
    private var dot, badge, helpButton, downloadButton, sidebar, gallery: HWND?
    private var photoTitle, photoDate, photoInfo, openButton, exportButton, showButton, note: HWND?
    private var preview: PixelView!
    private var imageList: HIMAGELIST?

    private var sidebarRunID: String?
    private var sidebarIDs: [String?] = []
    private var shownPhotos: [LibraryPhoto] = []
    private var selectedPhotoID: String?
    private var contextRunID: String?

    init(settings: SettingsStore, root: URL) {
        self.settings = settings
        library = PhotoLibrary(root: root, settings: settings)
    }

    var selectedPortInfo: SerialPortInfo? { ports.first { $0.path == selectedPort } }

    func open() {
        let systemDPI = GetDpiForSystem()
        create(className: "WristCameraConnectMain", title: AppInfo.name,
               style: Win.WS_OVERLAPPEDWINDOW | Win.WS_CLIPCHILDREN, exStyle: Win.WS_EX_CONTROLPARENT,
               width: scaled(1180, systemDPI), height: scaled(760, systemDPI))
        ShowWindow(hwnd, Win.SW_SHOWNORMAL)
        UpdateWindow(hwnd)
        WindowsApp.dialog = hwnd
    }

    // MARK: Building

    private func build() {
        dpi = GetDpiForWindow(hwnd)
        fonts = Fonts(dpi: dpi)
        SetMenu(hwnd, makeMenu())
        let button = Win.WS_TABSTOP | Win.BS_PUSHBUTTON
        dot = control("STATIC", "●", style: Win.SS_NOPREFIX, parent: hwnd, id: ID.dot)
        badge = control("STATIC", "", style: Win.SS_NOPREFIX | Win.SS_ENDELLIPSIS, parent: hwnd, id: ID.badge)
        helpButton = control("BUTTON", "Adapter Help…", style: button, parent: hwnd, id: ID.help)
        downloadButton = control("BUTTON", "Download from Watch", style: Win.WS_TABSTOP | Win.BS_DEFPUSHBUTTON,
                                 parent: hwnd, id: ID.download)
        sidebar = control("LISTBOX", style: Win.WS_TABSTOP | Win.WS_VSCROLL | Win.LBS_NOTIFY | Win.LBS_NOINTEGRALHEIGHT,
                          exStyle: 0, parent: hwnd, id: ID.sidebar)
        gallery = control("SysListView32", style: Win.WS_TABSTOP | Win.LVS_ICON | Win.LVS_SINGLESEL | Win.LVS_SHOWSELALWAYS
                          | Win.LVS_AUTOARRANGE | Win.LVS_SHAREIMAGELISTS, parent: hwnd, id: ID.gallery)
        send(gallery, Win.LVM_SETEXTENDEDLISTVIEWSTYLE, WPARAM(Win.LVS_EX_DOUBLEBUFFER), LPARAM(Win.LVS_EX_DOUBLEBUFFER))
        useExplorerTheme(gallery)
        useExplorerTheme(sidebar)

        preview = PixelView()
        preview.create(className: "WristCameraConnectPixels", title: "", style: Win.WS_CHILD | Win.WS_VISIBLE,
                       width: 10, height: 10, parent: hwnd, id: ID.preview)
        photoTitle = control("STATIC", "", style: Win.SS_NOPREFIX | Win.SS_ENDELLIPSIS, parent: hwnd, id: ID.photoTitle)
        photoDate = control("STATIC", "", style: Win.SS_NOPREFIX, parent: hwnd, id: ID.photoDate)
        photoInfo = control("STATIC", "", style: Win.SS_NOPREFIX, parent: hwnd, id: ID.photoInfo)
        openButton = control("BUTTON", "Open", style: button, parent: hwnd, id: ID.open)
        exportButton = control("BUTTON", "Export…", style: button, parent: hwnd, id: ID.export)
        showButton = control("BUTTON", "Show in \(AppInfo.fileBrowser)", style: button, parent: hwnd, id: ID.show)
        note = control("STATIC", "Saved files are 1200 × 1200 PNGs, with every watch pixel a sharp 10 × 10 square. Export lets you choose that or the original 120 × 120.",
                       style: Win.SS_NOPREFIX, parent: hwnd, id: ID.note)
        applyFonts()
        refreshPorts()
        refreshAll()
        SetTimer(hwnd, Self.adapterTimer, 1500, nil)
    }

    private func makeMenu() -> HMENU? {
        func item(_ menu: HMENU?, _ text: String, _ cmd: Command) {
            _ = text.withWide { AppendMenuW(menu, Win.MF_STRING, UINT_PTR(cmd.rawValue), $0) }
        }
        let file = CreatePopupMenu()
        item(file, "&Download from Watch\tCtrl+D", .download)
        item(file, "Open &Photos Folder\tCtrl+Shift+O", .openFolder)
        AppendMenuW(file, Win.MF_SEPARATOR, 0, nil)
        item(file, "&Clear Downloads List", .clearList)
        AppendMenuW(file, Win.MF_SEPARATOR, 0, nil)
        item(file, "E&xit", .exit)
        let help = CreatePopupMenu()
        item(help, "&Adapter and Cable Help", .adapterHelp)
        item(help, "A&cknowledgements", .acknowledgements)
        AppendMenuW(help, Win.MF_SEPARATOR, 0, nil)
        item(help, "&About \(AppInfo.name)", .about)
        let bar = CreateMenu()
        _ = "&File".withWide { AppendMenuW(bar, Win.MF_POPUP, UINT_PTR(UInt(bitPattern: file)), $0) }
        _ = "&Help".withWide { AppendMenuW(bar, Win.MF_POPUP, UINT_PTR(UInt(bitPattern: help)), $0) }
        return bar
    }

    private func applyFonts() {
        for h in [badge, helpButton, downloadButton, sidebar, gallery, photoDate, photoInfo, openButton, exportButton,
                  showButton, note, dot] {
            setFont(h, fonts.body)
        }
        setFont(photoTitle, fonts.heading)
        rebuildThumbnails()
    }

    // MARK: Layout

    private func layout() {
        // Windows sends WM_SIZE while build() is still adding controls (SetMenu does).
        guard let preview, fonts != nil else { return }
        var rc = RECT()
        GetClientRect(hwnd, &rc)
        let s = { (v: Int) in scaled(v, self.dpi) }
        let w = rc.right, h = rc.bottom
        let top = s(48), side = s(240), details = s(300), m = s(12)
        move(dot, m, s(14), s(16), s(22))
        move(badge, m + s(18), s(16), s(220), s(20))
        move(helpButton, m + s(240), s(10), s(130), s(28))
        move(downloadButton, w - m - s(180), s(10), s(180), s(28))
        move(sidebar, 0, top, side, h - top)
        move(gallery, side, top, w - side - details, h - top)
        let x = w - details + m, cw = details - 2 * m
        var y = top + m
        move(preview.hwnd, x, y, cw, cw)
        y += cw + m
        move(photoTitle, x, y, cw, s(22)); y += s(24)
        let dateHeight = max(s(20), textHeight(windowText(photoDate), width: cw, font: fonts.body, hwnd: photoDate))
        move(photoDate, x, y, cw, dateHeight); y += dateHeight + s(8)
        move(photoInfo, x, y, cw, s(54)); y += s(60)
        for b in [openButton, exportButton, showButton] {
            move(b, x, y, cw, s(28)); y += s(34)
        }
        let noteHeight = textHeight(windowText(note), width: cw, font: fonts.body, hwnd: note)
        move(note, x, y + s(4), cw, noteHeight)
    }

    private func windowText(_ h: HWND?) -> String {
        var buffer = [WCHAR](repeating: 0, count: 1024)
        GetWindowTextW(h, &buffer, Int32(buffer.count))
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF16.self)
    }

    // MARK: Refreshing

    private func refreshAll() {
        refreshSidebar()
        refreshGallery()
        refreshDetails()
        layout()
    }

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    private static let longDateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .full
        f.timeStyle = .short
        return f
    }()

    private func refreshSidebar() {
        if let id = sidebarRunID, !library.runs.contains(where: { $0.id == id }) { sidebarRunID = nil }
        send(sidebar, Win.LB_RESETCONTENT)
        sidebarIDs = [nil] + library.runs.map(\.id)
        send(sidebar, Win.LB_ADDSTRING, text: "All Photos (\(library.unique.count))")
        for run in library.runs {
            send(sidebar, Win.LB_ADDSTRING, text: "\(Self.dateFormat.string(from: run.date)) · \(LibraryText.runSummary(run))")
        }
        let index = sidebarIDs.firstIndex(of: sidebarRunID) ?? 0
        send(sidebar, Win.LB_SETCURSEL, WPARAM(index))
    }

    private func refreshGallery() {
        let photos = library.photos(in: sidebarRunID)
        let title = sidebarRunID.flatMap { id in library.runs.first { $0.id == id } }.map { Self.dateFormat.string(from: $0.date) }
            ?? "All Photos"
        setText(hwnd, "\(title) · \(LibraryText.count(photos.count)) — \(AppInfo.name)")
        guard photos.map(\.id) != shownPhotos.map(\.id) else { return }
        shownPhotos = photos
        if let id = selectedPhotoID, !photos.contains(where: { $0.id == id }) { selectedPhotoID = nil }
        rebuildThumbnails()
    }

    /// Fills the gallery from `shownPhotos`, with thumbnails sized for the current DPI.
    private func rebuildThumbnails() {
        guard gallery != nil else { return }
        let size = Int(scaled(128, dpi))
        send(gallery, Win.LVM_DELETEALLITEMS)
        let old = imageList
        imageList = ImageList_Create(Int32(size), Int32(size), Win.ILC_COLOR32, Int32(shownPhotos.count), 16)
        send(gallery, Win.LVM_SETIMAGELIST, Win.LVSIL_NORMAL, LPARAM(Int(bitPattern: imageList)))
        if let old { ImageList_Destroy(old) }
        send(gallery, Win.LVM_SETICONSPACING, 0, makeLParam(Int32(size) + scaled(28, dpi), Int32(size) + scaled(44, dpi)))
        for (i, p) in shownPhotos.enumerated() {
            if let bmp = thumbnailBitmap(p.photo.grey(), size: size) {
                ImageList_Add(imageList, bmp, nil)
                DeleteObject(HGDIOBJ(bmp))
            }
            var text = (p.photo.date.map { Self.dateFormat.string(from: $0) } ?? "No date").wide
            text.withUnsafeMutableBufferPointer { buf in
                var item = LVITEMW()
                item.mask = Win.LVIF_TEXT | Win.LVIF_IMAGE | Win.LVIF_PARAM
                item.iItem = Int32(i)
                item.iImage = Int32(i)
                item.lParam = LPARAM(i)
                item.pszText = buf.baseAddress
                send(gallery, Win.LVM_INSERTITEMW, 0, lparam(&item))
            }
        }
        if let id = selectedPhotoID, let i = shownPhotos.firstIndex(where: { $0.id == id }) {
            var item = LVITEMW()
            item.state = Win.LVIS_SELECTED | Win.LVIS_FOCUSED
            item.stateMask = Win.LVIS_SELECTED | Win.LVIS_FOCUSED
            send(gallery, Win.LVM_SETITEMSTATE, WPARAM(i), lparam(&item))
            send(gallery, Win.LVM_ENSUREVISIBLE, WPARAM(i), 0)
        }
    }

    private var selectedPhoto: LibraryPhoto? { shownPhotos.first { $0.id == selectedPhotoID } }

    private func refreshDetails() {
        let p = selectedPhoto
        preview.pixels = p.map { bgra($0.photo.grey()) }
        if let p {
            setText(photoTitle, p.photo.name.isEmpty ? "Untitled" : p.photo.name)
            setText(photoDate, p.photo.date.map { Self.longDateFormat.string(from: $0) } ?? LibraryText.noDate)
            setText(photoInfo, "Size: \(LibraryText.size)\r\nOn watch: Photo \(p.photo.index)\r\nDownloaded: \(Self.dateFormat.string(from: p.run.date))")
        } else {
            setText(photoTitle, "No Selection")
            setText(photoDate, "Select a photo to see its details.")
            setText(photoInfo, "")
        }
        for b in [openButton, exportButton, showButton] { show(b, p != nil) }
        EnableWindow(openButton, p?.pngURL != nil)
        EnableWindow(showButton, p?.pngURL != nil)
        show(note, p != nil)
        layout()
    }

    func refreshPorts() {
        let found = AdapterDiscovery.ports().filter(\.isLikelyAdapter)
        if found != ports { ports = found }
        if selectedPort == nil || !found.contains(where: { $0.path == selectedPort }) {
            selectedPort = found.first?.path       // recommended chips sort first
        }
        setText(badge, AdapterText.badge(selectedPortInfo))
        InvalidateRect(dot, nil, true)
        downloadWindow?.refresh()
    }

    private func reloadLibrary() {
        let before = (library.runs.map(\.id), library.all.map(\.id))
        library.reload()
        if before != (library.runs.map(\.id), library.all.map(\.id)) { refreshAll() }
    }

    // MARK: Downloading

    func showDownloadWindow() {
        if let downloadWindow, let h = downloadWindow.hwnd {
            SetForegroundWindow(h)
            return
        }
        download.reset()
        let w = DownloadWindow(owner: self)
        downloadWindow = w
        w.open()
    }

    func downloadWindowClosed(selecting folder: URL?) {
        downloadWindow = nil
        download.reset()
        if let folder, library.runs.contains(where: { $0.id == folder.lastPathComponent }) {
            sidebarRunID = folder.lastPathComponent
            selectedPhotoID = nil
            refreshAll()
        }
        WindowsApp.dialog = hwnd
    }

    func startDownload() {
        guard !download.isRunning, let port = selectedPort else { return }
        flag.reset()
        download.begin()
        // Keep the PC awake while the watch talks: a sleeping PC would cut it off.
        SetThreadExecutionState(Win.ES_CONTINUOUS | Win.ES_SYSTEM_REQUIRED)
        let target = Int(bitPattern: hwnd)
        let queue = updates
        DownloadJob.start(portPath: port, root: library.root, flag: flag) { update in
            queue.add(update)
            PostMessageW(HWND(bitPattern: target), MainWindow.updateMessage, 0, 0)
        }
        downloadWindow?.refresh()
    }

    func cancelDownload() {
        download.cancelling = true
        flag.set()
        downloadWindow?.refresh()
    }

    private func applyUpdates() {
        for u in updates.drain() {
            download.apply(u)
            if u.isFinal {
                SetThreadExecutionState(Win.ES_CONTINUOUS)
                library.reload()
                refreshAll()
                if quitWhenDone {
                    DestroyWindow(hwnd)
                    return
                }
                if GetForegroundWindow() != hwnd && GetForegroundWindow() != downloadWindow?.hwnd {
                    var flash = FLASHWINFO()
                    flash.cbSize = UINT(MemoryLayout<FLASHWINFO>.size)
                    flash.hwnd = hwnd
                    flash.dwFlags = Win.FLASHW_ALL | Win.FLASHW_TIMERNOFG
                    FlashWindowEx(&flash)
                }
            }
        }
        downloadWindow?.refresh()
    }

    // MARK: Commands

    private func run(_ command: Command) {
        switch command {
        case .download: showDownloadWindow()
        case .openFolder: Shell.openFolder(library.root)
        case .clearList:
            library.clearFromList(Set(library.runs.map(\.id)))
            refreshAll()
        case .exit: SendMessageW(hwnd, Win.WM_CLOSE, 0, 0)
        case .adapterHelp: TextWindow.show(title: "Adapter and Cable Help", text: adapterHelpText(), owner: hwnd)
        case .acknowledgements: TextWindow.show(title: "Acknowledgements", text: Credits.plainText, owner: hwnd)
        case .about:
            _ = messageBox(hwnd, "\(AppInfo.name)\nVersion \(AppInfo.version) (\(AppInfo.build))\n\n\(Credits.aboutBlurb)",
                           Win.MB_OK | Win.MB_ICONINFORMATION)
        case .openPhoto: if let url = selectedPhoto?.pngURL { Shell.open(url.nativePath) }
        case .exportPhoto: if let p = selectedPhoto { export(p.photo) }
        case .showPhoto: if let url = selectedPhoto?.pngURL { Shell.showInExplorer(url) }
        case .openRun:
            if let id = contextRunID, let run = library.runs.first(where: { $0.id == id }) { Shell.openFolder(run.folder) }
        case .removeRun:
            if let id = contextRunID {
                library.clearFromList([id])
                refreshAll()
            }
        }
    }

    private func adapterHelpText() -> String {
        let port = selectedPortInfo
        var s = AdapterText.title(port) + "\n" + AdapterText.detail(port) + "\n"
        if let port { s += port.technicalSummary + "\n" }
        func section(_ title: String, _ rows: [HardwareRow]) {
            s += "\n" + title.uppercased() + "\n\n"
            for r in rows {
                let connected = port.flatMap { HardwareRow.id(for: $0.chip) } == r.id ? "  (connected)" : ""
                s += "\(r.status.rawValue): \(r.name)\(connected)\n    \(r.note)\n"
            }
        }
        section("Infrared adapter", HardwareRow.irAdapters)
        section("USB to serial (RS-232, 9-pin) cable", HardwareRow.usbChips)
        s += "\nTIPS\n\n" + AdapterText.tips.map { "• " + $0 }.joined(separator: "\n")
        return s
    }

    /// Save dialog with the size as the file type: Original (the exact 120 x 120 watch data)
    /// or Large (1200 x 1200, sharp 10 x 10 pixels). The last choice is remembered.
    private func export(_ photo: Photo) {
        var filter: [WCHAR] = []
        for name in LibraryText.exportSizes { filter += Array("PNG, \(name)".utf16) + [0] + Array("*.png".utf16) + [0] }
        filter.append(0)
        var file = [WCHAR](repeating: 0, count: 1024)
        let name = Array(photo.fileName.utf16)
        file.replaceSubrange(0..<min(name.count, 1000), with: name.prefix(1000))
        let large = settings.flag(LibraryText.exportSizeKey)
        var chosen: (path: String, index: DWORD)?
        filter.withUnsafeBufferPointer { filterPtr in
            file.withUnsafeMutableBufferPointer { filePtr in
                "png".withWide { ext in
                    var ofn = OPENFILENAMEW()
                    ofn.lStructSize = DWORD(MemoryLayout<OPENFILENAMEW>.size)
                    ofn.hwndOwner = hwnd
                    ofn.lpstrFilter = filterPtr.baseAddress
                    ofn.nFilterIndex = large ? 2 : 1
                    ofn.lpstrFile = filePtr.baseAddress
                    ofn.nMaxFile = DWORD(filePtr.count)
                    ofn.lpstrDefExt = ext
                    ofn.Flags = Win.OFN_OVERWRITEPROMPT | Win.OFN_PATHMUSTEXIST | Win.OFN_NOCHANGEDIR
                    if GetSaveFileNameW(&ofn) {
                        chosen = (String(wideBuffer: filePtr.baseAddress!), ofn.nFilterIndex)
                    }
                }
            }
        }
        guard let chosen else { return }
        let big = chosen.index == 2
        settings.setFlag(big, LibraryText.exportSizeKey)
        do {
            let url = URL(fileURLWithPath: chosen.path)
            try photo.pngData(scale: big ? AppInfo.exportScale : 1).write(to: url)
            if let date = photo.date {
                try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
            }
        } catch {
            _ = messageBox(hwnd, "Couldn't save the photo: \(error.localizedDescription)", Win.MB_OK | Win.MB_ICONWARNING)
        }
    }

    private func showMenu(_ items: [(String, Command?)], at point: POINT) {
        let menu = CreatePopupMenu()
        for (text, cmd) in items {
            if let cmd {
                _ = text.withWide { AppendMenuW(menu, Win.MF_STRING, UINT_PTR(cmd.rawValue), $0) }
            } else {
                AppendMenuW(menu, Win.MF_SEPARATOR, 0, nil)
            }
        }
        TrackPopupMenu(menu, Win.TPM_RIGHTBUTTON, point.x, point.y, 0, hwnd, nil)
        DestroyMenu(menu)
    }

    private func sidebarSelectionChanged() {
        let i = Int(send(sidebar, Win.LB_GETCURSEL))
        guard i >= 0, i < sidebarIDs.count, sidebarIDs[i] != sidebarRunID else { return }
        sidebarRunID = sidebarIDs[i]
        selectedPhotoID = nil
        refreshGallery()
        refreshDetails()
    }

    private func gallerySelectionChanged() {
        let i = Int(send(gallery, Win.LVM_GETNEXTITEM, WPARAM(bitPattern: -1), Win.LVNI_SELECTED))
        let id = i >= 0 && i < shownPhotos.count ? shownPhotos[i].id : nil
        guard id != selectedPhotoID else { return }
        selectedPhotoID = id
        refreshDetails()
    }

    // MARK: Messages

    override func handle(_ msg: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT? {
        switch msg {
        case Win.WM_CREATE:
            build()
            return 0
        case Win.WM_SIZE:
            layout()
            return 0
        case Win.WM_GETMINMAXINFO:
            if let info = UnsafeMutablePointer<MINMAXINFO>(bitPattern: Int(truncatingIfNeeded: lParam)) {
                let d = hwnd == nil ? GetDpiForSystem() : GetDpiForWindow(hwnd)
                info.pointee.ptMinTrackSize = POINT(x: scaled(860, d), y: scaled(540, d))
            }
            return 0
        case Win.WM_DPICHANGED:
            dpi = UINT(highWord(wParam))
            if let r = UnsafePointer<RECT>(bitPattern: Int(truncatingIfNeeded: lParam))?.pointee {
                SetWindowPos(hwnd, nil, r.left, r.top, r.right - r.left, r.bottom - r.top, 0x0004 | 0x0010)
            }
            fonts = Fonts(dpi: dpi)
            applyFonts()
            layout()
            return 0
        case Win.WM_ACTIVATE:
            if lowWord(wParam) != Win.WA_INACTIVE {
                WindowsApp.dialog = hwnd
                reloadLibrary()         // pick up anything changed in File Explorer
            }
            return nil
        case Win.WM_TIMER:
            if wParam == Self.adapterTimer { refreshPorts() }
            if wParam == Self.quitTimer { DestroyWindow(hwnd) }
            return 0
        case Win.WM_DEVICECHANGE:
            refreshPorts()
            return nil
        case Self.updateMessage:
            applyUpdates()
            return 0
        case Win.WM_COMMAND:
            let id = Int(lowWord(wParam)), code = highWord(wParam)
            switch id {
            case ID.download: run(.download)
            case ID.help: run(.adapterHelp)
            case ID.open: run(.openPhoto)
            case ID.export: run(.exportPhoto)
            case ID.show: run(.showPhoto)
            case ID.sidebar where code == Win.LBN_SELCHANGE: sidebarSelectionChanged()
            default: if let cmd = Command(rawValue: id) { run(cmd) }
            }
            return 0
        case Win.WM_NOTIFY:
            guard let hdr = UnsafeMutablePointer<NMHDR>(bitPattern: Int(truncatingIfNeeded: lParam)), hdr.pointee.hwndFrom == gallery else { return nil }
            switch hdr.pointee.code {
            case Win.LVN_ITEMCHANGED: gallerySelectionChanged()
            case Win.NM_DBLCLK: run(.openPhoto)
            case Win.NM_RCLICK:
                gallerySelectionChanged()
                guard selectedPhoto != nil else { return 0 }
                var pt = POINT()
                GetCursorPos(&pt)
                showMenu([("Open", .openPhoto), ("Export…", .exportPhoto), ("Show in \(AppInfo.fileBrowser)", .showPhoto)], at: pt)
            case Win.LVN_GETEMPTYMARKUP:
                let markup = UnsafeMutableRawPointer(hdr).assumingMemoryBound(to: NMLVEMPTYMARKUP.self)
                markup.pointee.dwFlags = Win.EMF_CENTERED
                let text = Array("\(LibraryText.emptyTitle)\n\n\(LibraryText.emptyDetail)".utf16.prefix(2000)) + [0]
                withUnsafeMutableBytes(of: &markup.pointee.szMarkup) { raw in
                    let out = raw.bindMemory(to: WCHAR.self)
                    for (i, c) in text.enumerated() where i < out.count { out[i] = c }
                }
                return 1
            default: break
            }
            return 0
        case Win.WM_CONTEXTMENU:
            guard HWND(bitPattern: Int(truncatingIfNeeded: wParam)) == sidebar else { return nil }
            var pt = POINT(x: signedLow(lParam), y: signedHigh(lParam))
            var local = pt
            ScreenToClient(sidebar, &local)
            let hit = send(sidebar, Win.LB_ITEMFROMPOINT, 0, makeLParam(local.x, local.y))
            let index = Int(hit & 0xFFFF)
            if hit >> 16 & 0xFFFF == 0, index < sidebarIDs.count {
                send(sidebar, Win.LB_SETCURSEL, WPARAM(index))
                sidebarSelectionChanged()
            }
            if pt.x == -1 { GetCursorPos(&pt) }
            if let id = sidebarRunID {
                contextRunID = id
                showMenu([("Open Folder", .openRun), ("Remove from List", .removeRun), ("", nil),
                          ("Clear Downloads List", .clearList)], at: pt)
            } else {
                showMenu([("Open Photos Folder", .openFolder)], at: pt)
            }
            return 0
        case Win.WM_CTLCOLORSTATIC:
            let dc = HDC(bitPattern: Int(truncatingIfNeeded: wParam))
            let id = Int(GetDlgCtrlID(HWND(bitPattern: Int(truncatingIfNeeded: lParam))))
            SetBkColor(dc, GetSysColor(Win.COLOR_WINDOW))
            switch id {
            case ID.dot:
                let port = selectedPortInfo
                SetTextColor(dc, port == nil ? GetSysColor(Win.COLOR_GRAYTEXT) : port!.isBehindHub ? rgb(230, 140, 0) : rgb(16, 160, 60))
            case ID.photoDate, ID.photoInfo, ID.note:
                SetTextColor(dc, GetSysColor(Win.COLOR_GRAYTEXT))
            default:
                SetTextColor(dc, GetSysColor(Win.COLOR_WINDOWTEXT))
            }
            return LRESULT(Int(bitPattern: GetSysColorBrush(Win.COLOR_WINDOW)))
        case Win.WM_CLOSE:
            if download.isRunning {
                let answer = messageBox(hwnd, "\(DownloadText.quitTitle)\n\n\(DownloadText.quitDetail)\n\nStop the download and quit?",
                                        Win.MB_YESNO | Win.MB_ICONWARNING | Win.MB_DEFBUTTON2)
                guard answer == Win.IDYES else { return 0 }
                quitWhenDone = true
                cancelDownload()
                // The download thread saves what it has and ends politely; give it a few seconds.
                SetTimer(hwnd, Self.quitTimer, 5000, nil)
                return 0
            }
            DestroyWindow(hwnd)
            return 0
        case Win.WM_DESTROY:
            KillTimer(hwnd, Self.adapterTimer)
            if let imageList { ImageList_Destroy(imageList) }
            PostQuitMessage(0)
            return 0
        default:
            return nil
        }
    }
}
#endif
