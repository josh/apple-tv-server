import Foundation

// A movie or episode as MCP returns it. Search results come from the library alone;
// single-item reads and writes also ask TV, and carry what only scripting provides.
struct MCPVideo: Encodable {
  let record: VideoRecord
  let resumePosition: Double?
  let longDescription: String?

  init(record: VideoRecord) {
    self.record = record
    resumePosition = nil
    longDescription = nil
  }
  init(detail: VideoDetail) {
    record = detail.record
    resumePosition = detail.resumePosition
    longDescription = detail.longDescription
  }

  enum CodingKeys: String, CodingKey {
    case id, kind, title, sortTitle, genre, year, releaseDate, addedDate, modifiedDate, duration
    case description, longDescription, comments, contentRating, contentRatingSystem, rating
    case playStatus, playCount, lastPlayedDate, resumePosition, hd, videoWidth, videoHeight
    case purchased, drmProtected, cloud, locationType, location, fileSize, artworkAvailable
    case showId, showTitle, seasonNumber, episodeNumber, episodeId
  }
  // Optional fields are omitted when absent.
  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(record.id, forKey: .id)
    try c.encode(record.kind, forKey: .kind)
    try c.encode(record.title, forKey: .title)
    try c.encodeIfPresent(record.sortTitle, forKey: .sortTitle)
    try c.encodeIfPresent(record.genre, forKey: .genre)
    try c.encodeIfPresent(record.year, forKey: .year)
    try c.encodeIfPresent(record.releaseDate.map(timestamp), forKey: .releaseDate)
    try c.encodeIfPresent(record.addedDate.map(timestamp), forKey: .addedDate)
    try c.encodeIfPresent(record.modifiedDate.map(timestamp), forKey: .modifiedDate)
    try c.encodeIfPresent(record.duration, forKey: .duration)
    try c.encodeIfPresent(record.summary, forKey: .description)
    try c.encodeIfPresent(longDescription, forKey: .longDescription)
    try c.encodeIfPresent(record.comments, forKey: .comments)
    try c.encodeIfPresent(record.contentRating, forKey: .contentRating)
    try c.encodeIfPresent(record.contentRatingSystem, forKey: .contentRatingSystem)
    try c.encodeIfPresent(record.rating, forKey: .rating)
    try c.encode(record.playStatus, forKey: .playStatus)
    try c.encode(record.playCount, forKey: .playCount)
    try c.encodeIfPresent(record.lastPlayedDate.map(timestamp), forKey: .lastPlayedDate)
    try c.encodeIfPresent(resumePosition, forKey: .resumePosition)
    try c.encode(record.hd, forKey: .hd)
    try c.encodeIfPresent(record.videoWidth, forKey: .videoWidth)
    try c.encodeIfPresent(record.videoHeight, forKey: .videoHeight)
    try c.encode(record.purchased, forKey: .purchased)
    try c.encode(record.drmProtected, forKey: .drmProtected)
    try c.encode(record.cloud, forKey: .cloud)
    try c.encode(record.locationType, forKey: .locationType)
    try c.encodeIfPresent(record.location, forKey: .location)
    try c.encodeIfPresent(record.fileSize, forKey: .fileSize)
    try c.encode(record.artworkAvailable, forKey: .artworkAvailable)
    try c.encodeIfPresent(record.showId, forKey: .showId)
    try c.encodeIfPresent(record.showTitle, forKey: .showTitle)
    try c.encodeIfPresent(record.seasonNumber, forKey: .seasonNumber)
    try c.encodeIfPresent(record.episodeNumber, forKey: .episodeNumber)
    try c.encodeIfPresent(record.episodeId, forKey: .episodeId)
  }
}
