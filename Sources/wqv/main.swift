// wqv - command-line front end to WQVKit, for checking the library on real hardware.
//
//   wqv ports                      (PORT is /dev/cu.* on macOS, COM3 and so on on Windows)
//   wqv ping     -p PORT [--wait SECONDS] [-v]
//   wqv download -p PORT [--wait SECONDS] [--out DIR] [--expect N] [--scale N] [-v]
//   wqv decode   FILE   [--out DIR] [--scale N]
//
// PNGs are 10x (1200 x 1200) by default, like the app; --scale 1 gives the original 120 x 120.
//
// Read-only toward the watch. Never overwrites a download.

import Foundation
import WQVKit

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func err(_ s: String, terminator: String = "\n") {
    FileHandle.standardError.write(Data((s + terminator).utf8))
}

struct Args {
    var command = ""
    var port: String?
    var wait: Double?
    var out: String?
    var expect: Int?
    var verbose = false
    var file: String?
    var scale = 10

    init(_ argv: [String]) {
        var it = argv.makeIterator()
        command = it.next() ?? ""
        while let a = it.next() {
            switch a {
            case "-p", "--port": port = it.next()
            case "--wait": wait = it.next().flatMap(Double.init)
            case "--out": out = it.next()
            case "--expect": expect = it.next().flatMap(Int.init)
            case "--scale":
                guard let n = it.next().flatMap(Int.init), (1...20).contains(n) else { fail("--scale takes 1 to 20") }
                scale = n
            case "-v", "--verbose": verbose = true
            default: if a.hasPrefix("-") { fail("unknown option \(a)") } else { file = a }
            }
        }
    }
}

let args = Args(Array(CommandLine.arguments.dropFirst()))

func stamp() -> String {
    let f = DateFormatter()
    f.dateFormat = "yyyyMMdd-HHmmss"
    return f.string(from: Date())
}

func openSession(logURL: URL) -> (Session, SerialPort) {
    guard let path = args.port else { fail("-p PORT is required (see `wqv ports`)") }
    if let info = AdapterDiscovery.ports().first(where: { $0.path == path }), let hubs = info.hubsAbove, hubs > 0 {
        err("warning: \(path) is behind \(hubs) USB hub(s). If the download is slow or fails, plug the adapter straight into the computer.")
    }
    let trace: TraceLog
    do { trace = try TraceLog(url: logURL, header: "wqv " + CommandLine.arguments.dropFirst().joined(separator: " ")) } catch { fail("\(error)") }
    trace.echoToStandardError = args.verbose
    trace.note("open \(path) 115200 8N1 dtr=true rts=true")
    let port: SerialPort
    do { port = try SerialPort(path: path) } catch { fail("\(error)") }
    var options = SessionOptions()
    if let w = args.wait { options.helloWait = w }
    return (Session(transport: port, trace: trace, options: options), port)
}

func onHello(_ n: Int) {
    if n == 1 || n % 10 == 0 { err(String(format: "\rwaiting for the watch... (%4.1f s)", Double(n) * 0.2), terminator: "") }
}

switch args.command {
case "ports":
    let ports = AdapterDiscovery.ports()
    if ports.isEmpty { print("no serial ports found - is the USB-serial adapter plugged in?") }
    for p in ports {
        var line = p.path.padding(toLength: 34, withPad: " ", startingAt: 0) + p.chip.rawValue
        if let v = p.vendorID, let d = p.productID { line += String(format: " (%04X:%04X)", v, d) }
        if let n = p.productName { line += " \"\(n)\"" }
        if let h = p.hubsAbove { line += h == 0 ? "  direct" : "  behind \(h) hub(s)" }
        if p.isRecommendedAdapter { line += "  <- recommended" }
        print(line)
    }

case "ping":
    let log = URL(fileURLWithPath: "wqv-logs/ping-\(stamp()).log")
    let (session, port) = openSession(logURL: log)
    defer { port.close() }
    do {
        let info = try session.connect(onHello: onHello)
        err("")
        let c = info.clock
        print(String(format: "watch says hello: clock %02d:%02d:%02d +%d/256 s, address %02X", c[0], c[1], c[2], c[3], info.address))
        do {
            try session.disconnect()
            print("disconnected cleanly")
        } catch {
            session.trace.note("WARNING: \(error)")
            print("connected OK, but the watch did not answer the disconnect; it will leave COM mode by itself")
        }
        err("byte trace: \(log.path)")
    } catch {
        err("\nfailed: \(error)\nbyte trace: \(log.path)")
        exit(1)
    }

case "download":
    let root = URL(fileURLWithPath: args.out ?? "wqv-photos")
    let folder: URL
    do { folder = try DownloadStore.makeRunFolder(in: root) } catch { fail("\(error)") }
    let (session, port) = openSession(logURL: folder.appendingPathComponent("session.log"))
    do {
        try session.connect(onHello: onHello)
        err("")
        let result = try session.downloadAll(expectedCount: args.expect) { p in
            err(String(format: "\r%6d/%d bytes  photo %d/%d  %4.2f KB/s  ~%4.0f s left ", p.bytes, p.totalBytes,
                       p.currentPhoto, p.photoCount, p.bytesPerSecond / 1024, p.secondsLeft ?? 0), terminator: "")
        }
        err("")
        port.close()
        try DownloadStore.writeNew(Data(result.records), named: "dump.bin", in: folder)
        if !result.trailing.isEmpty { try DownloadStore.writeNew(Data(result.trailing), named: "extra.bin", in: folder) }
        let saved = try DownloadStore.savePhotos(Photo.decode(records: result.records), in: folder, scale: args.scale)
        print("saved \(saved.count) photo(s) to \(folder.path)")
        if session.fastRetries > 0 { err("\(session.fastRetries) damaged repl(ies) were retried") }
    } catch {
        port.close()
        err("\nfailed: \(error)")
        session.trace.note("failed: \(error)")
        if !session.received.isEmpty {
            do {
                try DownloadStore.writeNew(Data(session.received), named: "partial.bin", in: folder)
                let saved = try DownloadStore.savePhotos(Photo.decode(records: session.received), in: folder, scale: args.scale)
                session.trace.note("kept \(session.received.count) bytes in partial.bin")
                err("kept \(session.received.count) bytes in partial.bin; \(saved.count) whole photo(s) saved to \(folder.path)")
            } catch {
                err("could not save the partial data: \(error)")
            }
        }
        exit(1)
    }

case "decode":
    guard let file = args.file, let data = FileManager.default.contents(atPath: file) else { fail("decode FILE") }
    let photos = Photo.decode(records: [UInt8](data))
    let out = URL(fileURLWithPath: args.out ?? (URL(fileURLWithPath: file).deletingLastPathComponent().appendingPathComponent("decoded").path))
    do {
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        _ = try DownloadStore.savePhotos(photos, in: out, scale: args.scale)
    } catch { fail("\(error)") }
    print("decoded \(photos.count) photo(s) into \(out.path)")
    let local = DateFormatter()
    local.dateFormat = "yyyy-MM-dd HH:mm"
    for p in photos {
        print(String(format: "  %3d  ", p.index) + (p.date.map(local.string) ?? Hex.string(p.dateBytes)) + "  \"\(p.name)\"")
    }

default:
    print("""
    usage: wqv ports
           wqv ping     -p PORT [--wait SECONDS] [-v]
           wqv download -p PORT [--wait SECONDS] [--out DIR] [--expect N] [--scale N] [-v]
           wqv decode   FILE [--out DIR] [--scale N]
    """)
    exit(args.command.isEmpty ? 0 : 1)
}
