import Darwin
import Foundation

/// A serial port opened the POSIX way, so no third-party code or driver is involved beyond
/// macOS's own (Apple ships drivers for FTDI and CH34x chips).
public final class SerialPort: WQVTransport {
    public let path: String
    private var fd: Int32 = -1

    // <sys/ttycom.h>: _IOW('t', 108, int) and _IOW('t', 107, int); macros Swift can't import.
    private static let TIOCMBIS: UInt = 0x8004_746C
    private static let TIOCMBIC: UInt = 0x8004_746B
    private static let TIOCM_DTR: Int32 = 0x0002
    private static let TIOCM_RTS: Int32 = 0x0004

    /// Opens at 115200 8N1, no flow control. DTR and RTS are raised by default: serial IR
    /// pods (Casio's included) take their power from them. `settle` gives a line-powered
    /// pod time to wake up before anything is sent.
    public init(path: String, baudRate: Int = WQV.baudRate, raiseDTR: Bool = true, raiseRTS: Bool = true,
                settle: TimeInterval = 0.3) throws {
        self.path = path
        fd = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else { throw TransportError.openFailed(path: path, errno: errno) }
        do {
            try configure(baudRate: baudRate)
            setModemLine(Self.TIOCM_DTR, raiseDTR)
            setModemLine(Self.TIOCM_RTS, raiseRTS)
        } catch {
            Darwin.close(fd)
            fd = -1
            throw error
        }
        if settle > 0 { Thread.sleep(forTimeInterval: settle) }
        discardInput()
    }

    deinit { close() }

    public func close() {
        guard fd >= 0 else { return }
        Darwin.close(fd)
        fd = -1
    }

    private func configure(baudRate: Int) throws {
        var t = termios()
        guard tcgetattr(fd, &t) == 0 else { throw TransportError.configureFailed(path: path, errno: errno) }
        cfmakeraw(&t)
        t.c_cflag |= tcflag_t(CLOCAL | CREAD)
        t.c_cflag &= ~tcflag_t(CRTSCTS | PARENB | CSTOPB | CSIZE)
        t.c_cflag |= tcflag_t(CS8)
        t.c_iflag &= ~tcflag_t(IXON | IXOFF | IXANY)
        withUnsafeMutableBytes(of: &t.c_cc) { cc in
            cc[Int(VMIN)] = 0
            cc[Int(VTIME)] = 0
        }
        cfsetspeed(&t, speed_t(baudRate))
        guard tcsetattr(fd, TCSANOW, &t) == 0 else { throw TransportError.configureFailed(path: path, errno: errno) }
    }

    /// Best effort: pseudo-terminals (used in tests) have no modem lines.
    private func setModemLine(_ bit: Int32, _ on: Bool) {
        var bits = bit
        _ = ioctl(fd, on ? Self.TIOCMBIS : Self.TIOCMBIC, &bits)
    }

    public func write(_ bytes: [UInt8]) throws {
        var offset = 0
        while offset < bytes.count {
            let n = bytes[offset...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if n > 0 {
                offset += n
            } else if n < 0 && (errno == EAGAIN || errno == EINTR) {
                var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                _ = poll(&p, 1, 100)
            } else {
                throw errno == ENXIO || errno == EIO ? TransportError.disconnected : TransportError.io(errno: errno)
            }
        }
        tcdrain(fd)
    }

    public func read(timeout: TimeInterval) throws -> [UInt8] {
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let r = poll(&p, 1, Int32(max(0, timeout * 1000).rounded(.up)))
        if r < 0 {
            if errno == EINTR { return [] }
            throw TransportError.io(errno: errno)
        }
        if r == 0 { return [] }
        if p.revents & Int16(POLLNVAL) != 0 { throw TransportError.disconnected }
        var buf = [UInt8](repeating: 0, count: 4096)
        let n = buf.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
        if n > 0 { return Array(buf.prefix(n)) }
        if n == 0 || p.revents & Int16(POLLHUP) != 0 { throw TransportError.disconnected }   // readable but empty: device gone
        if errno == EAGAIN || errno == EINTR { return [] }
        throw errno == ENXIO || errno == EIO ? TransportError.disconnected : TransportError.io(errno: errno)
    }

    public func discardInput() {
        tcflush(fd, TCIFLUSH)
    }
}
