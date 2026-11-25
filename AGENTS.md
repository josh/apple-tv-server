# Agents

- Live writes must stay within the user's authorized test scope. Use explicit IDs, change only the items the user named for testing, record their watch state first, and restore it afterward with a verified re-read.
- Reads through iTunesLibrary must not launch TV.app; only an API request that needs scripting may.
- Never set `unplayed` to true on a cloud item in a test: TV resets its play count and will not accept it back. Test writes with `rating` and `resumePosition`.
- A rebuilt binary is ad-hoc signed and macOS asks again for Media & Apple Music and Automation access; batch changes before relaunching the dev LaunchAgent.
- Prefer existing dependencies. Do not add permanent unit/integration tests unless requested.

Regenerate the GraphQL schema and MCP tool catalog after changing either:

```sh
swift run apple-tv-server --dump-graphql-schema >docs/tv.graphql
swift run apple-tv-server --dump-mcp-tools >docs/mcp-tools.json
prettier --write docs/tv.graphql docs/mcp-tools.json
```
