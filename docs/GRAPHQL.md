# GraphQL

`POST /graphql`. The [schema](tv.graphql) documents types, fields, inputs, and
validation. No subscriptions.

```sh
curl --unix-socket /path/to/server.sock http://localhost/graphql \
  -H 'Content-Type: application/json' \
  --data '{"query":"{ episodes(limit: 10, filter: {playStatuses: [UNPLAYED]}) { totalCount items { id showTitle seasonNumber episodeNumber title } } }"}'
```

The endpoint follows [GraphQL over HTTP](https://http-spec.graphql.org/September2026/).
Responses use `application/graphql-response+json` when Accept allows it or is absent,
else `application/json` on 2xx; Accept without either returns 406.

Null `variables`/`operationName` mean absent. Request errors carry no `data`: a body
that is not JSON or a document that does not parse returns 400; a malformed envelope,
failed validation, an ambiguous operation, or variables that do not coerce return 422.
Other methods return 405 with `Allow: POST`. A read-only grant permits only the
selected query operation; mutations require write access (403). Execution errors use
HTTP 200 with `data` and `errors`; clients must inspect the body.

## Reads

`movies`, `shows`, `episodes`, their single-item forms, and `summary` come from the
library alone and never launch TV. Within a request the library is read once.

Three things come from TV scripting instead, and launch TV when it is not running:

- `resumePosition` and `longDescription` on `Movie` and `Episode`. Each is read for
  every track in one Apple event the first time a query selects it, so selecting it on
  a page of items costs the same as on one.
- Mutations.

`nowPlaying` also uses scripting but checks first whether TV is running: when it is
not, it answers `STOPPED` with `appRunning: false` and does not launch it.

Collections filter and sort before pagination. `limit` is 1–100 (default 50),
`offset` is nonnegative, and an offset beyond the end returns an empty page with
the full matching count. Pages across requests have no shared snapshot. Filter
criteria intersect; an empty list matches nothing. Date bounds are RFC 3339
timestamps or `YYYY-MM-DD` days meaning midnight in the host zone; `From` is
inclusive and `Before` exclusive, and an item without the date matches no bound.

Movies sort by title. Episodes sort by show, season, then episode number. Missing
values sort last and ties use the title, then the ID.

## Movies, shows, and episodes

`Movie` covers movies and home videos (`kind`). `Episode` is one TV episode.
`Show` and `Season` are derived from episodes, because the library stores only
episodes: a show exists while it has at least one episode in the library, its ID is
derived from its title, and its counts cover library episodes only. Episodes without
a season number form a season whose `number` is null; filter them with
`seasonNumbers: [0]`.

`playStatus` is `UNPLAYED`, `PARTIALLY_PLAYED`, or `PLAYED` as the library reports
it. `rating` is 1–100, 20 per star, and absent when unrated.

## Watch state

`updateMovie` and `updateEpisode` take an `id` and a `WatchStatePatch`. Only the
fields present change; the patch needs at least one and rejects null. `rating: 0`
removes a rating and `resumePosition: 0` clears the resume point.

| Field            | Effect                                                                            |
| ---------------- | --------------------------------------------------------------------------------- |
| `unplayed`       | `true` marks unwatched; `false` removes the mark. Applied after the other fields. |
| `playCount`      | Sets the play count. Refused for cloud items.                                     |
| `rating`         | 0–100.                                                                            |
| `resumePosition` | Seconds, at most the video's duration.                                            |

TV decides what each change means, and for items in the cloud library it is less
than the names suggest:

- `unplayed: true` also resets the play count to 0 and clears the resume position.
- `unplayed: false` does not add a play, so a never-played video becomes
  `PARTIALLY_PLAYED`, not `PLAYED`.
- `playCount` is refused with `UNSUPPORTED_OPERATION` and nothing changes. So a
  cloud item that is marked unwatched cannot be returned to `PLAYED` through this
  API; mark it watched in TV instead.
- There is no way to write the last-played date.

The change is one Apple event that also reads the values back; the mutation
returns the item as TV then reports it. It fails with `WRITE_APPLIED` when TV did
not keep a requested value, or did not answer in time, since the change may have
been stored. See [AppleScript](APPLESCRIPT.md#writes).
