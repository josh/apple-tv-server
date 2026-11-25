# AppleScript

Resume positions, long descriptions, playback state, and every write use TV's
[scripting dictionary](TV.sdef) through
[NSAppleScript](https://developer.apple.com/documentation/foundation/nsapplescript)
in the server process on the main actor. This launches TV when it is not running and
requires Automation permission separately from Media & Apple Music access.

Compile fixed scripts once and pass client values as typed Apple-event arguments,
never source text. Persistent IDs are checked to be 16 hexadecimal digits before
they are sent.

Observations below are from macOS 27.2 with a library of purchased cloud items,
which scripting presents as `shared track`s; local file tracks were not available
to test.

## Main run loop

The main thread runs `CFRunLoopRun()`, not `dispatchMain()`. AppleScript waits for
each Apple-event reply on the main run loop. With the main thread parked in
`dispatchMain()`, about one event in ten timed out after 15 seconds although TV
had answered and was idle, and a write reported as failed had been applied. With a
run loop, 70 consecutive writes each finished in a third of a second.

## Reads

A property is read for every track of the library playlist in one event, with the
persistent IDs read before and after; counts must match and each ID must be
unchanged, or the read fails. This takes about 0.3 seconds for 2,400 tracks.
`missing value` becomes null.

A single item is read by `every track of library playlist 1 whose persistent ID is`
the ID, in the same handler that performs writes. A track scripting cannot find is
`NOT_FOUND` on a write and is returned without the scripting fields on a read.

Playback state is asked only when TV is already running. Variables in scripts
avoid TV's own terms: inside the `tell` block, `position` named an application
property and `set position to` was an error.

## Dates

TV sends a date as local wall-clock seconds since 1904, converted with the UTC
offset in force when the event is sent, not the one in force on that date.
`NSAppleEventDescriptor.dateValue` converts back with the date's own offset, so a
date on the other side of a daylight-saving change comes out an hour wrong. The
server removes the current offset itself, which matched the library's value.

## Writes

One handler finds the track, sets the requested properties, and returns the
track's state, so a write and its readback are one script. The play count is set
first, because it is the one TV may refuse, and `unplayed` last. Each requested
value is compared with the readback (resume positions within one second).

| Property       | Cloud item                                                        |
| -------------- | ----------------------------------------------------------------- |
| `unplayed`     | Accepted. Setting true also zeroes `played count` and `bookmark`. |
| `rating`       | Accepted.                                                         |
| `bookmark`     | Accepted.                                                         |
| `played count` | Refused with -54, "File permission error".                        |
| `played date`  | Refused with -54; the server does not offer it.                   |

Setting `unplayed` to false on a track with no plays leaves the count at 0, which
the library reports as partially played. Because the count cannot be set, marking
a cloud item unwatched cannot be undone through scripting. TV's own Mark as Watched
command does what scripting cannot: it set the count to 1, and the played date to
the moment it was chosen.

| Error               | Reported as                                                   |
| ------------------- | ------------------------------------------------------------- |
| -1743               | `NOT_AUTHORIZED`: Automation of TV is not allowed.            |
| -1728               | `NOT_FOUND`: scripting cannot see the item.                   |
| -54, -10006, -10003 | `UNSUPPORTED_OPERATION`: TV refused the change.               |
| -1712 on a write    | `WRITE_APPLIED`: TV did not answer; the change may be stored. |
| A value not kept    | `WRITE_APPLIED`, naming the fields.                           |
| Anything else       | `INTERNAL`, with the code.                                    |

The library snapshot is dropped after every write attempt. The write's response is
built from TV's readback, so it is right before the library reports the change.
