import AppKit

signal(SIGPIPE, SIG_IGN)
let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.first == "--mcp" {
    Bridge.runMCP()
} else if arguments.first == "--call", arguments.count >= 2 {
    // Example: Momo --call open_app '{"name":"Notes"}'
    let args = arguments.count > 2 ? Bridge.object(Data(arguments[2].utf8)) ?? [:] : [:]
    let reply = Bridge.send(arguments[1], args)
    print(reply.text)
    exit(reply.ok ? 0 : 1)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
