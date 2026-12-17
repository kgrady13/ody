import Foundation

// Relays an MCP client's stdio to the socket Arcy listens on, opening Arcy first when it isn't running.

func socketPath() -> String {
    let environment = ProcessInfo.processInfo.environment
    if let path = environment["ARCY_MCP_SOCKET"] { return path }
    if let directory = environment["ODY_DATA_DIRECTORY"] ?? environment["OA_DATA_DIRECTORY"] {
        return directory + "/mcp.sock"
    }
    // The app's data folder through its renames; the first with a socket wins.
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    let sockets = ["Arcy", "Ody", "Oa"].map {
        support.appendingPathComponent($0).appendingPathComponent("mcp.sock").path
    }
    return sockets.first { FileManager.default.fileExists(atPath: $0) } ?? sockets[0]
}

func connect(to path: String) -> Int32? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { buffer in
        buffer.copyBytes(from: path.utf8.prefix(buffer.count - 1))
    }
    let result = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    if result == 0 { return fd }
    close(fd)
    return nil
}

/// The app bundle this helper sits in, nil outside one.
func enclosingApp() -> URL? {
    let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let app = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return app.pathExtension == "app" ? app : nil
}

func pump(from source: Int32, to destination: Int32) {
    var buffer = [UInt8](repeating: 0, count: 65536)
    while true {
        let count = read(source, &buffer, buffer.count)
        if count <= 0 { exit(0) }
        var offset = 0
        while offset < count {
            let written = buffer[offset..<count].withUnsafeBytes { write(destination, $0.baseAddress!, $0.count) }
            if written <= 0 { exit(0) }
            offset += written
        }
    }
}

signal(SIGPIPE, SIG_IGN)
var path = socketPath()
var fd = connect(to: path)
if fd == nil, let app = enclosingApp() {
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = ["-g", app.path]
    try? open.run()
    open.waitUntilExit()
    for _ in 0..<120 where fd == nil {
        Thread.sleep(forTimeInterval: 0.25)
        path = socketPath()
        fd = connect(to: path)
    }
}
guard let fd else {
    FileHandle.standardError.write(
        Data(
            "arcy-mcp: Arcy isn't listening at \(path). Open Arcy, and check Settings ▸ Advanced allows agents.\n".utf8)
    )
    exit(1)
}
Thread.detachNewThread { pump(from: fd, to: STDOUT_FILENO) }
pump(from: STDIN_FILENO, to: fd)
