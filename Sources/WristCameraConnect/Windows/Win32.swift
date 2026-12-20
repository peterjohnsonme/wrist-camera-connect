#if os(Windows)
import Foundation
import WinSDK
import WristCameraConnectCore

// Small helpers over the Win32 API, using only Swift's WinSDK module. Constants are spelled
// out here with explicit types: Swift imports C macros with whatever integer type the macro
// happens to have, and some (anything built from casts) not at all.

enum Win {
    // Window styles
    static let WS_OVERLAPPEDWINDOW: DWORD = 0x00CF_0000
    static let WS_POPUP: DWORD = 0x8000_0000
    static let WS_CHILD: DWORD = 0x4000_0000
    static let WS_VISIBLE: DWORD = 0x1000_0000
    static let WS_DISABLED: DWORD = 0x0800_0000
    static let WS_CLIPCHILDREN: DWORD = 0x0200_0000
    static let WS_CAPTION: DWORD = 0x00C0_0000
    static let WS_BORDER: DWORD = 0x0080_0000
    static let WS_VSCROLL: DWORD = 0x0020_0000
    static let WS_SYSMENU: DWORD = 0x0008_0000
    static let WS_THICKFRAME: DWORD = 0x0004_0000
    static let WS_TABSTOP: DWORD = 0x0001_0000
    static let WS_EX_CLIENTEDGE: DWORD = 0x0000_0200
    static let WS_EX_CONTROLPARENT: DWORD = 0x0001_0000
    static let WS_EX_DLGMODALFRAME: DWORD = 0x0000_0001

    // Control styles
    static let BS_PUSHBUTTON: DWORD = 0x0
    static let BS_DEFPUSHBUTTON: DWORD = 0x1
    static let SS_NOPREFIX: DWORD = 0x80
    static let SS_ENDELLIPSIS: DWORD = 0x4000
    static let ES_MULTILINE: DWORD = 0x4
    static let ES_AUTOVSCROLL: DWORD = 0x40
    static let ES_READONLY: DWORD = 0x800
    static let LBS_NOTIFY: DWORD = 0x1
    static let LBS_NOINTEGRALHEIGHT: DWORD = 0x100
    static let CBS_DROPDOWNLIST: DWORD = 0x3
    static let LVS_ICON: DWORD = 0x0
    static let LVS_SINGLESEL: DWORD = 0x4
    static let LVS_SHOWSELALWAYS: DWORD = 0x8
    static let LVS_SHAREIMAGELISTS: DWORD = 0x40
    static let LVS_AUTOARRANGE: DWORD = 0x100
    static let LVS_EX_DOUBLEBUFFER: DWORD = 0x0001_0000
    static let PBS_SMOOTH: DWORD = 0x1

    // Messages
    static let WM_CREATE: UINT = 0x0001
    static let WM_DESTROY: UINT = 0x0002
    static let WM_SIZE: UINT = 0x0005
    static let WM_ACTIVATE: UINT = 0x0006
    static let WM_PAINT: UINT = 0x000F
    static let WM_CLOSE: UINT = 0x0010
    static let WM_ERASEBKGND: UINT = 0x0014
    static let WM_GETMINMAXINFO: UINT = 0x0024
    static let WM_SETFONT: UINT = 0x0030
    static let WM_NOTIFY: UINT = 0x004E
    static let WM_CONTEXTMENU: UINT = 0x007B
    static let WM_NCCREATE: UINT = 0x0081
    static let WM_NCDESTROY: UINT = 0x0082
    static let WM_COMMAND: UINT = 0x0111
    static let WM_TIMER: UINT = 0x0113
    static let WM_CTLCOLOREDIT: UINT = 0x0133
    static let WM_CTLCOLORLISTBOX: UINT = 0x0134
    static let WM_CTLCOLORSTATIC: UINT = 0x0138
    static let WM_DEVICECHANGE: UINT = 0x0219
    static let WM_DPICHANGED: UINT = 0x02E0
    static let WM_APP: UINT = 0x8000

