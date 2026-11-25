# Server

Requires macOS 14+. Serves `POST /graphql`, `POST /mcp`, and `GET /metrics`.
`swift build -c release` produces `.build/release/apple-tv-server`.

## Setup

launchd owns the sockets and starts the server on connection, including after
exit. Direct launch is refused. Use absolute executable/socket paths (`~` is not
expanded); Unix socket paths have a 104-byte limit. Adjust this LaunchAgent to
the installed binary and user, and create its socket directory:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.github.josh.apple-tv-server</string>
  <key>ProgramArguments</key>
  <array><string>/usr/local/bin/apple-tv-server</string></array>
  <key>Sockets</key><dict>
    <key>Listeners</key><dict>
      <key>SockPathName</key><string>/Users/you/Library/Application Support/apple-tv-server/server.sock</string>
      <key>SockPathMode</key><integer>384</integer>
    </dict>
  </dict>
</dict></plist>
```

Save as `~/Library/LaunchAgents/com.github.josh.apple-tv-server.plist`, then load:

```sh
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.github.josh.apple-tv-server.plist
```

The executable embeds `NSAppleMusicUsageDescription` and
`NSAppleEventsUsageDescription` in its `__TEXT,__info_plist` section. Both
frameworks stay in this process so each grant belongs to the executable launchd
runs. A rebuilt ad-hoc signed binary is a new executable to macOS and is asked for
access again; sign with a stable identity to keep the grants.

The server needs two separate grants:

| Grant               | Used for                                                    | Asked                                     |
| ------------------- | ----------------------------------------------------------- | ----------------------------------------- |
| Media & Apple Music | Every library read, through iTunesLibrary.                  | At startup, by the first metrics read.    |
| Automation of TV    | Resume positions, long descriptions, playback state, writes | The first time a request needs scripting. |

iTunesLibrary has no call that only asks for access, and none that reports the
state: opening the library is what makes macOS ask, and the open waits until the
user answers. While it waits, `/graphql` and `/mcp` answer `NOT_AUTHORIZED` with a
message naming the prompt, `tv_library_access_pending` reports 1, and metrics stay
available. A refusal does not exit the process, because launchd would only start it
again into the same refusal; the library is retried by the metrics collector.

Library reads never launch TV. Requests that need scripting do, and without the
Automation grant they answer `NOT_AUTHORIZED`; see [AppleScript](APPLESCRIPT.md).

## Sockets

At least one `Sockets` label is required; each may hold multiple sockets. Use
`SockPathName`/`SockPathMode` for Unix or `SockNodeName`/`SockServiceName` for TCP.
Only `TailscaleServe` checks grants; other labels grant fixed access. Excluded
endpoints or missing grants return 403.

| Label            | Access                                                             |
| ---------------- | ------------------------------------------------------------------ |
| `Listeners`      | All endpoints, including writes. Restrict who can connect.         |
| `Metrics`        | `/metrics` only.                                                   |
| `GraphQL`        | `/graphql`, including writes.                                      |
| `MCP`            | `/mcp`, including writes.                                          |
| `TailscaleServe` | Checks `Tailscale-App-Capabilities` for the configured capability. |

For `TailscaleServe`, a Unix socket with `SockPathName` and `SockPathMode` 384 is
recommended:

```sh
tailscale serve --bg --https=443 --accept-app-caps=example.com/cap/tv unix:/path/to/tailscale-serve.sock
```

`tailscaled` must run as root or as the socket's owner to open it. The sandboxed
Mac App Store build cannot use Unix sockets; use `SockNodeName=127.0.0.1`,
`SockServiceName=8174`, and an `http://127.0.0.1:8174` target instead. Any local
process can reach a loopback port and forge the capability header.

Capability grants are a list of objects mapping `graphql`/`mcp` to `r` or `rw`,
and `metrics` to `r`, under the configured capability key:

```json
{
  "example.com/cap/tv": [{ "graphql": "r", "mcp": "rw", "metrics": "r" }]
}
```

Combine grants using the greatest access per endpoint; omitted endpoints get none.
Unknown API names/levels, `metrics: "rw"`, malformed headers, or headers over
16 KiB deny access. Accept plain JSON or RFC 2047 UTF-8 Q-encoded header values.
Only a trusted Tailscale Serve proxy may reach this socket: the header is its
assertion of identity and access, not a credential the server verifies independently.

No built-in authentication or TLS beyond socket access: keep direct sockets private
and use Tailscale Serve remotely.

## Configuration

Configuration comes only from the plist's `EnvironmentVariables`. Invalid values
prevent startup; other environment variables are ignored.

| Variable                      | Default      | Value                                                                        |
| ----------------------------- | ------------ | ---------------------------------------------------------------------------- |
| `TV_TAILSCALE_APP_CAPABILITY` | None         | `domain/path`; required for `TailscaleServe`.                                |
| `TV_ALLOWED_ORIGINS`          | None         | Space-separated `http(s)://host[:port]` origins.                             |
| `TV_EXIT_WHEN_IDLE_SECONDS`   | Stay running | 1–86400 seconds without open connections.                                    |
| `TV_LOG_LEVEL`                | `info`       | Minimum: `trace`, `debug`, `info`, `notice`, `warning`, `error`, `critical`. |
| `TV_METRICS_INTERVAL_SECONDS` | `3600`       | Delay after collection, 1–604800 seconds.                                    |

## HTTP

HTTP/1.1 supports concurrent requests, keep-alive, and chunked bodies. JSON POSTs
require `Content-Type: application/json` (415 otherwise). Bodies over 1 MiB,
including chunked uploads, receive 413.

Host is not validated. An unlisted `Origin` receives 403; allowed origins receive
CORS headers and OPTIONS preflight support. Configured origins cannot contain
paths, queries, fragments, or credentials; default ports are removed.
Repeated `Origin`, `Content-Type`, or `Tailscale-App-Capabilities` headers return
400 rather than choosing a value.

## Deadlines and recovery

GraphQL/MCP handlers have a 60-second deadline after the body is collected.
Expiry cancels their task and returns 504 without waiting for it to finish.
Cancellation cannot interrupt a synchronous native call or undo a save, so work
may finish after the timeout. Refetch before retrying writes.

An independent watchdog checks the main actor every 10 seconds and exits with
status 1 after more than 120 seconds without a heartbeat. This lets launchd recover
from an Apple event that blocks the actor; an HTTP deadline alone cannot free it.
Library reads run on their own queue and do not hold the actor.
Idle exit counts open connections, including keep-alive connections, rather than
time since the last request.

## Errors

| Code                    | Meaning                                                                          |
| ----------------------- | -------------------------------------------------------------------------------- |
| `INVALID_ARGUMENT`      | Invalid input; nothing saved.                                                    |
| `NOT_AUTHORIZED`        | A grant is missing or still pending; the message says which and how to allow it. |
| `NOT_FOUND`             | No such item, or TV scripting cannot see it.                                     |
| `UNSUPPORTED_OPERATION` | TV refused the change, as it does for a play count on a cloud item.              |
| `WRITE_APPLIED`         | TV did not keep every value, or did not answer; the change may be stored.        |
| `INTERNAL`              | Unexpected failure, including Apple-event errors; message includes the code.     |

On `WRITE_APPLIED`, refetch the item and apply only the missing changes. A watch
state write is one Apple event with no rollback.

## Limits

The library is read as a whole and kept as a snapshot for up to five minutes; it is
reloaded sooner when the library reports a change or this server writes to it. A
read can therefore lag a change made in TV until the library announces it. Shows
have no identity of their own in the library: a show's ID is derived from its
title, so renaming a show changes its ID.
