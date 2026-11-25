# apple-tv-server

A Swift HTTP server for reading the movies and TV shows in the macOS TV library and
changing their watch state through GraphQL and MCP, with Prometheus metrics for
library counts. iTunesLibrary reads the library in the server process; TV scripting
supplies resume positions, playback state, and writes.

| Endpoint        | Documentation                                            |
| --------------- | -------------------------------------------------------- |
| `POST /graphql` | [GraphQL](docs/GRAPHQL.md), [schema](docs/tv.graphql)    |
| `POST /mcp`     | [MCP](docs/MCP.md), [tool catalog](docs/mcp-tools.json)  |
| `GET /metrics`  | [Metrics](docs/METRICS.md), [example](docs/metrics.prom) |

## Running

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.github.josh.apple-tv-server</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/local/bin/apple-tv-server</string>
  </array>
  <key>Sockets</key>
  <dict>
    <key>Listeners</key>
    <dict>
      <key>SockPathName</key>
      <string>/Users/you/Library/Application Support/apple-tv-server/server.sock</string>
      <key>SockPathMode</key>
      <integer>384</integer>
    </dict>
  </dict>
</dict>
</plist>
```

See [Server](docs/SERVER.md) for setup, the two macOS grants it needs, sockets, and
configuration.