    static let LB_ADDSTRING: UINT = 0x0180
    static let LB_RESETCONTENT: UINT = 0x0184
    static let LB_SETCURSEL: UINT = 0x0186
    static let LB_GETCURSEL: UINT = 0x0188
    static let LB_ITEMFROMPOINT: UINT = 0x01A9
    static let LBN_SELCHANGE: WORD = 1
    static let CB_ADDSTRING: UINT = 0x0143
    static let CB_GETCURSEL: UINT = 0x0147
    static let CB_RESETCONTENT: UINT = 0x014B
    static let CB_SETCURSEL: UINT = 0x014E
    static let CBN_SELCHANGE: WORD = 1
    static let BN_CLICKED: WORD = 0
    static let PBM_SETPOS: UINT = 0x0402
    static let PBM_SETRANGE32: UINT = 0x0406

    static let LVM_SETBKCOLOR: UINT = 0x1001
    static let LVM_SETIMAGELIST: UINT = 0x1003
    static let LVM_DELETEALLITEMS: UINT = 0x1009
    static let LVM_GETNEXTITEM: UINT = 0x100C
    static let LVM_ENSUREVISIBLE: UINT = 0x1013
    static let LVM_SETITEMSTATE: UINT = 0x102B
    static let LVM_SETICONSPACING: UINT = 0x1035
    static let LVM_SETEXTENDEDLISTVIEWSTYLE: UINT = 0x1036
    static let LVM_INSERTITEMW: UINT = 0x104D
    static let LVSIL_NORMAL: WPARAM = 0
    static let LVIF_TEXT: UINT = 0x1
    static let LVIF_IMAGE: UINT = 0x2
    static let LVIF_PARAM: UINT = 0x4
    static let LVIS_FOCUSED: UINT = 0x1
    static let LVIS_SELECTED: UINT = 0x2
    static let LVNI_SELECTED: LPARAM = 0x2

    // WM_NOTIFY codes: negative numbers in C, as UINT.
    static let NM_DBLCLK = UINT(bitPattern: -3)
    static let NM_RCLICK = UINT(bitPattern: -5)
    static let LVN_ITEMCHANGED = UINT(bitPattern: -101)
    static let LVN_GETEMPTYMARKUP = UINT(bitPattern: -187)

    // Menus, keys, show states
    static let MF_STRING: UINT = 0x0
    static let MF_GRAYED: UINT = 0x1
    static let MF_POPUP: UINT = 0x10
    static let MF_SEPARATOR: UINT = 0x800
    static let TPM_RIGHTBUTTON: UINT = 0x2
    static let FVIRTKEY: BYTE = 0x1
    static let FSHIFT: BYTE = 0x4
    static let FCONTROL: BYTE = 0x8
    static let SW_HIDE: Int32 = 0
    static let SW_SHOWNORMAL: Int32 = 1
    static let SW_SHOW: Int32 = 5
    static let IDOK: WORD = 1
    static let IDCANCEL: WORD = 2
    static let IDYES: Int32 = 6
    static let MB_OK: UINT = 0x0
    static let MB_YESNO: UINT = 0x4
    static let MB_ICONWARNING: UINT = 0x30
    static let MB_ICONINFORMATION: UINT = 0x40
    static let MB_DEFBUTTON2: UINT = 0x100
    static let WA_INACTIVE: WORD = 0

    // GDI and drawing
    static let COLOR_WINDOW: Int32 = 5
    static let COLOR_WINDOWTEXT: Int32 = 8
    static let COLOR_BTNFACE: Int32 = 15
    static let COLOR_GRAYTEXT: Int32 = 17
    static let TRANSPARENT: Int32 = 1
    static let COLORONCOLOR: Int32 = 3
    static let SRCCOPY: DWORD = 0x00CC_0020
    static let DIB_RGB_COLORS: UINT = 0
    static let DT_CENTER: UINT = 0x1
    static let DT_WORDBREAK: UINT = 0x10
    static let DT_CALCRECT: UINT = 0x400
    static let DT_NOPREFIX: UINT = 0x800
    static let ILC_COLOR32: UINT = 0x20
    static let SPI_GETNONCLIENTMETRICS: UINT = 0x29
    static let EMF_CENTERED: DWORD = 0x1

