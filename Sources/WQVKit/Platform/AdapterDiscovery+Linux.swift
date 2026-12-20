#if os(Linux)
import Foundation

extension AdapterDiscovery {
    /// USB serial ports from sysfs: /dev/ttyUSB* (FTDI, CH34x, PL2303, CP210x) and /dev/ttyACM*.
    static func platformPorts() -> [SerialPortInfo] {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: "/sys/class/tty")) ?? []
        return names.filter { $0.hasPrefix("ttyUSB") || $0.hasPrefix("ttyACM") }.map { name in
            var info = SerialPortInfo(path: "/dev/" + name, chip: .otherUSB)
            // Walk up from the tty's device to the USB device, which has idVendor.
            var dir = URL(fileURLWithPath: "/sys/class/tty/\(name)/device").resolvingSymlinksInPath()
            while dir.path.count > "/sys/devices".count {
                let vendor = dir.appendingPathComponent("idVendor")
                if let v = hex(vendor) {
                    info.vendorID = v
                    info.productID = hex(dir.appendingPathComponent("idProduct"))
                    info.productName = text(dir.appendingPathComponent("product"))
                    info.hubsAbove = hubsAbove(sysfsName: dir.lastPathComponent)
                    break
                }
                dir.deleteLastPathComponent()
            }
            if info.vendorID != nil { info.chip = chip(vendorID: info.vendorID, productID: info.productID) }
            return info
        }
    }

    private static func text(_ url: URL) -> String? {
        (try? String(contentsOf: url, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func hex(_ url: URL) -> Int? { text(url).flatMap { Int($0, radix: 16) } }
}
#endif
