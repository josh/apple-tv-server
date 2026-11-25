import Foundation
import MCP
import NIOHTTP1

private struct PageOutput<Item: Encodable>: Encodable {
  let items: [Item]
  let totalCount: Int
  let nextCursor: String?
  enum CodingKeys: String, CodingKey { case items, totalCount, nextCursor }
}
private struct MovieOutput: Encodable {
  let movie: MCPVideo?
  enum CodingKeys: CodingKey { case movie }
  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(movie, forKey: .movie)
  }
}
private struct EpisodeOutput: Encodable {
  let episode: MCPVideo?
  enum CodingKeys: CodingKey { case episode }
  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(episode, forKey: .episode)
  }
}
private struct ShowOutput: Encodable {
  let show: ShowRecord?
  enum CodingKeys: CodingKey { case show }
  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(show, forKey: .show)
  }
}
// The player's state; the video is null unless a library video is loaded.
private struct PlaybackOutput: Encodable {
  let playing: NowPlaying
  let video: MCPVideo?
  enum CodingKeys: CodingKey { case appRunning, state, position, video }
  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(playing.appRunning, forKey: .appRunning)
    try c.encode(playing.state, forKey: .state)
    try c.encodeIfPresent(playing.position, forKey: .position)
    try c.encode(video, forKey: .video)
  }
}
private func describe(_ value: Value, _ text: String) -> Value {
  guard case .object(var object) = value else { return value }
  object["description"] = .string(text)
  return .object(object)
}
private func object(_ properties: [String: Value], required: [String] = []) -> Value {
  .object([
    "type": .string(JSONType.object.rawValue), "properties": .object(properties),
    "required": .array(required.map(Value.string)), "additionalProperties": false,
  ])
}
// An object schema whose property names are the coding keys of the type it describes,
// so the schema cannot name a field the encoder or decoder does not use.
private func schema<Key: CodingKey>(
  _: Key.Type, _ properties: KeyValuePairs<Key, Value>, required: [Key] = []
) -> Value {
  object(
    Dictionary(uniqueKeysWithValues: properties.map { ($0.key.stringValue, $0.value) }),
    required: required.map(\.stringValue))
}
// JSON Schema type names.
private enum JSONType: String { case object, array, string, integer, number, boolean, null }
// A value of one JSON type, with optional keywords such as minimum or default.
private func primitive(_ type: JSONType, _ keywords: [String: Value] = [:]) -> Value {
  .object(keywords.merging(["type": .string(type.rawValue)]) { _, type in type })
}
private func array(_ item: Value) -> Value {
  .object(["type": .string(JSONType.array.rawValue), "items": item])
}
private func enumeration(_ values: [String]) -> Value {
  primitive(.string, ["enum": .array(values.map(Value.string))])
}
private func nullable(_ value: Value) -> Value {
  .object(["anyOf": .array([value, primitive(.null)])])
}
private func toolsCatalog() -> [Tool] {
  let integer = primitive(.integer)
  let number = primitive(.number)
  let string = primitive(.string)
  let boolean = primitive(.boolean)
  let limit = describe(
    primitive(.integer, ["minimum": 1, "maximum": 100, "default": 50]),
    "Maximum items in the page, from 1 through 100; defaults to 50.")
  let cursor = describe(
    string, "nextCursor from the previous page; omit for the first page.")
  let direction = describe(
    enumeration(SortDirection.allCases.map(\.rawValue)), FieldDocs.VideoOrder.direction)
  func page<Item: Encodable>(_: Item.Type, _ item: Value, _ items: String, _ totalCount: String)
    -> Value
  {
    schema(
      PageOutput<Item>.CodingKeys.self,
      [
        .items: describe(array(item), items),
        .totalCount: describe(integer, totalCount),
        .nextCursor: describe(string, "Cursor for the next page; omitted on the last page."),
      ], required: [.items, .totalCount])
  }
  func byID(_ noun: String) -> Value {
    schema(
      IDArguments.CodingKeys.self,
      [.id: describe(string, "Unique identifier of the \(noun).")], required: [.id])
  }
  // A video restricted to the kinds one tool returns. Episode fields are declared only
  // where an episode can appear; the scripting-only fields only on single-item results.
  func video(_ kinds: [VideoKind], detail: Bool) -> Value {
    typealias Key = MCPVideo.CodingKeys
    var properties: [(Key, Value)] = [
      (.id, describe(string, FieldDocs.Video.id)),
      (.kind, describe(enumeration(kinds.map(\.rawValue)), FieldDocs.Video.kind)),
      (.title, describe(string, FieldDocs.Video.title)),
      (.sortTitle, describe(string, FieldDocs.Video.sortTitle)),
      (.genre, describe(string, FieldDocs.Video.genre)),
      (.year, describe(integer, FieldDocs.Video.year)),
      (.releaseDate, describe(string, FieldDocs.Video.releaseDate)),
      (.addedDate, describe(string, FieldDocs.Video.addedDate)),
      (.modifiedDate, describe(string, FieldDocs.Video.modifiedDate)),
      (.duration, describe(number, FieldDocs.Video.duration)),
      (.description, describe(string, FieldDocs.Video.description)),
      (.comments, describe(string, FieldDocs.Video.comments)),
      (.contentRating, describe(string, FieldDocs.Video.contentRating)),
      (.contentRatingSystem, describe(string, FieldDocs.Video.contentRatingSystem)),
      (.rating, describe(integer, FieldDocs.Video.rating)),
      (
        .playStatus,
        describe(enumeration(PlayStatus.allCases.map(\.rawValue)), FieldDocs.Video.playStatus)
      ),
      (.playCount, describe(integer, FieldDocs.Video.playCount)),
      (.lastPlayedDate, describe(string, FieldDocs.Video.lastPlayedDate)),
      (.hd, describe(boolean, FieldDocs.Video.hd)),
      (.videoWidth, describe(integer, FieldDocs.Video.videoWidth)),
      (.videoHeight, describe(integer, FieldDocs.Video.videoHeight)),
      (.purchased, describe(boolean, FieldDocs.Video.purchased)),
      (.drmProtected, describe(boolean, FieldDocs.Video.drmProtected)),
      (.cloud, describe(boolean, FieldDocs.Video.cloud)),
      (
        .locationType,
        describe(
          enumeration(LocationType.allCases.map(\.rawValue)), FieldDocs.Video.locationType)
      ),
      (.location, describe(string, FieldDocs.Video.location)),
      (.fileSize, describe(integer, FieldDocs.Video.fileSize)),
      (.artworkAvailable, describe(boolean, FieldDocs.Video.artworkAvailable)),
    ]
    if detail {
      properties += [
        (
          .longDescription,
          describe(string, "The long description, as TV reports it; omitted when it has none.")
        ),
        (
          .resumePosition,
          describe(
            number,
            "Seconds into the video where playback resumes, as TV reports it; 0 starts from the beginning."
          )
        ),
      ]
    }
    if kinds.contains(.episode) {
      properties += [
        (.showId, describe(string, FieldDocs.Video.showId)),
        (.showTitle, describe(string, FieldDocs.Video.showTitle)),
        (.seasonNumber, describe(integer, FieldDocs.Video.seasonNumber)),
        (.episodeNumber, describe(integer, FieldDocs.Video.episodeNumber)),
        (.episodeId, describe(string, FieldDocs.Video.episodeId)),
      ]
    }
    let required: [Key] = [
      .id, .kind, .title, .playStatus, .playCount, .hd, .purchased, .drmProtected, .cloud,
      .locationType, .artworkAvailable,
    ]
    return object(
      Dictionary(uniqueKeysWithValues: properties.map { ($0.0.stringValue, $0.1) }),
      required: required.map(\.stringValue))
  }
  let movieKinds = [VideoKind.movie, .homeVideo]
  let season = schema(
    SeasonRecord.CodingKeys.self,
    [
      .id: describe(string, FieldDocs.Season.id),
      .showId: describe(string, FieldDocs.Season.showId),
      .number: describe(integer, FieldDocs.Season.number),
      .episodeCount: describe(integer, FieldDocs.Season.episodeCount),
      .unplayedEpisodeCount: describe(integer, FieldDocs.Season.unplayedEpisodeCount),
    ], required: [.id, .showId, .episodeCount, .unplayedEpisodeCount])
  let show = schema(
    ShowRecord.CodingKeys.self,
    [
      .id: describe(string, FieldDocs.Show.id),
      .title: describe(string, FieldDocs.Show.title),
      .sortTitle: describe(string, FieldDocs.Show.sortTitle),
      .genre: describe(string, FieldDocs.Show.genre),
      .episodeCount: describe(integer, FieldDocs.Show.episodeCount),
      .unplayedEpisodeCount: describe(integer, FieldDocs.Show.unplayedEpisodeCount),
      .seasons: describe(array(season), FieldDocs.Show.seasons),
      .addedDate: describe(string, FieldDocs.Show.addedDate),
      .lastPlayedDate: describe(string, FieldDocs.Show.lastPlayedDate),
    ], required: [.id, .title, .episodeCount, .unplayedEpisodeCount, .seasons])
  let kindSummary = schema(
    KindSummary.CodingKeys.self,
    [
      .total: describe(integer, FieldDocs.Summary.total),
      .unplayed: describe(integer, FieldDocs.Summary.unplayed),
      .partiallyPlayed: describe(integer, FieldDocs.Summary.partiallyPlayed),
      .played: describe(integer, FieldDocs.Summary.played),
      .durationSeconds: describe(number, FieldDocs.Summary.durationSeconds),
      .unplayedDurationSeconds: describe(number, FieldDocs.Summary.unplayedDurationSeconds),
    ],
    required: [
      .total, .unplayed, .partiallyPlayed, .played, .durationSeconds, .unplayedDurationSeconds,
    ])
  // Search input for movies or episodes; each declares only the filters it accepts.
  func videoSearch(_ scope: VideoScope) -> Value {
    typealias Key = VideoSearchArguments.Filter.CodingKeys
    var filter: [(Key, Value)] = [
      (.query, describe(string, FieldDocs.VideoFilter.query)),
      (
        .playStatuses,
        describe(
          array(enumeration(PlayStatus.allCases.map(\.rawValue))),
          FieldDocs.VideoFilter.playStatuses)
      ),
      (.genres, describe(array(string), FieldDocs.VideoFilter.genres)),
      (.hd, describe(boolean, FieldDocs.VideoFilter.hd)),
      (.downloaded, describe(boolean, FieldDocs.VideoFilter.downloaded)),
      (.releasedFrom, describe(string, FieldDocs.VideoFilter.releasedFrom)),
      (.releasedBefore, describe(string, FieldDocs.VideoFilter.releasedBefore)),
      (.addedFrom, describe(string, FieldDocs.VideoFilter.addedFrom)),
      (.addedBefore, describe(string, FieldDocs.VideoFilter.addedBefore)),
      (.playedFrom, describe(string, FieldDocs.VideoFilter.playedFrom)),
      (.playedBefore, describe(string, FieldDocs.VideoFilter.playedBefore)),
    ]
    if scope == .movie {
      filter.append(
        (
          .kinds,
          describe(array(enumeration(movieKinds.map(\.rawValue))), FieldDocs.VideoFilter.kinds)
        ))
    } else {
      filter += [
        (.showIds, describe(array(string), FieldDocs.VideoFilter.showIds)),
        (.seasonNumbers, describe(array(integer), FieldDocs.VideoFilter.seasonNumbers)),
      ]
    }
    let fields = scope == .movie ? VideoSortField.forMovies : VideoSortField.allCases
    return schema(
      VideoSearchArguments.CodingKeys.self,
      [
        .filter: describe(
          object(Dictionary(uniqueKeysWithValues: filter.map { ($0.0.stringValue, $0.1) })),
          "Criteria to match; they intersect."),
        .orderBy: schema(
          VideoSearchArguments.Order.CodingKeys.self,
          [
            .field: describe(enumeration(fields.map(\.rawValue)), FieldDocs.VideoOrder.field),
            .direction: direction,
          ], required: [.field]),
        .limit: limit, .cursor: cursor,
      ])
  }
  let watchStatePatch = schema(
    WatchStateInput.CodingKeys.self,
    [
      .unplayed: describe(boolean, FieldDocs.WatchState.unplayed),
      .playCount: describe(primitive(.integer, ["minimum": 0]), FieldDocs.WatchState.playCount),
      .rating: describe(
        primitive(.integer, ["minimum": 0, "maximum": 100]), FieldDocs.WatchState.rating),
      .resumePosition: describe(
        primitive(.number, ["minimum": 0]), FieldDocs.WatchState.resumePosition),
    ])
  func update(_ noun: String) -> Value {
    schema(
      PatchArguments<WatchStateInput>.CodingKeys.self,
      [
        .id: describe(string, "Unique identifier of the \(noun)."),
        .patch: describe(watchStatePatch, FieldDocs.WatchState.patch),
      ], required: [.id, .patch])
  }
  let annotations = Tool.Annotations(
    readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)
  let changed = Tool.Annotations(
    readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false)
  let noArguments = object([:])
  let searchNotes =
    "Filters intersect; empty arrays match nothing. Results come from the library without launching TV, so they omit resumePosition and longDescription; read one item for those. Cursor is the next page offset; keep the criteria and limit unchanged across pages."
  let getNotes =
    "Adds resumePosition and longDescription, read from TV through scripting, which launches TV when it is not running."
  return [
    Tool(
      name: ToolName.moviesSearch.rawValue,
      description:
        "Read movies and home videos in the TV library, by title unless orderBy says otherwise. \(searchNotes)",
      inputSchema: videoSearch(.movie), annotations: annotations,
      outputSchema: page(
        MCPVideo.self, video(movieKinds, detail: false), FieldDocs.MoviePage.items,
        FieldDocs.MoviePage.totalCount)),
    Tool(
      name: ToolName.moviesGet.rawValue,
      description: "Read one movie by ID; returns null when absent. \(getNotes)",
      inputSchema: byID("movie"), annotations: annotations,
      outputSchema: schema(
        MovieOutput.CodingKeys.self,
        [
          .movie: describe(
            nullable(video(movieKinds, detail: true)), "The movie, or null when absent.")
        ],
        required: [.movie])),
    Tool(
      name: ToolName.moviesUpdate.rawValue, description: FieldDocs.WatchState.update,
      inputSchema: update("movie"), annotations: changed,
      outputSchema: schema(
        MovieOutput.CodingKeys.self,
        [.movie: describe(video(movieKinds, detail: true), "The movie as TV now reports it.")],
        required: [.movie])),
    Tool(
      name: ToolName.showsList.rawValue,
      description:
        "Read TV shows that have episodes in the TV library, by title unless orderBy says otherwise. Shows are derived from their episodes. Filters intersect. Cursor is the next page offset; keep the criteria and limit unchanged across pages.",
      inputSchema: schema(
        ShowSearchArguments.CodingKeys.self,
        [
          .filter: describe(
            schema(
              ShowSearchArguments.Filter.CodingKeys.self,
              [
                .query: describe(string, FieldDocs.ShowFilter.query),
                .genres: describe(array(string), FieldDocs.ShowFilter.genres),
                .hasUnplayedEpisodes: describe(boolean, FieldDocs.ShowFilter.hasUnplayedEpisodes),
              ]), "Criteria to match; they intersect."),
          .orderBy: schema(
            ShowSearchArguments.Order.CodingKeys.self,
            [
              .field: describe(
                enumeration(ShowSortField.allCases.map(\.rawValue)), FieldDocs.VideoOrder.field),
              .direction: direction,
            ], required: [.field]),
          .limit: limit, .cursor: cursor,
        ]),
      annotations: annotations,
      outputSchema: page(
        ShowRecord.self, show, FieldDocs.ShowPage.items, FieldDocs.ShowPage.totalCount)),
    Tool(
      name: ToolName.showsGet.rawValue,
      description: "Read one show by ID, with its seasons; returns null when absent.",
      inputSchema: byID("show"), annotations: annotations,
      outputSchema: schema(
        ShowOutput.CodingKeys.self,
        [.show: describe(nullable(show), "The show, or null when absent.")], required: [.show])),
    Tool(
      name: ToolName.episodesSearch.rawValue,
      description:
        "Read TV episodes in the TV library, in show, season, and episode order unless orderBy says otherwise. \(searchNotes)",
      inputSchema: videoSearch(.episode), annotations: annotations,
      outputSchema: page(
        MCPVideo.self, video([.episode], detail: false), FieldDocs.EpisodePage.items,
        FieldDocs.EpisodePage.totalCount)),
    Tool(
      name: ToolName.episodesGet.rawValue,
      description: "Read one episode by ID; returns null when absent. \(getNotes)",
      inputSchema: byID("episode"), annotations: annotations,
      outputSchema: schema(
        EpisodeOutput.CodingKeys.self,
        [
          .episode: describe(
            nullable(video([.episode], detail: true)), "The episode, or null when absent.")
        ],
        required: [.episode])),
    Tool(
      name: ToolName.episodesUpdate.rawValue, description: FieldDocs.WatchState.update,
      inputSchema: update("episode"), annotations: changed,
      outputSchema: schema(
        EpisodeOutput.CodingKeys.self,
        [
          .episode: describe(
            video([.episode], detail: true), "The episode as TV now reports it.")
        ],
        required: [.episode])),
    Tool(
      name: ToolName.librarySummary.rawValue,
      description:
        "Count the movies, episodes, and shows in the TV library by play status, with total running time.",
      inputSchema: noArguments, annotations: annotations,
      outputSchema: schema(
        LibrarySummary.CodingKeys.self,
        [
          .movies: describe(kindSummary, FieldDocs.Summary.movies),
          .episodes: describe(kindSummary, FieldDocs.Summary.episodes),
          .shows: describe(integer, FieldDocs.Summary.shows),
        ], required: [.movies, .episodes, .shows])),
    Tool(
      name: ToolName.playbackGet.rawValue, description: FieldDocs.NowPlaying.description,
      inputSchema: noArguments, annotations: annotations,
      outputSchema: schema(
        PlaybackOutput.CodingKeys.self,
        [
          .appRunning: describe(boolean, FieldDocs.NowPlaying.appRunning),
          .state: describe(
            enumeration(PlayerState.allCases.map(\.rawValue)), FieldDocs.NowPlaying.state),
          .position: describe(number, FieldDocs.NowPlaying.position),
          .video: describe(
            nullable(video(VideoKind.allCases, detail: false)), FieldDocs.NowPlaying.video),
        ], required: [.appRunning, .state, .video])),
  ]
}
// MCP inputs omit optional values; an explicit null anywhere is invalid.
private func rejectNulls(_ value: Value) throws {
  switch value {
  case .null: throw ServerError.invalidArgument("Omit optional MCP inputs instead of sending null")
  case .object(let object): for value in object.values { try rejectNulls(value) }
  case .array(let array): for value in array { try rejectNulls(value) }
  default: break
  }
}
private func result<T: Encodable>(_ value: T) throws -> CallTool.Result {
  let bytes = try JSONEncoder().encode(value)
  return try .init(
    content: [.text(text: String(decoding: bytes, as: UTF8.self), annotations: nil, _meta: nil)],
    structuredContent: try JSONDecoder().decode(Value.self, from: bytes), isError: false)
}
// Tool names are the MCP contract; the catalog and dispatch both use these cases.
enum ToolName: String {
  case episodesGet = "episodes_get"
  case episodesSearch = "episodes_search"
  case episodesUpdate = "episodes_update"
  case librarySummary = "library_summary"
  case moviesGet = "movies_get"
  case moviesSearch = "movies_search"
  case moviesUpdate = "movies_update"
  case playbackGet = "playback_get"
  case showsGet = "shows_get"
  case showsList = "shows_list"
}
private func callTool(_ tool: ToolName, _ params: CallTool.Parameters) async throws
  -> CallTool.Result
{
  let args = params.arguments ?? [:]
  try rejectNulls(.object(args))
  func arguments<T: Decodable>(_ type: T.Type) throws -> T { try decodeInput(type, from: args) }
  func noArguments() throws {
    guard args.isEmpty else { throw ServerError.invalidArgument("Unknown input field") }
  }
  // The page at the cursor offset; nextCursor is the following page's offset, and the
  // client keeps the criteria unchanged.
  func page<Item: Encodable>(
    _ items: [Item], limit: Int?, cursor: String?
  ) throws -> PageOutput<Item> {
    let limit = limit ?? 50
    guard (1...100).contains(limit) else {
      throw ServerError.invalidArgument("limit must be 1...100")
    }
    let offset =
      try cursor.map { token in
        guard let value = Int(token), value >= 0 else {
          throw ServerError.invalidArgument(
            "cursor must be a nextCursor string from the previous response. Omit cursor for the first page."
          )
        }
        return value
      } ?? 0
    let pageItems = Array(items.dropFirst(offset).prefix(limit))
    let end = offset + pageItems.count
    return PageOutput(
      items: pageItems, totalCount: items.count, nextCursor: end < items.count ? String(end) : nil)
  }
  func videos(_ scope: VideoScope) async throws -> CallTool.Result {
    let request = try arguments(VideoSearchArguments.self)
    let search = try request.search(for: scope)
    // Check paging before the read, so a bad limit or cursor does not cost one.
    _ = try page([Int](), limit: request.limit, cursor: request.cursor)
    let data = try await currentLibrary()
    let items = try scope == .movie ? search.movies(data) : search.episodes(data)
    return try result(
      page(items.map(MCPVideo.init(record:)), limit: request.limit, cursor: request.cursor))
  }
  func detail(_ scope: VideoScope) async throws -> MCPVideo? {
    let id = try arguments(IDArguments.self).id
    return try await readVideoDetail(id: id, scope: scope).map(MCPVideo.init(detail:))
  }
  func updated(_ scope: VideoScope) async throws -> MCPVideo {
    let update = try arguments(PatchArguments<WatchStateInput>.self)
    return MCPVideo(
      detail: try await writeWatchState(id: update.id, scope: scope, input: update.patch))
  }
  switch tool {
  case .moviesSearch: return try await videos(.movie)
  case .moviesGet: return try result(MovieOutput(movie: await detail(.movie)))
  case .moviesUpdate: return try result(MovieOutput(movie: await updated(.movie)))
  case .episodesSearch: return try await videos(.episode)
  case .episodesGet: return try result(EpisodeOutput(episode: await detail(.episode)))
  case .episodesUpdate: return try result(EpisodeOutput(episode: await updated(.episode)))
  case .showsList:
    let request = try arguments(ShowSearchArguments.self)
    _ = try page([Int](), limit: request.limit, cursor: request.cursor)
    return try result(
      page(
        request.search.shows(await currentLibrary()), limit: request.limit,
        cursor: request.cursor))
  case .showsGet:
    let id = try arguments(IDArguments.self).id
    return try result(ShowOutput(show: await currentLibrary().show(id: id)))
  case .librarySummary:
    try noArguments()
    return try result(LibrarySummary(await currentLibrary()))
  case .playbackGet:
    try noArguments()
    let playing = try await nowPlaying()
    // The library is read only when something is loaded.
    let video =
      try await playing.videoId.asyncFlatMap { id in try await currentLibrary().video(id: id) }
    return try result(
      PlaybackOutput(playing: playing, video: video.map(MCPVideo.init(record:))))
  }
}
extension Optional {
  fileprivate func asyncFlatMap<T>(_ transform: (Wrapped) async throws -> T?) async rethrows -> T? {
    guard let self else { return nil }
    return try await transform(self)
  }
}
private let tools = toolsCatalog()
// A tool without readOnlyHint requires write access.
private let readOnlyTools = Set(tools.filter { $0.annotations.readOnlyHint == true }.map(\.name))