    // Other
    static let GWLP_USERDATA: Int32 = -21
    static let CW_USEDEFAULT = Int32.min
    static let ICC_LISTVIEW_CLASSES: DWORD = 0x1
    static let ICC_BAR_CLASSES: DWORD = 0x4
    static let ICC_PROGRESS_CLASS: DWORD = 0x20
    static let ICC_STANDARD_CLASSES: DWORD = 0x4000
    static let ES_CONTINUOUS: DWORD = 0x8000_0000
    static let ES_SYSTEM_REQUIRED: DWORD = 0x1
    static let FLASHW_ALL: DWORD = 0x3
    static let FLASHW_TIMERNOFG: DWORD = 0xC
    static let OFN_OVERWRITEPROMPT: DWORD = 0x2
    static let OFN_NOCHANGEDIR: DWORD = 0x8
    static let OFN_PATHMUSTEXIST: DWORD = 0x800
}

// MARK: - Strings

extension String {
    /// Calls `body` with a NUL-terminated UTF-16 copy, for the W versions of Windows calls.
    func withWide<R>(_ body: (UnsafePointer<WCHAR>) throws -> R) rethrows -> R {
        try withCString(encodedAs: UTF16.self, body)
    }

    /// A NUL-terminated UTF-16 copy that can be written to.
    var wide: [WCHAR] { Array(utf16) + [0] }

    /// Windows controls want CR LF line endings.
    var crlf: String { replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n") }

    init(wideBuffer buffer: UnsafePointer<WCHAR>) {
        self = String(decodingCString: buffer, as: UTF16.self)
    }
}

// MARK: - Messages and controls

@discardableResult
func send(_ hwnd: HWND?, _ msg: UINT, _ w: WPARAM = 0, _ l: LPARAM = 0) -> LRESULT {
    SendMessageW(hwnd, msg, w, l)
}

@discardableResult
func send(_ hwnd: HWND?, _ msg: UINT, _ w: WPARAM = 0, text: String) -> LRESULT {
    text.withWide { SendMessageW(hwnd, msg, w, LPARAM(Int(bitPattern: $0))) }
}

func setText(_ hwnd: HWND?, _ text: String) {
    _ = text.withWide { SetWindowTextW(hwnd, $0) }
}

func show(_ hwnd: HWND?, _ visible: Bool) {
    _ = ShowWindow(hwnd, visible ? Win.SW_SHOW : Win.SW_HIDE)
}

func lowWord(_ v: WPARAM) -> WORD { WORD(truncatingIfNeeded: v) }
func highWord(_ v: WPARAM) -> WORD { WORD(truncatingIfNeeded: v >> 16) }
func signedLow(_ v: LPARAM) -> Int32 { Int32(Int16(truncatingIfNeeded: v)) }
func signedHigh(_ v: LPARAM) -> Int32 { Int32(Int16(truncatingIfNeeded: v >> 16)) }
func makeLParam(_ low: Int32, _ high: Int32) -> LPARAM {
    LPARAM(Int32(bitPattern: UInt32(UInt16(truncatingIfNeeded: low)) | UInt32(UInt16(truncatingIfNeeded: high)) << 16))
}

func lparam<T>(_ p: UnsafeMutablePointer<T>) -> LPARAM { LPARAM(Int(bitPattern: p)) }
func rgb(_ r: Int, _ g: Int, _ b: Int) -> COLORREF { COLORREF(r | g << 8 | b << 16) }

/// Creates a child control. `id` is what WM_COMMAND reports.
func control(_ className: String, _ text: String = "", style: DWORD, exStyle: DWORD = 0,
             parent: HWND?, id: Int = 0) -> HWND? {
    className.withWide { cls in
        text.withWide { title in
            CreateWindowExW(exStyle, cls, title, Win.WS_CHILD | Win.WS_VISIBLE | style, 0, 0, 10, 10,
                            parent, HMENU(bitPattern: id), GetModuleHandleW(nil), nil)
        }
    }
}

func move(_ hwnd: HWND?, _ x: Int32, _ y: Int32, _ w: Int32, _ h: Int32) {
    _ = MoveWindow(hwnd, x, y, max(0, w), max(0, h), true)
}

func messageBox(_ owner: HWND?, _ text: String, _ flags: UINT) -> Int32 {
    AppInfo.name.withWide { caption in text.crlf.withWide { MessageBoxW(owner, $0, caption, flags) } }
}

// MARK: - Fonts and DPI

/// The fonts of one DPI: Windows' message font, and a larger semibold one for titles.
final class Fonts {
    let dpi: UINT
    let body: HFONT?
    let title: HFONT?
    let heading: HFONT?

