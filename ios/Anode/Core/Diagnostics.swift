import Foundation

/// Debug-only trace of network and login outcomes, written to Documents/diagnostics.log.
/// It records request paths, status codes and parse results. It never records cookies, bodies or query strings.
enum Diagnostics {
    private static let limit = 300_000
    private static let queue = DispatchQueue(label: "org.munchymeow.anode.diagnostics")

    static func record(_ message: @autoclosure () -> String) {
        #if DEBUG
        let line = "\(Date().formatted(.iso8601)) \(message())\n"
        queue.async {
            guard let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
            let file = folder.appending(path: "diagnostics.log")
            let existing = (try? Data(contentsOf: file)) ?? Data()
            var data = existing.count > limit ? Data(existing.suffix(limit / 2)) : existing
            data.append(Data(line.utf8))
            try? data.write(to: file, options: .atomic)
        }
        #endif
    }
}
