# iTunesLibrary

Use [ITLibrary](https://developer.apple.com/documentation/ituneslibrary/itlibrary)
for every library read. It reads the TV library without launching TV and has no
write API. The server uses its public interface only. [What it cannot do](#not-available)
lists the gaps that [AppleScript](APPLESCRIPT.md) fills.

Observations below are from macOS 27.2 with a library of purchased cloud items;
local files were not available to test.

## Ownership and access

The library runs on its own serial queue in the server process, and only value
records leave it. It does not use the main actor: `ITLibrary(apiVersion:)` makes a
synchronous call that does not return while macOS shows the Media & Apple Music
prompt, and on the main actor that wait stopped the watchdog heartbeat.

There is no call that asks for access and none that reports its state. An open that
has waited more than five seconds is treated as a pending prompt: requests answer
`NOT_AUTHORIZED` instead of queueing behind it. See [grants](SERVER.md#setup).

`allMediaItems` returns Music's items as well. Keep only `mediaKind` movie, home
video, and TV show; everything else, including music videos, is ignored.

## Snapshot

Reading every item takes about 1.2 seconds in a library of 12,000 items, almost
all of it in the first access to `allMediaItems` after `reloadData()`. One snapshot
of records therefore serves requests until any of:

- The library posts `ITLibraryDidChangeNotification`. It is one coarse distributed
  notification, delivered on a background thread, a few seconds after a change.
- This server writes through TV.
- Five minutes pass.

`unloadData()` is called once records are built, and `reloadData()` before the next
read. A change made in TV appeared in the next reload after the notification;
before it, the library still returned the old values.

## Identity

`persistentID` formatted as 16 uppercase hexadecimal digits equals the
`persistent ID` TV scripting reports for the same track. This held for every item
in the test library, and both sources listed the same items.

Shows are not objects in the library. A show is the set of episodes sharing
`videoInfo.series`, and its ID is the first 8 bytes of the SHA-256 of that title, so
renaming a show changes its ID. A season is `<show ID>/<number>`, with 0 for
episodes that have no season number.

## Fields

| Field               | Source and notes                                                             |
| ------------------- | ---------------------------------------------------------------------------- |
| `playStatus`        | `playStatus`; the framework's "none" means played. See below.                |
| `duration`          | `totalTime` in milliseconds, served in seconds.                              |
| `contentRating`     | Stored as `system\|label\|rank\|reason`; served as the label and the system. |
| `rating`            | 0 and computed ratings are served as absent.                                 |
| `seasonNumber`      | `videoInfo.season`; 0 is served as absent.                                   |
| `episodeNumber`     | `videoInfo.episodeOrder`. `episodeId` is `videoInfo.episode`, a string.      |
| `videoWidth/Height` | 0 for cloud items; served as absent.                                         |
| `fileSize`          | Reported for cloud items too.                                                |
| `location`          | Absent for cloud items, whose `locationType` is `REMOTE`.                    |

`playStatus` agreed with TV scripting for every item: unplayed when TV's `unplayed`
is true, otherwise played when the play count is above zero, otherwise partially
played. The server uses the same rule to describe an item it has just written,
before the library catches up.

## Not available

- Resume position and long description. The framework exports property names for
  both, but `value(forProperty:)` returned nil for them.
- Playback state.
- Any write.
- Whether a cloud item has been downloaded beyond `locationType`.