    init(dpi: UINT) {
        self.dpi = dpi
        var metrics = NONCLIENTMETRICSW()
        metrics.cbSize = UINT(MemoryLayout<NONCLIENTMETRICSW>.size)
        _ = SystemParametersInfoForDpi(Win.SPI_GETNONCLIENTMETRICS, metrics.cbSize, &metrics, 0, dpi)
        var font = metrics.lfMessageFont
        body = CreateFontIndirectW(&font)
        var big = font
        big.lfHeight = big.lfHeight * 3 / 2
        big.lfWeight = 600
        title = CreateFontIndirectW(&big)
        var bold = font
        bold.lfWeight = 600
        heading = CreateFontIndirectW(&bold)
    }

    deinit {
        for f in [body, title, heading] { if let f { DeleteObject(HGDIOBJ(f)) } }
    }
}

func setFont(_ hwnd: HWND?, _ font: HFONT?) {
    send(hwnd, Win.WM_SETFONT, WPARAM(UInt(bitPattern: font)), 1)
}

/// Scales a size in 96-DPI pixels to `dpi`.
func scaled(_ v: Int, _ dpi: UINT) -> Int32 { Int32(v * Int(dpi) / 96) }

/// The height `text` needs at `width` in `font`, word-wrapped.
func textHeight(_ text: String, width: Int32, font: HFONT?, hwnd: HWND?) -> Int32 {
    guard !text.isEmpty else { return 0 }
    let dc = GetDC(hwnd)
    defer { ReleaseDC(hwnd, dc) }
    let old = SelectObject(dc, HGDIOBJ(font))
    defer { SelectObject(dc, old) }
    var r = RECT(left: 0, top: 0, right: width, bottom: 0)
    _ = text.crlf.withWide { DrawTextW(dc, $0, -1, &r, Win.DT_CALCRECT | Win.DT_WORDBREAK | Win.DT_NOPREFIX) }
    return r.bottom - r.top
}

// MARK: - Pixels

/// A photo's grey pixels as top-down 32-bit BGRA, the format GDI draws fastest.
func bgra(_ grey: [UInt8]) -> [UInt32] {
    grey.map { g in 0xFF00_0000 | UInt32(g) << 16 | UInt32(g) << 8 | UInt32(g) }
}

func bitmapInfo(width: Int32, height: Int32) -> BITMAPINFO {
    var info = BITMAPINFO()
    info.bmiHeader.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
    info.bmiHeader.biWidth = width
    info.bmiHeader.biHeight = -height                    // top-down
    info.bmiHeader.biPlanes = 1
    info.bmiHeader.biBitCount = 32
    info.bmiHeader.biCompression = 0                     // BI_RGB
    return info
}

/// Draws a 120 x 120 photo into `rect` with hard pixel edges (nearest neighbour).
func drawPhoto(_ pixels: [UInt32], in rect: RECT, dc: HDC?) {
    var info = bitmapInfo(width: 120, height: 120)
    _ = SetStretchBltMode(dc, Win.COLORONCOLOR)
    _ = pixels.withUnsafeBytes {
        StretchDIBits(dc, rect.left, rect.top, rect.right - rect.left, rect.bottom - rect.top,
                      0, 0, 120, 120, $0.baseAddress, &info, Win.DIB_RGB_COLORS, Win.SRCCOPY)
    }
}

/// A `size` x `size` bitmap of the photo centred on the window colour, for an image list.
func thumbnailBitmap(_ grey: [UInt8], size: Int) -> HBITMAP? {
    var info = bitmapInfo(width: Int32(size), height: Int32(size))
    var bits: UnsafeMutableRawPointer?
    guard let bitmap = CreateDIBSection(nil, &info, Win.DIB_RGB_COLORS, &bits, nil, 0), let bits else { return nil }
    let px = bits.bindMemory(to: UInt32.self, capacity: size * size)
    for y in 0..<size {
        let sy = y * 120 / size
        for x in 0..<size {
            let g = UInt32(grey[sy * 120 + x * 120 / size])
            px[y * size + x] = 0xFF00_0000 | g << 16 | g << 8 | g
        }
    }
    return bitmap
}

// MARK: - Shell

extension URL {
    /// The path as Windows writes it, C:\Users\...
    var nativePath: String {
        withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } ?? path }
            .replacingOccurrences(of: "/", with: "\\")
    }
}

