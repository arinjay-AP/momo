import Darwin
import Foundation
import Security

/// How Claude reaches the running Momo app: a private file socket on this Mac that only your
/// user account can open. Nothing listens on the network.
enum Bridge {
    static let folder = NSHomeDirectory() + "/Library/Application Support/Momo"
    static let path = folder + "/momo.sock"

    // MARK: The app's side

    enum Caller { case own, claudeApp, stranger }

    /// Momo's own Claude is always let in. The Claude app needs your yes. Everything else is refused.
    static func serve(allowClaudeApp: @escaping () -> Bool, _ handle: @escaping (String, [String: Any], @escaping (Tools.Reply) -> Void) -> Void) -> Bool {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        chmod(folder, 0o700)
        unlink(path)
        let server = socket(AF_UNIX, SOCK_STREAM, 0)
        guard server >= 0, withAddress({ bind(server, $0, $1) }) == 0, chmod(path, 0o600) == 0,
              listen(server, 8) == 0 else { return false }
        Thread.detachNewThread {
            while true {
                let client = accept(server, nil, nil)
                guard client >= 0 else { continue }
                Thread.detachNewThread {
                    let caller = who(client)
                    while let line = readLine(from: client), let request = object(line) {
                        let onlyStatus = request["tool"] as? String == "status"
                        guard caller == .own || caller == .claudeApp && (onlyStatus || allowClaudeApp()) else {
                            let answer = caller == .stranger ? "Refused. Momo only listens to you and to Claude." : "You didn't allow Claude chats to control this Mac."
                            guard write(["ok": false, "text": answer], to: client) else { break }
                            continue
                        }
                        let done = DispatchSemaphore(value: 0)
                        var reply = Tools.Reply(ok: false, text: "")
                        handle(request["tool"] as? String ?? "", request["args"] as? [String: Any] ?? [:]) {
                            reply = $0
                            done.signal()
                        }
                        done.wait()
                        guard write(["ok": reply.ok, "text": reply.text], to: client) else { break }
                    }
                    close(client)
                }
            }
        }
        return true
    }

    /// Finds out which program is on the other end by asking macOS, not the program.
    /// It follows the chain of who started whom, up to Momo or the real Claude app.
    private static func who(_ client: Int32) -> Caller {
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(client, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0 else { return .stranger }
        for _ in 0..<16 where pid > 1 {
            var info = proc_bsdinfo()
            let length = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, length) == length else { return .stranger }
            pid = pid_t(info.pbi_ppid)
            if pid == getpid() { return .own }
            if isClaudeApp(pid) { return .claudeApp }
        }
        return .stranger
    }

    /// Checks Apple's signature, so a program that is only named Claude doesn't pass.
    private static func isClaudeApp(_ pid: pid_t) -> Bool {
        let rule = "anchor apple generic and identifier \"com.anthropic.claudefordesktop\" and certificate leaf[subject.OU] = \"Q6L2SF6YDW\""
        var code: SecCode?
        var requirement: SecRequirement?
        guard pid > 1, SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &code) == errSecSuccess,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              let code, let requirement else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    // MARK: Claude's side

    static func send(_ tool: String, _ args: [String: Any]) -> Tools.Reply {
        let client = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(client) }
        guard withAddress({ connect(client, $0, $1) }) == 0 else {
            return Tools.Reply(ok: false, text: "Momo isn't running. Open the Momo app first.")
        }
        guard write(["tool": tool, "args": args], to: client), let line = readLine(from: client),
              let reply = object(line) else { return Tools.Reply(ok: false, text: "Momo didn't answer.") }
        return Tools.Reply(ok: reply["ok"] as? Bool ?? false, text: reply["text"] as? String ?? "")
    }

    /// Speaks MCP, the standard way to give Claude tools, over standard input and output.
    static func runMCP() -> Never {
        while let line = Swift.readLine() {
            guard let request = object(Data(line.utf8)), let id = request["id"] else { continue }
            let params = request["params"] as? [String: Any] ?? [:]
            var answer: [String: Any] = ["jsonrpc": "2.0", "id": id]
            switch request["method"] as? String {
            case "initialize":
                answer["result"] = [
                    "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                    "capabilities": ["tools": [String: Any]()],
                    "serverInfo": ["name": "momo", "version": "0.2"],
                ] as [String: Any]
            case "ping": answer["result"] = [String: Any]()
            case "tools/list": answer["result"] = ["tools": Tools.definitions]
            case "tools/call":
                let reply = send(params["name"] as? String ?? "", params["arguments"] as? [String: Any] ?? [:])
                answer["result"] = ["content": [["type": "text", "text": reply.text]], "isError": !reply.ok] as [String: Any]
            default: answer["error"] = ["code": -32601, "message": "Not supported"] as [String: Any]
            }
            _ = write(answer, to: STDOUT_FILENO)
        }
        exit(0)
    }

    // MARK: Lines of JSON

    static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func write(_ object: [String: Any], to file: Int32) -> Bool {
        guard var data = try? JSONSerialization.data(withJSONObject: object) else { return false }
        data.append(10)
        return data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = Darwin.write(file, bytes.baseAddress! + sent, bytes.count - sent)
                if count <= 0 { return false }
                sent += count
            }
            return true
        }
    }

    private static func readLine(from file: Int32) -> Data? {
        var line = Data()
        var byte: UInt8 = 0
        while read(file, &byte, 1) == 1 {
            if byte == 10 { return line }
            line.append(byte)
            if line.count > 1_000_000 { return nil }
        }
        return nil
    }

    private static func withAddress(_ use: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return -1 }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                use($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }
}
