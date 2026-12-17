import Foundation

/// 与后台守护进程通过 unix socket 通信（一次连接一个请求，换行结尾的 JSON）。
public enum DaemonClient {
    public static func send(_ req: FanRequest) -> DaemonStatus? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, b) in Paths.socket.utf8.enumerated() where i < buf.count - 1 { buf[i] = b }
        }
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard ok == 0, var data = try? JSONEncoder().encode(req) else { return nil }
        data.append(10)
        guard data.withUnsafeBytes({ Darwin.write(fd, $0.baseAddress, data.count) }) == data.count else { return nil }

        var resp = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(fd, &buf, buf.count)
            if n <= 0 { break }
            resp.append(buf, count: n)
            if resp.last == 10 { break }
        }
        return try? JSONDecoder().decode(DaemonStatus.self, from: resp)
    }
}