enum Shell {
    static func open(_ target: String) {
        _ = "open".withWide { verb in target.withWide { ShellExecuteW(nil, verb, $0, nil, nil, Win.SW_SHOWNORMAL) } }
    }

    /// Opens File Explorer with `url` selected.
    static func showInExplorer(_ url: URL) {
        let args = "/select,\"\(url.nativePath)\""
        _ = "open".withWide { verb in
            "explorer.exe".withWide { exe in args.withWide { ShellExecuteW(nil, verb, exe, $0, nil, Win.SW_SHOWNORMAL) } }
        }
    }

    static func openFolder(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        open(url.nativePath)
    }

    /// A known folder such as Pictures, which may have been moved (to OneDrive, say).
    static func knownFolder(_ id: GUID) -> URL? {
        var id = id
        var path: PWSTR?
        guard SHGetKnownFolderPath(&id, 0, nil, &path) == 0, let path else { return nil }
        defer { CoTaskMemFree(path) }
        return URL(fileURLWithPath: String(wideBuffer: path), isDirectory: true)
    }

    static let pictures = GUID(Data1: 0x33E2_8130, Data2: 0x4E1E, Data3: 0x4676,
                               Data4: (0x83, 0x5A, 0x98, 0x39, 0x5C, 0x3B, 0xC3, 0xBB))
    static let localAppData = GUID(Data1: 0xF1B3_2785, Data2: 0x6FBA, Data3: 0x4FCF,
                                   Data4: (0x9D, 0x55, 0x7B, 0x8E, 0x7F, 0x15, 0x70, 0x91))
}

/// The Explorer look for list views (selection highlight, hover), from uxtheme.dll, which
/// Swift's WinSDK module doesn't import.
func useExplorerTheme(_ hwnd: HWND?) {
    typealias SetWindowTheme = @convention(c) (HWND?, UnsafePointer<WCHAR>?, UnsafePointer<WCHAR>?) -> HRESULT
    guard let lib = "uxtheme.dll".withWide({ LoadLibraryW($0) }),
          let proc = GetProcAddress(lib, "SetWindowTheme") else { return }
    let fn = unsafeBitCast(proc, to: SetWindowTheme.self)
    _ = "Explorer".withWide { fn(hwnd, $0, nil) }
}

