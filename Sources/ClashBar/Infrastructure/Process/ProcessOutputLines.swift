import Foundation

/// Each pipe has a serial readability handler and its own partial UTF-8 line.
final class ProcessOutputLines: @unchecked Sendable {
    private var buffer = Data()
    private var truncated = false
    private let limit = 4096

    func consume(_ chunk: Data, emit: (String) -> Void) {
        var remaining = chunk[...]
        while !remaining.isEmpty {
            let newline = remaining.firstIndex(of: 0x0A)
            let part = remaining[..<(newline ?? remaining.endIndex)]
            let room = self.limit - self.buffer.count
            self.buffer.append(contentsOf: part.prefix(room))
            self.truncated = self.truncated || part.count > room
            guard let newline else { return }
            self.emitLine(emit)
            remaining = remaining[remaining.index(after: newline)...]
        }
        if chunk.isEmpty { self.emitLine(emit) }
    }

    private func emitLine(_ emit: (String) -> Void) {
        guard !self.buffer.isEmpty else { return }
        let text = String(decoding: self.buffer, as: UTF8.self)
        emit(self.truncated ? "\(text)... [truncated]" : text)
        self.buffer.removeAll(keepingCapacity: true)
        self.truncated = false
    }
}
