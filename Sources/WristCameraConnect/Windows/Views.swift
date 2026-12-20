#if os(Windows)
import Foundation
import WinSDK
import WQVKit
import WristCameraConnectCore

/// A WQV photo scaled up with hard pixel edges, the way it looked on the watch.
final class PixelView: Window {
    var pixels: [UInt32]? {
        didSet { InvalidateRect(hwnd, nil, false) }
    }

    override func handle(_ msg: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT? {
        switch msg {
        case Win.WM_ERASEBKGND:
            return 1
        case Win.WM_PAINT:
            var ps = PAINTSTRUCT()
            let dc = BeginPaint(hwnd, &ps)
            var rc = RECT()
            GetClientRect(hwnd, &rc)
            if let pixels {
                drawPhoto(pixels, in: rc, dc: dc)
            } else {
                FillRect(dc, &rc, GetSysColorBrush(Win.COLOR_BTNFACE))
            }
            EndPaint(hwnd, &ps)
            return 0
        default:
            return nil
        }
    }
}

/// The photos that have arrived so far, newest on the right, as in the Mac app.
final class StripView: Window {
    var photos: [[UInt32]] = [] {
        didSet { InvalidateRect(hwnd, nil, true) }
    }

    override func handle(_ msg: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT? {
        guard msg == Win.WM_PAINT else { return nil }
        var ps = PAINTSTRUCT()
        let dc = BeginPaint(hwnd, &ps)
        var rc = RECT()
        GetClientRect(hwnd, &rc)
        FillRect(dc, &rc, GetSysColorBrush(Win.COLOR_WINDOW))
        let size = rc.bottom - rc.top, gap = size / 12
        let fit = Int((rc.right + gap) / max(1, size + gap))
        let shown = photos.suffix(fit)
        // Centre the row when it doesn't fill the width.
        var x = (rc.right - Int32(shown.count) * (size + gap) + gap) / 2
        for p in shown {
            drawPhoto(p, in: RECT(left: x, top: 0, right: x + size, bottom: size), dc: dc)
            x += size + gap
        }
        EndPaint(hwnd, &ps)
        return 0
    }
}

/// A window with read-only text: acknowledgements and adapter help.
final class TextWindow: Window {
    private var edit: HWND?
    private var fonts: Fonts?
    private let text: String

    private init(text: String) { self.text = text }

    static func show(title: String, text: String, owner: HWND?) {
        let w = TextWindow(text: text)
        let dpi = GetDpiForWindow(owner)
        var owner_rc = RECT()
        GetWindowRect(owner, &owner_rc)
        let width = scaled(600, dpi), height = scaled(560, dpi)
        w.create(className: "WristCameraConnectText", title: title,
                 style: Win.WS_OVERLAPPEDWINDOW | Win.WS_VISIBLE,
                 x: owner_rc.left + (owner_rc.right - owner_rc.left - width) / 2,
                 y: owner_rc.top + (owner_rc.bottom - owner_rc.top - height) / 2,
                 width: width, height: height, parent: owner)
    }

    override func handle(_ msg: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT? {
        switch msg {
        case Win.WM_CREATE:
            fonts = Fonts(dpi: GetDpiForWindow(hwnd))
            edit = control("EDIT", text.crlf, style: Win.WS_VSCROLL | Win.ES_MULTILINE | Win.ES_READONLY | Win.ES_AUTOVSCROLL,
                           parent: hwnd, id: 1)
            setFont(edit, fonts?.body)
            return 0
        case Win.WM_SIZE:
            var rc = RECT()
            GetClientRect(hwnd, &rc)
            let m = scaled(12, GetDpiForWindow(hwnd))
            move(edit, m, m, rc.right - 2 * m, rc.bottom - 2 * m)
            return 0
        case Win.WM_CTLCOLORSTATIC:
            // Read-only edit controls ask for static colours; keep them white.
            let dc = HDC(bitPattern: Int(truncatingIfNeeded: wParam))
            SetBkColor(dc, GetSysColor(Win.COLOR_WINDOW))
            SetTextColor(dc, GetSysColor(Win.COLOR_WINDOWTEXT))
            return LRESULT(Int(bitPattern: GetSysColorBrush(Win.COLOR_WINDOW)))
        case Win.WM_DPICHANGED:
            fonts = Fonts(dpi: UINT(highWord(wParam)))
            setFont(edit, fonts?.body)
            if let r = UnsafePointer<RECT>(bitPattern: Int(truncatingIfNeeded: lParam))?.pointee {
                SetWindowPos(hwnd, nil, r.left, r.top, r.right - r.left, r.bottom - r.top, 0x0004 | 0x0010)
            }
            return 0
        default:
            return nil
        }
    }
}
#endif
