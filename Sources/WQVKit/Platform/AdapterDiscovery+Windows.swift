#if os(Windows)
import Foundation
import WinSDK

extension AdapterDiscovery {
    /// The COM ports Windows lists as present (HARDWARE\DEVICEMAP\SERIALCOMM), matched to the
    /// USB devices that created them (SYSTEM\CurrentControlSet\Enum) for vendor and product IDs.
    /// Plain registry reads, the same data Device Manager shows. Hub depth isn't recorded
    /// there, so `hubsAbove` is nil on Windows.
    static func platformPorts() -> [SerialPortInfo] {
        let usb = usbPorts()
        return Registry.values(Registry.localMachine, #"HARDWARE\DEVICEMAP\SERIALCOMM"#).compactMap { device, port in
            guard port.uppercased().hasPrefix("COM") else { return nil }
            if let found = usb[port.uppercased()] {
                return SerialPortInfo(path: port, chip: chip(vendorID: found.vid, productID: found.pid),
                                      vendorID: found.vid, productID: found.pid, productName: found.name)
            }
            // A USB serial driver we couldn't match (its device name usually says so), or a built-in port.
            let d = device.uppercased()
            let isUSB = ["USB", "VCP", "SILABSER", "CH341", "PROLIFIC"].contains { d.contains($0) }
            return SerialPortInfo(path: port, chip: isUSB ? .otherUSB : .notUSB)
        }
    }

    /// Port name -> USB IDs, from every USB and FTDI bus device with a PortName.
    private static func usbPorts() -> [String: (vid: Int?, pid: Int?, name: String?)] {
        var result: [String: (vid: Int?, pid: Int?, name: String?)] = [:]
        for bus in ["USB", "FTDIBUS"] {
            let busKey = #"SYSTEM\CurrentControlSet\Enum\"# + bus
            for hardware in Registry.subkeys(Registry.localMachine, busKey) {
                let vid = hexField("VID_", in: hardware), pid = hexField("PID_", in: hardware)
                guard vid != nil else { continue }
                for instance in Registry.subkeys(Registry.localMachine, busKey + #"\"# + hardware) {
                    let key = busKey + #"\"# + hardware + #"\"# + instance
                    guard let port = Registry.string(Registry.localMachine, key + #"\Device Parameters"#, "PortName")
                    else { continue }
                    var name = Registry.string(Registry.localMachine, key, "FriendlyName")
                    if let n = name, let r = n.range(of: " (\(port))") { name = String(n[..<r.lowerBound]) }
                    result[port.uppercased()] = (vid, pid, name)
                }
            }
        }
        return result
    }

    /// "VID_0403" in "VID_0403&PID_6001" or the FTDI bus's "VID_0403+PID_6001+A10KXYZA".
    static func hexField(_ label: String, in id: String) -> Int? {
        guard let r = id.uppercased().range(of: label) else { return nil }
        return Int(id[r.upperBound...].prefix(4), radix: 16)
    }
}

/// Read-only registry access.
enum Registry {
    nonisolated(unsafe) static let localMachine = HKEY(bitPattern: UInt(0x8000_0002))
    private static let keyRead: REGSAM = 0x20019            // KEY_READ

    private static func open(_ root: HKEY?, _ path: String) -> HKEY? {
        var key: HKEY?
        let status = path.withWideString { RegOpenKeyExW(root, $0, 0, keyRead, &key) }
        return status == ERROR_SUCCESS ? key : nil
    }

    static func subkeys(_ root: HKEY?, _ path: String) -> [String] {
        guard let key = open(root, path) else { return [] }
        defer { RegCloseKey(key) }
        var names: [String] = []
        var index: DWORD = 0
        while true {
            var buffer = [WCHAR](repeating: 0, count: 256)
            var length = DWORD(buffer.count)
            guard RegEnumKeyExW(key, index, &buffer, &length, nil, nil, nil, nil) == ERROR_SUCCESS else { break }
            names.append(String(wide: buffer))
            index += 1
        }
        return names
    }

    /// Every string value of a key, as (value name, data).
    static func values(_ root: HKEY?, _ path: String) -> [(String, String)] {
        guard let key = open(root, path) else { return [] }
        defer { RegCloseKey(key) }
        var result: [(String, String)] = []
        var index: DWORD = 0
        while true {
            var name = [WCHAR](repeating: 0, count: 256)
            var nameLength = DWORD(name.count)
            var data = [WCHAR](repeating: 0, count: 256)
            var dataSize = DWORD(data.count * MemoryLayout<WCHAR>.size)
            var type: DWORD = 0
            let status = data.withUnsafeMutableBytes { raw in
                RegEnumValueW(key, index, &name, &nameLength, nil, &type,
                              raw.baseAddress?.assumingMemoryBound(to: BYTE.self), &dataSize)
            }
            guard status == ERROR_SUCCESS else { break }
            if type == dword(REG_SZ) { result.append((String(wide: name), String(wide: data))) }
            index += 1
        }
        return result
    }

    static func string(_ root: HKEY?, _ path: String, _ value: String) -> String? {
        var buffer = [WCHAR](repeating: 0, count: 512)
        var size = DWORD(buffer.count * MemoryLayout<WCHAR>.size)
        let status = path.withWideString { p in
            value.withWideString { v in
                buffer.withUnsafeMutableBytes { RegGetValueW(root, p, v, dword(RRF_RT_REG_SZ), nil, $0.baseAddress, &size) }
            }
        }
        guard status == ERROR_SUCCESS else { return nil }
        let s = String(wide: buffer)
        return s.isEmpty ? nil : s
    }
}
#endif
