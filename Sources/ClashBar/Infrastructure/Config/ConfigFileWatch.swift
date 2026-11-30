import Darwin
import Foundation

final class ConfigFileWatch {
    let path: String
    private let descriptor: Int32
    private let source: DispatchSourceFileSystemObject

    init?(url: URL, changed: @escaping @MainActor @Sendable () -> Void) {
        let fd = open(url.path, O_EVTONLY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        self.descriptor = fd
        self.path = url.path
        self.source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .attrib, .delete, .rename, .revoke],
            queue: .main)
        self.source.setEventHandler { MainActor.assumeIsolated { changed() } }
        self.source.setCancelHandler { _ = close(fd) }
        self.source.resume()
    }

    func stillObserves(_ url: URL) -> Bool {
        guard self.path == url.path else { return false }
        var current = stat()
        var watched = stat()
        return stat(url.path, &current) == 0 && fstat(self.descriptor, &watched) == 0 &&
            current.st_dev == watched.st_dev && current.st_ino == watched.st_ino
    }

    deinit { self.source.cancel() }
}