// MARK: - Windows with Swift objects behind them

/// A top-level or child window whose messages go to a Swift object. Subclasses override
/// `handle`, returning nil to let Windows do its default.
class Window {
    private(set) var hwnd: HWND?

    func handle(_ msg: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT? { nil }

    /// Creates the window. The object stays alive until the window is destroyed.
    func create(className: String, title: String, style: DWORD, exStyle: DWORD = 0,
                x: Int32 = Win.CW_USEDEFAULT, y: Int32 = Win.CW_USEDEFAULT, width: Int32, height: Int32,
                parent: HWND? = nil, id: Int = 0) {
        Window.register(className)
        let me = Unmanaged.passRetained(self).toOpaque()
        _ = className.withWide { cls in
            title.withWide { t in
                CreateWindowExW(exStyle, cls, t, style, x, y, width, height, parent,
                                HMENU(bitPattern: id), GetModuleHandleW(nil), me)
            }
        }
    }

    fileprivate func attach(_ hwnd: HWND?) { self.hwnd = hwnd }
    fileprivate func detach() { hwnd = nil }

    nonisolated(unsafe) private static var registered = Set<String>()

    static func register(_ className: String) {
        guard !registered.contains(className) else { return }
        registered.insert(className)
        className.withWide { name in
            var wc = WNDCLASSEXW()
            wc.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
            wc.style = 0x3                                   // CS_HREDRAW | CS_VREDRAW
            wc.lpfnWndProc = windowProc
            wc.hInstance = GetModuleHandleW(nil)
            wc.hCursor = LoadCursorW(nil, UnsafePointer<WCHAR>(bitPattern: 32512))   // IDC_ARROW
            wc.hIcon = LoadIconW(GetModuleHandleW(nil), UnsafePointer<WCHAR>(bitPattern: 1))
                ?? LoadIconW(nil, UnsafePointer<WCHAR>(bitPattern: 32512))         // IDI_APPLICATION
            // The title bar's small icon, at its own size: the 16-pixel artwork, not a shrunk 32.
            if let small = LoadImageW(GetModuleHandleW(nil), UnsafePointer<WCHAR>(bitPattern: 1), 1,   // IMAGE_ICON
                                      GetSystemMetrics(49), GetSystemMetrics(50), 0) {         // SM_CXSMICON, SM_CYSMICON
                wc.hIconSm = HICON(OpaquePointer(small))
            }
            wc.hbrBackground = GetSysColorBrush(Win.COLOR_WINDOW)
            wc.lpszClassName = name
            _ = RegisterClassExW(&wc)
        }
    }
}

private func windowProc(_ hwnd: HWND?, _ msg: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT {
    if msg == Win.WM_NCCREATE, let cs = UnsafePointer<CREATESTRUCTW>(bitPattern: Int(lParam)),
       let me = cs.pointee.lpCreateParams {
        _ = SetWindowLongPtrW(hwnd, Win.GWLP_USERDATA, LONG_PTR(Int(bitPattern: me)))
        Unmanaged<Window>.fromOpaque(me).takeUnretainedValue().attach(hwnd)
    }
    let raw = GetWindowLongPtrW(hwnd, Win.GWLP_USERDATA)
    guard raw != 0, let ptr = UnsafeMutableRawPointer(bitPattern: Int(raw)) else {
        return DefWindowProcW(hwnd, msg, wParam, lParam)
    }
    let window = Unmanaged<Window>.fromOpaque(ptr)
    if msg == Win.WM_NCDESTROY {
        _ = SetWindowLongPtrW(hwnd, Win.GWLP_USERDATA, 0)
        window.takeUnretainedValue().detach()
        let result = DefWindowProcW(hwnd, msg, wParam, lParam)
        window.release()
        return result
    }
    return window.takeUnretainedValue().handle(msg, wParam, lParam) ?? DefWindowProcW(hwnd, msg, wParam, lParam)
}
#endif
