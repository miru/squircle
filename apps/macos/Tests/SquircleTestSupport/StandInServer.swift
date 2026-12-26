import Foundation

/// A one-connection IRC stand-in on 127.0.0.1. It answers USER with 001,
/// then sends whatever bytes it was given to say, and stops at QUIT. It
/// records every line the client sends.
public final class StandInServer: @unchecked Sendable {
    public let port: UInt16
    private let listenFd: Int32
    private let lock = NSLock()
    private var received: [String] = []
    private var finished = false

    public enum Failure: Error { case socket(String) }

    public init(welcomeNick: String, afterWelcome: [UInt8] = []) throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure.socket("socket: \(errno)") }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { close(fd); throw Failure.socket("bind: \(errno)") }
        guard listen(fd, 1) == 0 else { close(fd); throw Failure.socket("listen: \(errno)") }
        var actual = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &actual) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
        }
        guard named == 0 else { close(fd); throw Failure.socket("getsockname: \(errno)") }
        port = UInt16(bigEndian: actual.sin_port)
        listenFd = fd
        let thread = Thread { [self] in
            serve(welcomeNick: welcomeNick, afterWelcome: afterWelcome)
        }
        thread.start()
    }

    public var lines: [String] {
        lock.lock(); defer { lock.unlock() }
        return received
    }

    public var isFinished: Bool {
        lock.lock(); defer { lock.unlock() }
        return finished
    }

    private func serve(welcomeNick: String, afterWelcome: [UInt8]) {
        defer {
            close(listenFd)
            lock.lock(); finished = true; lock.unlock()
        }
        let client = accept(listenFd, nil, nil)
        guard client >= 0 else { return }
        defer { close(client) }
        var timeout = timeval(tv_sec: 20, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var pending = [UInt8]()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = recv(client, &chunk, chunk.count, 0)
            guard count > 0 else { return }
            pending.append(contentsOf: chunk[0..<count])
            while let newline = pending.firstIndex(of: 0x0A) {
                var raw = Array(pending[..<newline])
                pending.removeSubrange(...newline)
                if raw.last == 0x0D { raw.removeLast() }
                let line = String(decoding: raw, as: UTF8.self)
                lock.lock(); received.append(line); lock.unlock()
                if line.hasPrefix("USER ") {
                    let reply = Array(":srv 001 \(welcomeNick) :Welcome\r\n".utf8) + afterWelcome
                    _ = send(client, reply, reply.count, 0)
                }
                if line.hasPrefix("QUIT") { return }
            }
        }
    }
}
