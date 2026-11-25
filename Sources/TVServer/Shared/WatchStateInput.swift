import Foundation

// Watch-state patch input, shared by the GraphQL mutations and the MCP update tools.
struct WatchStateInput: Decodable, Sendable {
  let unplayed: InputField<Bool>
  let playCount: InputField<Int>
  let rating: InputField<Int>
  let resumePosition: InputField<Double>
  let containsNull: Bool

  enum CodingKeys: String, CodingKey, CaseIterable {
    case unplayed, playCount, rating, resumePosition
  }
  init(from decoder: Decoder) throws {
    let c = try decoder.inputContainer(keyedBy: CodingKeys.self)
    unplayed = try c.field(.unplayed)
    playCount = try c.field(.playCount)
    rating = try c.field(.rating)
    resumePosition = try c.field(.resumePosition)
    containsNull = try c.containsNull()
  }
}

// Zero clears a rating or a resume position, so no field needs null.
func watchStateChanges(_ input: WatchStateInput, duration: Double?) throws -> WatchStateChanges {
  if input.containsNull {
    throw ServerError.invalidArgument("watch state patch values must not be null")
  }
  var result = WatchStateChanges()
  result.unplayed = input.unplayed.value
  if let count = input.playCount.value {
    guard (0...1_000_000).contains(count) else {
      throw ServerError.invalidArgument("playCount must be 0...1000000")
    }
    result.playCount = count
  }
  if let rating = input.rating.value {
    guard (0...100).contains(rating) else {
      throw ServerError.invalidArgument("rating must be 0...100")
    }
    result.rating = rating
  }
  if let position = input.resumePosition.value {
    guard position >= 0, position.isFinite else {
      throw ServerError.invalidArgument("resumePosition must be zero or more seconds")
    }
    if let duration, position > duration {
      throw ServerError.invalidArgument("resumePosition must not exceed the video's duration")
    }
    result.resumePosition = position
  }
  guard
    result.unplayed != nil || result.playCount != nil || result.rating != nil
      || result.resumePosition != nil
  else { throw ServerError.invalidArgument("patch must contain at least one change") }
  return result
}
