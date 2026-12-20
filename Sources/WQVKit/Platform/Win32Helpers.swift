#if os(Windows)
import WinSDK

/// Windows API constants come into Swift with whatever integer type the C macro had; this
/// takes the bits as a DWORD.
@inline(__always) func dword<T: BinaryInteger>(_ value: T) -> DWORD { DWORD(truncatingIfNeeded: value) }

extension String {
    /// Calls `body` with a NUL-terminated UTF-16 copy, for the W versions of Windows calls.
    func withWideString<R>(_ body: (UnsafePointer<WCHAR>) throws -> R) rethrows -> R {
        try withCString(encodedAs: UTF16.self, body)
    }

    /// A string from a UTF-16 buffer, up to its first NUL.
    init(wide buffer: [WCHAR]) {
        let end = buffer.firstIndex(of: 0) ?? buffer.endIndex
        self = String(decoding: buffer[..<end], as: UTF16.self)
    }
}
#endif
