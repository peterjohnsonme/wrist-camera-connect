import Foundation
#if os(Windows)
import WinSDK
#elseif canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// Turns an operating system error code into words: errno on macOS and Linux,
/// GetLastError() on Windows.
enum SystemError {
    static func message(_ code: Int32) -> String {
        #if os(Windows)
        var buffer: LPWSTR?
        let flags = DWORD(FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS)
        let n = withUnsafeMutablePointer(to: &buffer) { out in
            out.withMemoryRebound(to: WCHAR.self, capacity: 1) {
                FormatMessageW(flags, nil, DWORD(bitPattern: code), 0, $0, 0, nil)
            }
        }
        guard n > 0, let buffer else { return "error \(code)" }
        defer { LocalFree(buffer) }
        let text = String(decoding: UnsafeBufferPointer(start: buffer, count: Int(n)), as: UTF16.self)
        return text.trimmingCharacters(in: .whitespacesAndNewlines) + " (\(code))"
        #else
        return String(cString: strerror(code))
        #endif
    }
}
