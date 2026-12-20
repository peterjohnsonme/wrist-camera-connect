#if os(Windows)
import Foundation
import WinSDK

/// A serial port opened through the Windows communications API. FTDI, CH34x and CP210x
/// cables get their drivers from Windows Update, so nothing beyond Windows itself is involved.
public final class SerialPort: WQVTransport {
    public let path: String
    private var handle: HANDLE?
    private var readTimeout: DWORD?

    /// Opens at 115200 8N1, no flow control. DTR and RTS are raised by default: serial IR
    /// pods (Casio's included) take their power from them. `settle` gives a line-powered
    /// pod time to wake up before anything is sent. `path` is a port name such as COM3.
    public init(path: String, baudRate: Int = WQV.baudRate, raiseDTR: Bool = true, raiseRTS: Bool = true,
                settle: TimeInterval = 0.3) throws {
        self.path = path
        // The \\.\ prefix is required from COM10 up and works for every port.
        let device = path.hasPrefix(#"\\.\"#) ? path : #"\\.\"# + path
        let h = device.withWideString {
            CreateFileW($0, dword(GENERIC_READ) | dword(GENERIC_WRITE), 0, nil, dword(OPEN_EXISTING), 0, nil)
        }
        guard let h, h != INVALID_HANDLE_VALUE else {
            let e = GetLastError()
            if e == dword(ERROR_ACCESS_DENIED) || e == dword(ERROR_SHARING_VIOLATION) {
                throw TransportError.busy(path: path)
            }
            throw TransportError.openFailed(path: path, code: Int32(bitPattern: e))
        }
        handle = h
        do {
            try configure(h, baudRate: baudRate, dtr: raiseDTR, rts: raiseRTS)
        } catch {
            CloseHandle(h)
            handle = nil
            throw error
        }
        if settle > 0 { Thread.sleep(forTimeInterval: settle) }
        discardInput()
    }

    deinit { close() }

    public func close() {
        guard let h = handle else { return }
        CloseHandle(h)
        handle = nil
    }

    private func configure(_ h: HANDLE, baudRate: Int, dtr: Bool, rts: Bool) throws {
        func fail() -> TransportError { .configureFailed(path: path, code: Int32(bitPattern: GetLastError())) }
        _ = SetupComm(h, 4096, 4096)
        var dcb = DCB()
        dcb.DCBlength = DWORD(MemoryLayout<DCB>.size)
        guard GetCommState(h, &dcb) else { throw fail() }
        dcb.BaudRate = DWORD(baudRate)
        dcb.ByteSize = 8
        dcb.Parity = BYTE(truncatingIfNeeded: NOPARITY)
        dcb.StopBits = BYTE(truncatingIfNeeded: ONESTOPBIT)
        dcb.fBinary = 1
        dcb.fParity = 0
        dcb.fOutxCtsFlow = 0
        dcb.fOutxDsrFlow = 0
        dcb.fDtrControl = dword(dtr ? DTR_CONTROL_ENABLE : DTR_CONTROL_DISABLE)
        dcb.fDsrSensitivity = 0
        dcb.fTXContinueOnXoff = 1
        dcb.fOutX = 0
        dcb.fInX = 0
        dcb.fErrorChar = 0
        dcb.fNull = 0
        dcb.fRtsControl = dword(rts ? RTS_CONTROL_ENABLE : RTS_CONTROL_DISABLE)
        dcb.fAbortOnError = 0
        guard SetCommState(h, &dcb) else { throw fail() }
        _ = EscapeCommFunction(h, dword(dtr ? SETDTR : CLRDTR))
        _ = EscapeCommFunction(h, dword(rts ? SETRTS : CLRRTS))
        try setReadTimeout(0)
    }

    /// Read timeouts that make ReadFile return as soon as any byte is there, or after `ms`
    /// milliseconds with nothing (immediately when `ms` is 0). Writes give up after 2 s.
    private func setReadTimeout(_ ms: DWORD) throws {
        guard readTimeout != ms, let h = handle else { return }
        var t = COMMTIMEOUTS()
        t.ReadIntervalTimeout = DWORD.max
        t.ReadTotalTimeoutMultiplier = ms == 0 ? 0 : DWORD.max
        t.ReadTotalTimeoutConstant = ms
        t.WriteTotalTimeoutMultiplier = 0
        t.WriteTotalTimeoutConstant = 2000
        guard SetCommTimeouts(h, &t) else { throw error(GetLastError()) }
        readTimeout = ms
    }

    /// Errors that mean the adapter has gone (unplugged, or its driver stopped the port).
    private func error(_ code: DWORD) -> TransportError {
        let gone: [Int32] = [ERROR_ACCESS_DENIED, ERROR_BAD_COMMAND, ERROR_GEN_FAILURE, ERROR_DEVICE_NOT_CONNECTED,
                             ERROR_OPERATION_ABORTED, ERROR_INVALID_HANDLE, ERROR_FILE_NOT_FOUND,
                             ERROR_DEVICE_REMOVED, ERROR_NO_SUCH_DEVICE].map { Int32(truncatingIfNeeded: $0) }
        return gone.contains(Int32(bitPattern: code)) ? .disconnected : .io(code: Int32(bitPattern: code))
    }

    public func write(_ bytes: [UInt8]) throws {
        guard let h = handle else { throw TransportError.disconnected }
        var offset = 0
        while offset < bytes.count {
            var written: DWORD = 0
            let ok = bytes[offset...].withUnsafeBytes {
                WriteFile(h, $0.baseAddress, DWORD($0.count), &written, nil)
            }
            guard ok else { throw error(GetLastError()) }
            guard written > 0 else { throw TransportError.io(code: Int32(truncatingIfNeeded: ERROR_TIMEOUT)) }
            offset += Int(written)
        }
        _ = FlushFileBuffers(h)          // like tcdrain: wait until it has left the port
    }

    public func read(timeout: TimeInterval) throws -> [UInt8] {
        guard let h = handle else { throw TransportError.disconnected }
        let ms = DWORD(min(60_000, max(0, (timeout * 1000).rounded(.up))))
        try setReadTimeout(ms)
        var buf = [UInt8](repeating: 0, count: 4096)
        var n: DWORD = 0
        let ok = buf.withUnsafeMutableBytes { ReadFile(h, $0.baseAddress, DWORD($0.count), &n, nil) }
        guard ok else { throw error(GetLastError()) }
        if n > 0 { return Array(buf.prefix(Int(n))) }
        // Nothing arrived. Some drivers keep returning nothing after the adapter is pulled
        // out; asking the port for its status tells the two apart.
        var errors: DWORD = 0
        var status = COMSTAT()
        guard ClearCommError(h, &errors, &status) else { throw error(GetLastError()) }
        return []
    }

    public func discardInput() {
        guard let h = handle else { return }
        _ = PurgeComm(h, dword(PURGE_RXCLEAR))
    }
}
#endif