func mcpToolsJSON() throws -> String {
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
  return String(decoding: try encoder.encode(ListTools.Result(tools: tools)), as: UTF8.self)
}

// Tool errors are JSON like successful results, with the code clients act on.
private struct ToolError: Encodable {
  struct Body: Encodable {
    let code: ErrorCode
    let message: String
  }
  let error: Body
}
private func errorText(_ error: Error) -> String {
  let server = error as? ServerError
  let payload = ToolError(
    error: .init(
      code: server?.code ?? .internalError, message: server?.message ?? String(describing: error)))
  // Sorted keys put code before message; JSONEncoder does not keep declaration order.
  let encoder = JSONEncoder()
  encoder.outputFormatting = .sortedKeys
  // A code and a message are plain strings, which always encode.
  return String(decoding: try! encoder.encode(payload), as: UTF8.self)
}

// The JSON-RPC method of a request body, for logging.
private func jsonRPCMethod(_ body: Data) -> String {
  switch try? JSONDecoder().decode(RPCEnvelope.self, from: body) {
  case .message(let method?, _): method
  case .batch: "batch"
  default: "unknown"
  }
}
// The JSON-RPC envelope fields the server logs; params and results stay undecoded.
private enum RPCEnvelope: Decodable {
  case message(method: String?, hasError: Bool)
  case batch
  enum CodingKeys: String, CodingKey { case method, error }
  init(from decoder: Decoder) throws {
    guard let c = try? decoder.container(keyedBy: CodingKeys.self) else {
      _ = try decoder.unkeyedContainer()
      self = .batch
      return
    }
    self = .message(
      method: try? c.decode(String.self, forKey: .method), hasError: c.contains(.error))
  }
}

