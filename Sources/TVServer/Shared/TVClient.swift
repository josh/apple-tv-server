import Foundation

// AppleScript runs as one main-actor job; the pool releases its temporaries. Only
// Sendable records come back.
func onMainActor<T: Sendable>(_ body: @MainActor () throws -> T) async throws -> T {
  try await MainActor.run { try autoreleasepool(invoking: body) }
}

// Which API type an ID must belong to: a movie ID is not an episode.
enum VideoScope: String, Sendable {
  case movie, episode
  func find(_ id: String, in data: LibraryData) -> VideoRecord? {
    self == .movie ? data.movie(id: id) : data.episode(id: id)
  }
  // The video with this ID. Its watch state comes from TV afterward, so a snapshot the
  // library has since changed under is enough to identify it; only an ID the snapshot
  // lacks costs a reload.
  func find(_ id: String) async throws -> VideoRecord? {
    if let record = find(id, in: try await currentLibrary(allowStale: true)) { return record }
    return find(id, in: try await currentLibrary())
  }
}

extension VideoRecord {
  // The record with TV's own view of its watch state, which is newer than the snapshot
  // and correct even before the library reports a write. The library calls a video
  // partially played once it is no longer unplayed but has not been played through.
  func applying(_ state: TrackState) -> VideoRecord {
    var copy = self
    copy.playCount = state.playCount
    copy.lastPlayedDate = state.lastPlayedDate
    copy.rating = state.rating > 0 ? state.rating : nil
    copy.playStatus =
      state.unplayed ? .unplayed : state.playCount > 0 ? .played : .partiallyPlayed
    return copy
  }
}
private func detail(_ record: VideoRecord, _ state: TrackState) -> VideoDetail {
  VideoDetail(
    record: record.applying(state), resumePosition: state.resumePosition,
    longDescription: state.longDescription)
}

// One video with its scripting-only fields; nil when the library has no such video. A
// video scripting cannot see is returned without those fields.
func readVideoDetail(id: String, scope: VideoScope) async throws -> VideoDetail? {
  guard let record = try await scope.find(id) else { return nil }
  guard let state = try await onMainActor({ try readTrackState(id: record.id) }) else {
    return VideoDetail(record: record, resumePosition: nil, longDescription: nil)
  }
  return detail(record, state)
}

// Changes a video's watch state through TV and returns it as TV then reports it.
func writeWatchState(id: String, scope: VideoScope, input: WatchStateInput) async throws
  -> VideoDetail
{
  guard let record = try await scope.find(id) else {
    throw ServerError.notFound("no \(scope.rawValue) has this id")
  }
  let changes = try watchStateChanges(input, duration: record.duration)
  let state = try await onMainActor {
    // The snapshot is dropped even when TV reports a failure: part of the change may
    // have been stored.
    defer { invalidateLibrary() }
    return try writeTrackState(id: record.id, changes: changes)
  }
  return detail(record, state)
}

func nowPlaying() async throws -> NowPlaying { try await onMainActor { try readNowPlaying() } }
