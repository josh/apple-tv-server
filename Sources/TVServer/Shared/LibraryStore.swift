import CryptoKit
import Foundation
import iTunesLibrary

import struct os.OSAllocatedUnfairLock

// iTunesLibrary reads the TV library without launching TV. Only Sendable records leave
// this file.
//
// The library has its own queue instead of the main actor: opening it waits inside the
// framework for as long as macOS shows its Media & Apple Music prompt, and that wait must
// not stall AppleScript or trip the main-actor watchdog.
//
// Reading every item takes about a second, so one snapshot serves requests until the
// library says it changed, this server writes to it, or the snapshot grows old.
private let snapshotMaxAge: Duration = .seconds(300)
private let settingsPath = "System Settings > Privacy & Security > Media & Apple Music"
private let libraryQueue = DispatchQueue(label: "apple-tv-server.library")

// Touched only on libraryQueue.
private final class LibraryState: @unchecked Sendable {
  var library: ITLibrary?
  var snapshot: (data: LibraryData, loaded: ContinuousClock.Instant)?
}
private let state = LibraryState()
private let snapshotStale = OSAllocatedUnfairLock(initialState: true)
private let openingSince = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)
// An open normally answers in under a second; one still waiting after this long is
// waiting for the user.
private let accessPromptAfter: Duration = .seconds(5)

// Whether the library has kept an open waiting, which is how a pending access prompt looks.
var libraryAccessPending: Bool {
  openingSince.withLock { $0.map { $0.duration(to: .now) > accessPromptAfter } ?? false }
}
// The next read reloads the library.
func invalidateLibrary() { snapshotStale.withLock { $0 = true } }

// The library posts one coarse notification for any change, on a background thread.
func observeLibraryChanges() {
  _ = DistributedNotificationCenter.default().addObserver(
    forName: NSNotification.Name.ITLibraryDidChange, object: nil, queue: nil
  ) { _ in
    serverLogger.debug("Library changed")
    invalidateLibrary()
  }
}

// Movies and episodes in the TV library, from the snapshot when it is current. While
// macOS is still asking the user for access, callers are told so instead of queueing
// behind the prompt. `allowStale` accepts a snapshot the library has since changed under,
// for callers that only need to identify an item and take its state from TV.
func currentLibrary(allowStale: Bool = false) async throws -> LibraryData {
  if libraryAccessPending {
    throw ServerError.notAuthorized(
      "macOS has not answered this server's request to read the media library; answer its Media & Apple Music prompt, or allow the server in \(settingsPath)"
    )
  }
  return try await withCheckedThrowingContinuation { continuation in
    libraryQueue.async {
      continuation.resume(
        with: Result { try autoreleasepool { try readLibrary(allowStale: allowStale) } })
    }
  }
}

private func readLibrary(allowStale: Bool) throws -> LibraryData {
  if allowStale, let snapshot = state.snapshot { return snapshot.data }
  // Cleared before loading, so a change that arrives during the load is not lost.
  let stale = snapshotStale.withLock { stale in
    defer { stale = false }
    return stale
  }
  if let snapshot = state.snapshot, !stale, snapshot.loaded.duration(to: .now) < snapshotMaxAge {
    return snapshot.data
  }
  do {
    let started = ContinuousClock.now
    let library = try openLibrary()
    let videos = library.allMediaItems.compactMap(VideoRecord.init)
    // The records are complete; the framework's copies are not needed until the next load.
    library.unloadData()
    let data = LibraryData(videos: videos)
    state.snapshot = (data, .now)
    serverLogger.debug(
      "Read library",
      metadata: [
        "movies": "\(data.movies.count)", "episodes": "\(data.episodes.count)",
        "duration_ms": "\(started.duration(to: .now) / .milliseconds(1))",
      ])
    return data
  } catch {
    invalidateLibrary()
    throw error
  }
}

