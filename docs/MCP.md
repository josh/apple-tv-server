# MCP

`POST /mcp` accepts one JSON-RPC 2.0 message using protocol `2025-11-25`.
Supports `initialize`, `ping`, `tools/list`, `tools/call`, and accepted notifications
(HTTP 202). GET returns 405. Stateless: no session header, SSE stream, server
requests, or resumability.

Send `Content-Type: application/json`, `Accept: application/json, text/event-stream`,
and, after initialization, `MCP-Protocol-Version: 2025-11-25`.

```sh
curl --unix-socket /path/to/server.sock http://localhost/mcp \
  -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
  --data '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"example","version":"1"}}}'
```

`tools/list` returns current descriptions and input/output schemas; the
[catalog](mcp-tools.json) is an export. Annotations do not grant permission.
The server requires `rw` for any tool without `readOnlyHint: true`.

## Tools

| Tool                               | Reads from | Launches TV   |
| ---------------------------------- | ---------- | ------------- |
| `movies_search`, `episodes_search` | Library    | No            |
| `shows_list`, `shows_get`          | Library    | No            |
| `library_summary`                  | Library    | No            |
| `movies_get`, `episodes_get`       | Both       | Yes           |
| `movies_update`, `episodes_update` | Both       | Yes           |
| `playback_get`                     | Scripting  | No; see below |

Search results come from the library alone, so they omit `resumePosition` and
`longDescription`. `movies_get` and `episodes_get` add them, and report the watch
state TV has at that moment, which can be newer than the library snapshot. An item
scripting cannot see is returned without those two fields.

`playback_get` answers `STOPPED` with `appRunning: false` when TV is not running,
without launching it. Its `video` is null unless a library video is loaded.

The update tools follow the [watch state rules](GRAPHQL.md#watch-state).

## Inputs and results

Reject unknown argument fields and explicit null anywhere in tool arguments,
including nested values; omit optional inputs instead. Pagination cursors are
decimal offsets, not snapshots: keep filters, ordering, and limit unchanged, and
expect concurrent changes to affect later pages.

Optional stored values are omitted when absent. A missing item is null in `*_get`
results; a missing item in an update is `NOT_FOUND`.

Successful calls return `structuredContent` and matching JSON text. Tool failures
set `isError: true` and omit `structuredContent`. Application errors return JSON
text shaped as `{"error":{"code":"...","message":"..."}}`; permission denials
return plain text. See [error codes](SERVER.md#errors).
Unknown tools and protocol/dispatch failures use JSON-RPC errors instead of tool
results. A successful HTTP response alone does not establish tool success.
