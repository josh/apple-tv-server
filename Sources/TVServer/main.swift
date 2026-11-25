import Darwin
import Foundation
import Logging

let usage = """
  Usage: apple-tv-server

  Serves /graphql, /mcp, and /metrics on the sockets launchd hands it. Start it from a
  LaunchAgent plist; run directly, it exits.

  Socket labels: \(SocketLabel.allCases.map(\.rawValue).joined(separator: ", "))
  Environment variables:
  \(ConfigVariable.allCases.map { "  \($0.rawValue)" }.joined(separator: "\n"))

  See https://github.com/josh/apple-tv-server/blob/main/docs/SERVER.md
  """

// Reports a fatal error on stderr and exits.
func fail(_ error: Error) -> Never {
  FileHandle.standardError.write(Data("error: \(error)\n".utf8))
  exit(1)
}

// launchd starts the server and owns its sockets; TV_* environment variables in the
// plist configure it. The only arguments are --help and the developer dumps of the API
// docs.
Task.detached {
  do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    if arguments == ["--help"] || arguments == ["-h"] {
      print(usage)
    } else if arguments == ["--dump-mcp-tools"] {
      print(try mcpToolsJSON())
    } else if arguments == ["--dump-graphql-schema"] {
      print(try graphQLSchemaSDL())
    } else if !arguments.isEmpty {
      throw ServerError.internalError(
        "Use --help; the server is configured by TV_* variables in its launchd plist")
    } else {
      let config = try ServerConfig(environment: ProcessInfo.processInfo.environment)
      let sockets = try activateLaunchdSockets()
      if sockets.contains(where: { $0.label == .tailscaleServe }),
        config.tailscaleAppCapability == nil
      {
        throw ServerError.internalError(
          "The TailscaleServe socket requires \(ConfigVariable.tailscaleAppCapability.rawValue)")
      }
      serverLogger.logLevel = config.logLevel
      startMainActorWatchdog()
      // The library has no call that only asks for access: macOS asks on the first read,
      // which the metrics collector makes at startup. Until the user answers, the APIs
      // answer NOT_AUTHORIZED.
      observeLibraryChanges()
      try await serve(sockets: sockets, config: config)
    }

    exit(0)
  } catch {
    fail(error)
  }

}
// The main thread runs its run loop, which drains the main queue for the main actor. A
// run loop rather than dispatchMain: AppleScript waits for each Apple-event reply on the
// main run loop, and with the main thread parked in dispatchMain some replies were never
// seen, so the event timed out after TV had already applied it.
CFRunLoopRun()
