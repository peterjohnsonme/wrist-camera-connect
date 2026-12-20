#if os(macOS)
import Foundation
import IOKit
import IOKit.serial

extension AdapterDiscovery {
    /// Every /dev/cu.* port.
    static func platformPorts() -> [SerialPortInfo] {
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
                                         productID: pid, productName: name,
                                         hubsAbove: loc.map { hubsAbove(locationID: $0) }))
        }
        return result
    }

    private static func property(_ service: io_object_t, _ key: String, searchParents: Bool = true) -> Any? {
        let options = searchParents ? IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents) : 0
        return IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString, kCFAllocatorDefault, options)
    }
}
#endif
