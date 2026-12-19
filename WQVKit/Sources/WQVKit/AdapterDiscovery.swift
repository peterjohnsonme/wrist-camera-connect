import Foundation
import IOKit
import IOKit.serial

/// A serial port the Mac can see, with what we know about the USB device behind it.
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

    public var path: String                // /dev/cu.*
    public var chip: Chip
    public var vendorID: Int?
    public var productID: Int?
    public var productName: String?
    public var locationID: UInt32?
    public var id: String { path }

    /// USB hubs between the Mac and the adapter. On the developer's Mac, a dock three hubs
    /// deep lost whole USB packets (70% of replies damaged); plugged straight in: none.
    public var hubsAbove: Int? {
        guard let loc = locationID else { return nil }
        // Location ID: bus in the top byte, then one nibble per port along the path.
        var nibbles = 0
        var rest = loc & 0x00FF_FFFF
        while rest != 0 {
            if rest & 0x00F0_0000 != 0 { nibbles += 1 } else { break }
            rest = (rest << 4) & 0x00FF_FFFF
        }
        return max(0, nibbles - 1)
    }

    /// Chips with a driver built into macOS that are known to suit Casio's serial IR adapter.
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

    /// Every /dev/cu.* port, USB adapters first. Never opens a port.
    public static func ports() -> [SerialPortInfo] {
        var result: [SerialPortInfo] = []
        guard let matching = IOServiceMatching(kIOSerialBSDServiceValue) else { return [] }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let path = property(service, kIOCalloutDeviceKey, searchParents: false) as? String else { continue }
            let vid = (property(service, "idVendor") as? NSNumber)?.intValue
            let pid = (property(service, "idProduct") as? NSNumber)?.intValue
            let name = property(service, "USB Product Name") as? String
            let loc = (property(service, "locationID") as? NSNumber)?.uint32Value
            result.append(SerialPortInfo(path: path, chip: chip(vendorID: vid, productID: pid), vendorID: vid,
                                         productID: pid, productName: name, locationID: loc))
        }
        return result.sorted {
            ($0.isRecommendedAdapter ? 0 : $0.isLikelyAdapter ? 1 : 2, $0.path) <
                ($1.isRecommendedAdapter ? 0 : $1.isLikelyAdapter ? 1 : 2, $1.path)
        }
    }

    private static func property(_ service: io_object_t, _ key: String, searchParents: Bool = true) -> Any? {
        let options = searchParents ? IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents) : 0
        return IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString, kCFAllocatorDefault, options)
    }
}