// Records the tool outcome so the logger need not reparse large result bodies.
private final class ToolOutcome: @unchecked Sendable {
  var ran = false
  var failed = false
}
@Sendable func handleMCP(
  method: HTTPMethod, headers: [String: String], body: Data,
  access: Capabilities.Access
) async throws -> ServiceResponse {
  let outcome = ToolOutcome()
  // Each HTTP request has isolated SDK protocol state, permitting independent clients.
  // The HTTP listener enforces Origin policy for all endpoints.
  let transport = StatelessHTTPServerTransport(
    validationPipeline: StandardValidationPipeline(validators: [
      AcceptHeaderValidator(mode: .jsonOnly),
      ContentTypeValidator(),
      ProtocolVersionValidator(),
    ]))
  let server = Server(
    name: "apple-tv-server", version: "0.1.0",
    capabilities: .init(tools: .init(listChanged: false)))
  await server.withMethodHandler(ListTools.self) { params in
    guard params.cursor == nil else { throw MCPError.invalidParams("Tool catalog has no cursor") }
    outcome.ran = true
    return .init(tools: tools)
  }
  await server.withMethodHandler(CallTool.self) { params in
    guard let tool = ToolName(rawValue: params.name) else {
      throw MCPError.invalidParams("Unknown tool")
    }
    outcome.ran = true
    guard access == .write || (access == .read && readOnlyTools.contains(params.name)) else {
      outcome.failed = true
      return .init(
        content: [
          .text(text: "Forbidden: MCP write access required", annotations: nil, _meta: nil)
        ], isError: true)
    }
    do { return try await callTool(tool, params) } catch {
      outcome.failed = true
      return .init(
        content: [.text(text: errorText(error), annotations: nil, _meta: nil)], isError: true)
    }
  }
  do { try await server.start(transport: transport) } catch {
    await server.stop()
    throw error
  }
  let response = await transport.handleRequest(
    .init(method: method.rawValue, headers: headers, body: body, path: Route.mcp.rawValue))
  await server.stop()
  let responseBody = response.bodyData ?? Data()
  var failure: Failure? = outcome.failed ? .mcpTool : nil
  // Protocol replies (no tool or catalog handler ran) report errors in the JSON-RPC body.
  if !outcome.ran,
    case .message(_, hasError: true)? = try? JSONDecoder().decode(
      RPCEnvelope.self, from: responseBody)
  {
    failure = .mcpProtocol
  }
  var headers = HTTPHeaders(response.headers.map { ($0.key, $0.value) })
  if !headers.contains(name: "Content-Type") {
    headers.add(name: "Content-Type", value: "application/json")
  }
  return ServiceResponse(
    status: .init(statusCode: response.statusCode), headers: headers, body: responseBody,
    failure: failure,
    logMetadata: method == .POST ? ["rpc": jsonRPCMethod(body)] : [:])
}
