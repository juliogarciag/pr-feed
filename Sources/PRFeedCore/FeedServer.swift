import Foundation

public struct FeedResponse: Sendable, Equatable {
    public var status: Int
    public var body: String

    public init(status: Int, body: String) {
        self.status = status
        self.body = body
    }
}

/// Serves one address, to this Mac only.
///
/// A plain socket rather than an NWListener, which says the port is taken for
/// half a minute after a relaunch, while old connections wind down.
public final class FeedServer: Sendable {
    public enum Problem: Error, Equatable, Sendable { case portTaken, failed(String) }

    private let source: any DispatchSourceRead

    /// `feed` is asked each time the address is read.
    public init(port: UInt16, path: String, feed: @escaping @Sendable () async -> FeedResponse) throws(Problem) {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        guard listener >= 0 else { throw Self.lastProblem() }
        Self.set(SO_REUSEADDR, on: listener)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        // Loopback, so nothing on the network can reach it.
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(listener, 16) == 0, fcntl(listener, F_SETFL, O_NONBLOCK) == 0 else {
            let problem = Self.lastProblem()
            close(listener)
            throw problem
        }
        source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: DispatchQueue(label: "pr-feed.server"))
        source.setEventHandler {
            let connection = accept(listener, nil, nil)
            guard connection >= 0 else { return }
            DispatchQueue.global(qos: .utility).async {
                guard let request = Self.request(from: connection) else { close(connection); return }
                Task {
                    let response = await Self.respond(to: request, port: port, path: path, feed: feed)
                    Self.send(response, to: connection)
                    close(connection)
                }
            }
        }
        source.setCancelHandler { close(listener) }
        source.resume()
    }

    deinit { source.cancel() }

    private static func lastProblem() -> Problem {
        errno == EADDRINUSE ? .portTaken : .failed(String(cString: strerror(errno)))
    }

    private static func set(_ option: Int32, on descriptor: Int32) {
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, option, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    /// The request's first lines, or nil for one that is too long or slow.
    private static func request(from connection: Int32) -> String? {
        // An accepted connection takes after its listener, which never waits.
        _ = fcntl(connection, F_SETFL, 0)
        set(SO_NOSIGPIPE, on: connection)
        var patience = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(connection, SOL_SOCKET, SO_SNDTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        let deadline = Date.now.addingTimeInterval(10)
        var all = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while all.count < 16_384, Date.now < deadline {
            let count = recv(connection, &buffer, buffer.count, 0)
            guard count > 0 else { return nil }
            all.append(contentsOf: buffer[..<count])
            if let end = all.range(of: Data("\r\n\r\n".utf8)) {
                return String(decoding: all[..<end.lowerBound], as: UTF8.self)
            }
        }
        return nil
    }

    private static func send(_ data: Data, to connection: Int32) {
        data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = Darwin.send(connection, bytes.baseAddress! + sent, bytes.count - sent, 0)
                guard count > 0 else { return }
                sent += count
            }
        }
    }

    static func respond(to request: String, port: UInt16, path: String,
                        feed: @Sendable () async -> FeedResponse) async -> Data {
        let lines = request.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        let host = lines.dropFirst().first { $0.lowercased().hasPrefix("host:") }?
            .dropFirst(5).trimmingCharacters(in: .whitespaces).lowercased()

        // A web page can point a name of its own at this Mac to read local
        // servers. Its requests still carry that name.
        guard host == "127.0.0.1:\(port)" || host == "localhost:\(port)" else {
            return http(FeedResponse(status: 403, body: ""), head: false)
        }
        guard first.count == 3, first[0] == "GET" || first[0] == "HEAD" else {
            return http(FeedResponse(status: 405, body: ""), head: false)
        }
        guard first[1] == path else { return http(FeedResponse(status: 404, body: ""), head: false) }
        return http(await feed(), head: first[0] == "HEAD")
    }

    private static func http(_ response: FeedResponse, head: Bool) -> Data {
        let reason = [200: "OK", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed",
                      503: "Service Unavailable"][response.status] ?? "Error"
        let body = Data(response.body.utf8)
        let headers = """
        HTTP/1.1 \(response.status) \(reason)\r
        Content-Type: application/atom+xml; charset=utf-8\r
        Content-Length: \(body.count)\r
        Cache-Control: no-store\r
        X-Content-Type-Options: nosniff\r
        Connection: close\r
        \r

        """
        return Data(headers.utf8) + (head ? Data() : body)
    }
}