// The process's library, reloaded when it was read before. macOS asks for Media & Apple
// Music access the first time: the open waits for the answer, and a refusal fails here.
private func openLibrary() throws -> ITLibrary {
  if let library = state.library {
    guard library.reloadData() else {
      throw ServerError.internalError("The media library could not be reloaded")
    }
    return library
  }
  openingSince.withLock { $0 = .now }
  defer { openingSince.withLock { $0 = nil } }
  do {
    let opened = try ITLibrary(apiVersion: "1.0")
    state.library = opened
    return opened
  } catch {
    let native = error as NSError
    throw ServerError.notAuthorized(
      "The media library could not be opened (\(native.domain) code \(native.code)); if access was refused, allow this server in \(settingsPath)"
    )
  }
}

// A stable, opaque identifier for a show: the library names shows only on their episodes.
func showIdentifier(_ title: String) -> String {
  SHA256.hash(data: Data(title.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
}

private func nonEmpty(_ text: String?) -> String? {
  guard let text, !text.isEmpty else { return nil }
  return text
}
private func positive(_ value: Int) -> Int? { value > 0 ? value : nil }

extension VideoRecord {
  // nil for anything but a movie, home video, or TV episode.
  fileprivate init?(_ item: ITLibMediaItem) {
    switch item.mediaKind {
    case .kindMovie: kind = .movie
    case .kindHomeVideo: kind = .homeVideo
    case .kindTVShow: kind = .episode
    default: return nil
    }
    id = String(format: "%016llX", item.persistentID.uint64Value)
    title = item.title
    sortTitle = nonEmpty(item.sortTitle)
    genre = nonEmpty(item.genre)
    year = positive(item.year)
    releaseDate = item.releaseDate
    addedDate = item.addedDate
    modifiedDate = item.modifiedDate
    duration = item.totalTime > 0 ? Double(item.totalTime) / 1000 : nil
    summary = nonEmpty(item.description)
    comments = nonEmpty(item.comments)
    // Stored as "system|label|rank|reason", such as "mpaa|PG-13|300|".
    let ratingParts = (item.contentRating ?? "").split(
      separator: "|", omittingEmptySubsequences: false)
    if ratingParts.count >= 2 {
      contentRatingSystem = nonEmpty(String(ratingParts[0]))
      contentRating = nonEmpty(String(ratingParts[1]))
    } else {
      contentRatingSystem = nil
      contentRating = nonEmpty(item.contentRating)
    }
    // A computed rating is TV's guess from the album, not something the user set.
    rating = item.isRatingComputed ? nil : positive(item.rating)
    switch item.playStatus {
    case .unplayed: playStatus = .unplayed
    case .partiallyPlayed: playStatus = .partiallyPlayed
    default: playStatus = .played
    }
    playCount = item.playCount
    lastPlayedDate = item.lastPlayedDate
    let video = item.videoInfo
    hd = video?.isHD ?? false
    videoWidth = positive(video?.videoWidth ?? 0)
    videoHeight = positive(video?.videoHeight ?? 0)
    purchased = item.isPurchased
    drmProtected = item.isDRMProtected
    cloud = item.isCloud
    switch item.locationType {
    case .file: locationType = .file
    case .URL: locationType = .url
    case .remote: locationType = .remote
    default: locationType = .unknown
    }
    location = item.location?.absoluteString
    fileSize = item.fileSize > 0 ? Int(clamping: item.fileSize) : nil
    artworkAvailable = item.hasArtworkAvailable
    if kind == .episode {
      showTitle = nonEmpty(video?.series)
      sortShowTitle = nonEmpty(video?.sortSeries)
      showId = showTitle.map(showIdentifier)
      seasonNumber = positive(video?.season ?? 0)
      episodeNumber = positive(video?.episodeOrder ?? 0)
      episodeId = nonEmpty(video?.episode)
    } else {
      showTitle = nil
      sortShowTitle = nil
      showId = nil
      seasonNumber = nil
      episodeNumber = nil
      episodeId = nil
    }
  }
}
