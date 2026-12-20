#if !os(macOS) && !os(Linux) && !os(Windows)
extension AdapterDiscovery {
    static func platformPorts() -> [SerialPortInfo] { [] }
}
#endif
