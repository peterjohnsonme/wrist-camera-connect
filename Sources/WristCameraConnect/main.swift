// The app's entry point on every platform. The user interface is native to each system:
// SwiftUI on macOS (macOS/), Win32 on Windows (Windows/). Everything else is shared, in
// WQVKit and WristCameraConnectCore.

#if os(macOS)
WristCameraConnectApp.main()
#elseif os(Windows)
WindowsApp.run()
#else
import Foundation
FileHandle.standardError.write(Data("Wrist Camera Connect has a Mac and a Windows app. On this system, use the wqv command-line tool.\n".utf8))
exit(1)
#endif
