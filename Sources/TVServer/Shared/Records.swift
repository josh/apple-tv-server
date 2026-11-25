import Foundation

// Codes are the client contract. GraphQL reports them in extensions.code and
// MCP in the error payload; the message is a sentence for people.
enum ErrorCode: String, Encodable, Sendable {
  case invalidArgument = "INVALID_ARGUMENT"
  case notFound = "NOT_FOUND"
  case forbidden = "FORBIDDEN"
  case notAuthorized = "NOT_AUTHORIZED"
  case unsupportedOperation = "UNSUPPORTED_OPERATION"
  case writeFailed = "WRITE_FAILED"
  case writeApplied = "WRITE_APPLIED"
  case internalError = "INTERNAL"
}
struct ServerError: Error, CustomStringConvertible, Sendable {
  let code: ErrorCode
  let message: String
  var description: String { message }
  static func invalidArgument(_ message: String) -> Self {
    .init(code: .invalidArgument, message: message)
  }
  static func notFound(_ message: String) -> Self { .init(code: .notFound, message: message) }
  static func forbidden(_ message: String) -> Self { .init(code: .forbidden, message: message) }
  static func notAuthorized(_ message: String) -> Self {
    .init(code: .notAuthorized, message: message)
  }
  static func unsupportedOperation(_ message: String) -> Self {
    .init(code: .unsupportedOperation, message: message)
  }
  static func writeFailed(_ message: String) -> Self { .init(code: .writeFailed, message: message) }
  static func writeApplied(_ message: String) -> Self {
    .init(code: .writeApplied, message: message)
  }
  static func internalError(_ message: String) -> Self {
    .init(code: .internalError, message: message)
  }
}

// What a library video is. Movies and home videos are served as movies; raw values are
// the API spelling.
enum VideoKind: String, CaseIterable, Codable, Sendable {
  case movie = "MOVIE"
  case homeVideo = "HOME_VIDEO"
  case episode = "EPISODE"
}
// How far the video has been watched, as the library tracks it.
enum PlayStatus: String, CaseIterable, Codable, Sendable {
  case unplayed = "UNPLAYED"
  case partiallyPlayed = "PARTIALLY_PLAYED"
  case played = "PLAYED"
}
// Where the video's media is.
enum LocationType: String, CaseIterable, Codable, Sendable {
  case file = "FILE"
  case url = "URL"
  case remote = "REMOTE"
  case unknown = "UNKNOWN"
}

// One movie, home video, or TV episode. The same record backs the Movie and Episode API
// types; the episode fields are nil for movies.
struct VideoRecord: Sendable {
  let id: String
  let kind: VideoKind
  let title: String
  let sortTitle: String?
  let genre: String?
  let year: Int?
  let releaseDate, addedDate, modifiedDate: Date?
  let duration: Double?
  let summary: String?
  let comments: String?
  let contentRating, contentRatingSystem: String?
  var rating: Int?
  var playStatus: PlayStatus
  var playCount: Int
  var lastPlayedDate: Date?
  let hd: Bool
  let videoWidth, videoHeight: Int?
  let purchased, drmProtected, cloud: Bool
  let locationType: LocationType
  let location: String?
  let fileSize: Int?
  let artworkAvailable: Bool
  let showId, showTitle, sortShowTitle: String?
  let seasonNumber, episodeNumber: Int?
  let episodeId: String?

  var isMovie: Bool { kind != .episode }
  // The name the title sorts by, as TV does: the sort title when the library has one.
  var titleKey: String { (sortTitle ?? title).lowercased() }
}

struct SeasonRecord: Encodable, Sendable {
  let id: String
  let showId: String
  let number: Int?
  let episodeCount, unplayedEpisodeCount: Int
  enum CodingKeys: String, CodingKey { case id, showId, number, episodeCount, unplayedEpisodeCount }
}
// A TV show, derived from its episodes: the library stores only episodes.
struct ShowRecord: Encodable, Sendable {
  let id: String
  let title: String
  let sortTitle: String?
  let genre: String?
  let episodeCount, unplayedEpisodeCount: Int
  let seasons: [SeasonRecord]
  let addedDate, lastPlayedDate: Date?

  var titleKey: String { (sortTitle ?? title).lowercased() }

  enum CodingKeys: String, CodingKey {
    case id, title, sortTitle, genre, episodeCount, unplayedEpisodeCount, seasons, addedDate
    case lastPlayedDate
  }
  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(id, forKey: .id)
    try c.encode(title, forKey: .title)
    try c.encodeIfPresent(sortTitle, forKey: .sortTitle)
    try c.encodeIfPresent(genre, forKey: .genre)
    try c.encode(episodeCount, forKey: .episodeCount)
    try c.encode(unplayedEpisodeCount, forKey: .unplayedEpisodeCount)
    try c.encode(seasons, forKey: .seasons)
    try c.encodeIfPresent(addedDate.map(timestamp), forKey: .addedDate)
    try c.encodeIfPresent(lastPlayedDate.map(timestamp), forKey: .lastPlayedDate)
  }
}

