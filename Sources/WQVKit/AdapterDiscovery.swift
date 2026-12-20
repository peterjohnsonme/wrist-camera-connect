/// A serial port the computer can see, with what we know about the USB device behind it.
public struct SerialPortInfo: Sendable, Equatable, Identifiable {
    public enum Chip: String, Sendable {
        case ftdi = "FTDI"
        case ch34x = "WCH CH34x"
        case prolific = "Prolific PL2303"
        case cp210x = "Silicon Labs CP210x"
        case pico = "Raspberry Pi Pico"
        case otherUSB = "USB serial"
        case notUSB = "Built-in"
    }

    /// What to open: /dev/cu.* on macOS, COM3 and so on on Windows, /dev/ttyUSB* on Linux.
    public var path: String
    public var chip: Chip
    public var vendorID: Int?
    public var productID: Int?
    public var productName: String?
    /// USB hubs between the computer and the adapter, if known. On the developer's Mac, a dock
    /// three hubs deep lost whole USB packets (70% of replies damaged); plugged straight in: none.
    public var hubsAbove: Int?
    public var id: String { path }

    public init(path: String, chip: Chip, vendorID: Int? = nil, productID: Int? = nil,
                productName: String? = nil, hubsAbove: Int? = nil) {
        self.path = path
        self.chip = chip
        self.vendorID = vendorID
        self.productID = productID
        self.productName = productName
        self.hubsAbove = hubsAbove
    }

    /// Chips known to suit Casio's serial IR adapter, with a driver built into the system.
    public var isRecommendedAdapter: Bool { chip == .ftdi }
    public var isLikelyAdapter: Bool { chip != .notUSB }
}

public enum AdapterDiscovery {
    public static func chip(vendorID: Int?, productID: Int?) -> SerialPortInfo.Chip {
        switch vendorID {
        case 0x0403: return .ftdi
        case 0x1A86: return .ch34x
        case 0x067B: return .prolific
        case 0x10C4: return .cp210x
        case 0x2E8A: return .pico
        case nil: return .notUSB
        default: return .otherUSB
        }
    }

    /// Every serial port, USB adapters first. Never opens a port.
    public static func ports() -> [SerialPortInfo] {
        sorted(platformPorts())
    }

    static func sorted(_ ports: [SerialPortInfo]) -> [SerialPortInfo] {
        func rank(_ p: SerialPortInfo) -> Int { p.isRecommendedAdapter ? 0 : p.isLikelyAdapter ? 1 : 2 }
        return ports.sorted { (rank($0), naturalKey($0.path)) < (rank($1), naturalKey($1.path)) }
    }

    /// Sorts COM10 after COM9: the digits at the end compare as a number.
    static func naturalKey(_ path: String) -> String {
        let digits = path.reversed().prefix { $0.isNumber }.count
        guard digits > 0 else { return path }
        let stem = path.dropLast(digits)
        let number = path.suffix(digits)
        return String(stem) + String(repeating: "0", count: max(0, 6 - digits)) + String(number)
    }

    /// macOS location IDs: bus in the top byte, then one nibble per port along the path.
    public static func hubsAbove(locationID loc: UInt32) -> Int {
        var nibbles = 0
        var rest = loc & 0x00FF_FFFF
        while rest != 0 {
            if rest & 0x00F0_0000 != 0 { nibbles += 1 } else { break }
            rest = (rest << 4) & 0x00FF_FFFF
        }
        return max(0, nibbles - 1)
    }

    /// Linux sysfs USB device names: bus-port.port.port, one dot per hub after the first port.
    public static func hubsAbove(sysfsName name: String) -> Int? {
        guard let dash = name.firstIndex(of: "-") else { return nil }
        let ports = name[name.index(after: dash)...].split(separator: ":")[0]
        return ports.split(separator: ".").count - 1
    }
}
