import Darwin
import Foundation

/// A small IRC server on this machine, for tests that go all the way
/// through the core and a socket. It answers one connection the way RFC
/// 2812 describes, as far as the app's own commands need it.
///
/// In every channel are `@bob`, who runs it, and `carol`. Whoever joins is
/// made an operator too, unless the channel is `#strict`.
public final class LoopbackServer: @unchecked Sendable {
    public let port: UInt16
    private let listener: Int32
    private let lock = NSLock()
    private var received: [String] = []
    private var client: Int32 = -1
    private var isStopped = false

    // Only touched by the thread that serves the connection.
    private var nick = ""
    private var topics: [String: String] = [:]

    public init() throws {
        listener = socket(AF_INET, SOCK_STREAM, 0)
        guard listener >= 0 else { throw Trouble(description: "socket: \(errno)") }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let socket = listener
        let isListening = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(socket, $0, length) == 0 && listen(socket, 1) == 0
                    && getsockname(socket, $0, &length) == 0
            }
        }
        guard isListening else {
            let error = errno
            close(listener)
            throw Trouble(description: "listen: \(error)")
        }
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread { [self] in serve() }
    }

    /// What the client has sent since it was welcomed.
    public var lines: [String] { lock.withLock { received } }

    /// Ends the connection and stops listening.
    public func stop() {
        lock.withLock {
            guard !isStopped else { return }
            isStopped = true
            if client >= 0 { shutdown(client, SHUT_RDWR) }
            close(listener)
        }
    }

    private func serve() {
        let socket = accept(listener, nil, nil)
        guard socket >= 0 else { return }
        lock.withLock { client = socket }
        defer {
            lock.withLock { client = -1 }
            close(socket)
        }
        // A client that has gone must not end the test run.
        var on: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var pending: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = Darwin.read(socket, &chunk, chunk.count)
            guard count > 0 else { return }
            pending += chunk[..<count]
            while let end = pending.firstIndex(of: 10) {
                let line = String(decoding: pending[..<end], as: UTF8.self)
                    .trimmingCharacters(in: ["\r"])
                pending.removeSubrange(...end)
                guard answer(line, on: socket) else { return }
            }
        }
    }

    /// Returns `false` once the connection is over.
    private func answer(_ line: String, on socket: Int32) -> Bool {
        let (command, params) = Self.read(line)
        func say(_ line: String) {
            let bytes = Array((line + "\r\n").utf8)
            _ = write(socket, bytes, bytes.count)
        }
        func reply(_ number: String, _ rest: String) {
            say(":srv.example.net \(number) \(nick) \(rest)")
        }
        let me = "\(nick)!user@client.example.net"
        let isWelcomed = lock.withLock { !received.isEmpty }
        if isWelcomed || !["CAP", "NICK", "USER"].contains(command) {
            lock.withLock { received.append(line) }
        }

        switch command {
        case "CAP":
            if params.first == "LS" { say(":srv.example.net CAP * LS :") }
        case "NICK":
            guard let new = params.first else { break }
            if new.lowercased() == "bob" {
                reply("433", "\(new) :Nickname is already in use")
            } else {
                if isWelcomed { say(":\(me) NICK :\(new)") }
                nick = new
            }
        case "USER":
            reply("001", ":Welcome")
            reply("005", "CASEMAPPING=rfc1459 PREFIX=(ov)@+ CHANMODES=b,k,l,imnpst :are supported")
            reply("422", ":MOTD File is missing")
            lock.withLock { received.append("(welcomed)") }
        case "PING":
            say(":srv.example.net PONG srv.example.net :\(params.first ?? "")")
        case "JOIN":
            let name = params[0]
            if name == "#locked", params.count < 2 {
                reply("475", "\(name) :Cannot join channel (+k)")
                break
            }
            say(":\(me) JOIN \(name)")
            reply("353", "= \(name) :\(name == "#strict" ? "" : "@")\(nick) @bob carol")
            reply("366", "\(name) :End of NAMES list")
        case "PART":
            say(":\(me) PART \(params[0])" + (params.count > 1 ? " :\(params[1])" : ""))
        case "TOPIC", "KICK", "MODE":
            guard params[0] != "#strict" || params.count < 2 else {
                reply("482", "\(params[0]) :You're not channel operator")
                break
            }
            if command == "MODE", params.count < 2 {
                reply("324", "\(params[0]) +nt")
            } else {
                let last = params.count > 1 ? params.count - 1 : 0
                let words = params.enumerated().map { index, word in
                    index == last && command != "MODE" ? ":\(word)" : word
                }
                say(":\(me) \(command) " + words.joined(separator: " "))
            }
        case "INVITE":
            reply("341", "\(params[0]) \(params[1])")
        case "AWAY":
            if params.isEmpty {
                reply("305", ":You are no longer marked as being away")
            } else {
                reply("306", ":You have been marked as being away")
            }
        case "WHOIS":
            reply("311", "\(params[0]) user host.example.net * :Real Name")
            reply("318", "\(params[0]) :End of WHOIS list")
        case "PRIVMSG", "NOTICE":
            if params[0] == "nobody", command == "PRIVMSG" {
                reply("401", "nobody :No such nick/channel")
            }
        case "QUIT":
            say("ERROR :Closing link")
            return false
        default:
            reply("421", "\(command) :Unknown command")
        }
        return true
    }

    /// RFC 2812, 2.3.1: words, and a last one after ` :` that may hold
    /// spaces. Written apart from the core, so as to check it.
    private static func read(_ line: String) -> (command: String, params: [String]) {
        var head = line
        var trailing: String?
        if let colon = line.range(of: " :") {
            head = String(line[..<colon.lowerBound])
            trailing = String(line[colon.upperBound...])
        }
        var words = head.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return ("", []) }
        let command = words.removeFirst().uppercased()
        return (command, words + [trailing].compactMap { $0 })
    }
}