// One read of the library: every movie and episode, and the shows derived from them.
struct LibraryData: Sendable {
  let movies: [VideoRecord]
  let episodes: [VideoRecord]
  let shows: [ShowRecord]
  private let byID: [String: VideoRecord]

  init(videos: [VideoRecord]) {
    movies = videos.filter(\.isMovie)
    episodes = videos.filter { !$0.isMovie }
    shows = deriveShows(episodes)
    byID = Dictionary(videos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
  }
  func video(id: String) -> VideoRecord? { byID[normalizedID(id)] }
  func movie(id: String) -> VideoRecord? { video(id: id).flatMap { $0.isMovie ? $0 : nil } }
  func episode(id: String) -> VideoRecord? { video(id: id).flatMap { $0.isMovie ? nil : $0 } }
  func show(id: String) -> ShowRecord? { shows.first { $0.id == id } }
}
// Persistent IDs are 16 hexadecimal digits; the library and TV spell them in uppercase.
func normalizedID(_ id: String) -> String { id.uppercased() }

private func deriveShows(_ episodes: [VideoRecord]) -> [ShowRecord] {
  Dictionary(grouping: episodes.filter { $0.showId != nil }, by: { $0.showId! }).map {
    id, items in
    let first = items[0]
    let genres = Dictionary(grouping: items.compactMap(\.genre), by: { $0 })
    let seasons = Dictionary(grouping: items, by: { $0.seasonNumber ?? 0 }).map { number, items in
      SeasonRecord(
        id: "\(id)/\(number)", showId: id, number: number == 0 ? nil : number,
        episodeCount: items.count,
        unplayedEpisodeCount: items.count { $0.playStatus == .unplayed })
    }
    return ShowRecord(
      id: id, title: first.showTitle ?? "", sortTitle: first.sortShowTitle,
      // The genre most episodes carry; ties resolve alphabetically so reads agree.
      genre: genres.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key,
      episodeCount: items.count,
      unplayedEpisodeCount: items.count { $0.playStatus == .unplayed },
      seasons: seasons.sorted { ($0.number ?? 0) < ($1.number ?? 0) },
      addedDate: items.compactMap(\.addedDate).max(),
      lastPlayedDate: items.compactMap(\.lastPlayedDate).max())
  }.sorted { $0.id < $1.id }
}

// Counts for one kind of video across the whole library.
struct KindSummary: Encodable, Sendable {
  let total, unplayed, partiallyPlayed, played: Int
  let durationSeconds, unplayedDurationSeconds: Double
  enum CodingKeys: String, CodingKey {
    case total, unplayed, partiallyPlayed, played, durationSeconds, unplayedDurationSeconds
  }
  init(_ items: [VideoRecord]) {
    total = items.count
    unplayed = items.count { $0.playStatus == .unplayed }
    partiallyPlayed = items.count { $0.playStatus == .partiallyPlayed }
    played = items.count { $0.playStatus == .played }
    durationSeconds = items.reduce(0) { $0 + ($1.duration ?? 0) }
    unplayedDurationSeconds = items.filter { $0.playStatus == .unplayed }.reduce(0) {
      $0 + ($1.duration ?? 0)
    }
  }
}
struct LibrarySummary: Encodable, Sendable {
  let movies, episodes: KindSummary
  let shows: Int
  enum CodingKeys: String, CodingKey { case movies, episodes, shows }
  init(_ data: LibraryData) {
    movies = KindSummary(data.movies)
    episodes = KindSummary(data.episodes)
    shows = data.shows.count
  }
}

// What TV is doing; raw values are the API spelling.
enum PlayerState: String, CaseIterable, Codable, Sendable {
  case stopped = "STOPPED"
  case playing = "PLAYING"
  case paused = "PAUSED"
  case fastForwarding = "FAST_FORWARDING"
  case rewinding = "REWINDING"
}
// TV's player, read through scripting. `videoId` is the persistent ID of the current
// track, which may not be a library video.
struct NowPlaying: Sendable {
  let appRunning: Bool
  let state: PlayerState
  let videoId: String?
  let position: Double?
}

// A track's watch state as TV reports it through scripting.
struct TrackState: Sendable {
  let id: String
  let unplayed: Bool
  let playCount: Int
  let lastPlayedDate: Date?
  let rating: Int
  let resumePosition: Double
  let longDescription: String?
}
// A video with the fields only scripting provides, read for one item.
struct VideoDetail: Sendable {
  let record: VideoRecord
  let resumePosition: Double?
  let longDescription: String?
}
