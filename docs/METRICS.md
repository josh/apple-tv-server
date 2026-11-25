# Metrics

`GET /metrics` serves health and cached library counts in Prometheus text format
0.0.4. [metrics.prom](metrics.prom) is a synthetic example of every metric, type,
label, and help text; see the [format specification](https://prometheus.io/docs/instrumenting/exposition_formats/).

## Counts

Counts come from iTunesLibrary alone, so collecting them never launches TV.

| Metric                                                       | Labels                            |
| ------------------------------------------------------------ | --------------------------------- |
| `tv_movies`                                                  | `kind`, `play_status`, `location` |
| `tv_episodes`                                                | `play_status`, `location`         |
| `tv_movies_duration_seconds`, `tv_episodes_duration_seconds` | `play_status`                     |
| `tv_library_bytes`                                           | `kind`, `location`                |
| `tv_shows`                                                   | None                              |
| `tv_show_info`                                               | `show_id`, `title`                |
| `tv_show_episodes`                                           | `show_id`, `play_status`          |

`kind` is `movie`, `home_video`, or `episode`. `play_status` is `unplayed`,
`partially_played`, or `played`; the three partition every video, so they can be
summed. `location` is `local` for a file on this Mac and `cloud` otherwise. Every
label combination is emitted, including zeros.

Only `tv_show_info` includes titles; a show's ID is derived from its title, so a
renamed show is a new series. Labels exclude movie and episode titles and IDs.

## Refresh

Collect at startup, then wait `TV_METRICS_INTERVAL_SECONDS` (default 3600) after
each collection. Scrapes and API requests do not trigger collection. Counts remain
available during refresh and may lag by the interval plus collection time.

Before the first success or after failure, omit the library gauges and report
`tv_library_up 0`; health metrics remain. `tv_library_access_pending` is 1 while the
library has kept an open waiting for more than five seconds, which is how a pending
Media & Apple Music prompt looks; the first counts follow as soon as it is allowed.
Failures clear previous counts and retry after min(60 seconds, interval), doubling
up to the interval. The health series cover the current process; restarts reset
counters, and this collector keeps no disk cache.
