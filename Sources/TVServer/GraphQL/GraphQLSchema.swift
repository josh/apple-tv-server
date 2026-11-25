import Foundation
import GraphQL

// Resolvers receive the Swift record their parent field returned.
func record<Source>(_ source: any Sendable, as _: Source.Type) throws -> Source {
  guard let value = source as? Source else {
    throw ServerError.internalError("Unexpected GraphQL source; expected \(Source.self)")
  }
  return value
}
func field<Source, Value: Sendable>(
  _ type: GraphQLOutputType, _ value: @escaping @Sendable (Source) throws -> Value,
  description: String? = nil
) -> GraphQLField {
  GraphQLField(
    type: type, description: description,
    resolve: { source, _, _, _ in try value(record(source, as: Source.self)) })
}
func requestContext(_ context: (any Sendable)?) throws -> GraphQLContext {
  guard let context = context as? GraphQLContext else {
    throw ServerError.internalError("Missing GraphQL request context")
  }
  return context
}
private func library(_ context: (any Sendable)?) async throws -> LibraryData {
  try await requestContext(context).library()
}
struct PageInfo: Sendable {
  let offset, limit: Int
  let hasNextPage, hasPreviousPage: Bool
}
struct GraphQLPage<Item: Sendable>: Sendable {
  let items: [Item]
  let totalCount: Int
  let pageInfo: PageInfo
}
func page<Item: Sendable>(_ values: [Item], limit: Int, offset: Int) throws -> GraphQLPage<Item> {
  guard (1...100).contains(limit), offset >= 0 else {
    throw ServerError.invalidArgument("limit must be 1...100 and offset must be nonnegative")
  }
  let start = min(offset, values.count)
  let end = min(start + limit, values.count)
  return GraphQLPage(
    items: Array(values[start..<end]), totalCount: values.count,
    pageInfo: PageInfo(
      offset: offset, limit: limit, hasNextPage: end < values.count,
      hasPreviousPage: offset > 0 && !values.isEmpty))
}
private func moviePage(args: Map, context: (any Sendable)?) async throws
  -> GraphQLPage<VideoRecord>
{
  let arguments = try decodeInput(GraphQLVideoSearch.self, from: args)
  return try page(
    arguments.search.movies(try await library(context)), limit: arguments.limit,
    offset: arguments.offset)
}
private func episodePage(
  args: Map, context: (any Sendable)?, showID: String? = nil, season: Int? = nil
) async throws -> GraphQLPage<VideoRecord> {
  let arguments = try decodeInput(GraphQLVideoSearch.self, from: args)
  return try page(
    arguments.search.episodes(try await library(context), showID: showID, season: season),
    limit: arguments.limit, offset: arguments.offset)
}

// One cache per HTTP execution, shared by item fields and root aliases. A Task
// caches failures as well as successes and coalesces concurrent resolver calls.
actor GraphQLContext {
  func invalidate() {
    data = nil
    positions = nil
    descriptions = nil
    written = [:]
  }
  private var data: Task<LibraryData, Error>?
  func library() async throws -> LibraryData {
    if data == nil { data = Task { try await currentLibrary() } }
    return try await data!.value
  }
  // Scripting-only fields are read for every track at once, the first time a query
  // selects them.
  private var positions: Task<[String: Double], Error>?
  private var descriptions: Task<[String: String?], Error>?
  // What TV reported for the videos this request wrote, which needs no second read.
  private var written: [String: VideoDetail] = [:]
  func remember(_ detail: VideoDetail) { written[detail.record.id] = detail }
  func resumePosition(id: String) async throws -> Double? {
    if let detail = written[id] { return detail.resumePosition }
    if positions == nil { positions = Task { try await readProperty(.resumePositions) } }
    return try await positions!.value[id]
  }
  func longDescription(id: String) async throws -> String? {
    if let detail = written[id] { return detail.longDescription }
    if descriptions == nil { descriptions = Task { try await readProperty(.longDescriptions) } }
    return try await descriptions!.value[id] ?? nil
  }
}

func makeSchema() throws -> GraphQLSchema {
  func enumeration(_ name: String, _ values: [String], descriptions: [String: String] = [:])
    throws -> GraphQLEnumType
  {
    try GraphQLEnumType(
      name: name,
      values: GraphQLEnumValueMap(
        uniqueKeysWithValues: values.map {
          ($0, GraphQLEnumValue(value: .string($0), description: descriptions[$0]))
        }))
  }
  let dateTime = try GraphQLScalarType(
    name: "DateTime", description: "RFC 3339 timestamp with an explicit offset, serialized in UTC.",
    // Every output date comes from timestamp() and is already canonical UTC.
    serialize: { value in
      guard let text = value as? String else {
        throw ServerError.internalError("DateTime output is not a string")
      }
      return .string(text)
    },
    parseValue: { value in
      _ = try parseTimestamp(value.stringValue())
      return value
    },
    parseLiteral: { node in
      let value = try valueFromASTUntyped(valueAST: node)
      _ = try parseTimestamp(value.stringValue())
      return value
    })
  let playStatus = try enumeration(
    "PlayStatus", PlayStatus.allCases.map(\.rawValue),
    descriptions: [
      "UNPLAYED": "Never played.",
      "PARTIALLY_PLAYED": "Started but not played through.",
      "PLAYED": "Played through at least once.",
    ])
  let movieKind = try enumeration(
    "MovieKind", [VideoKind.movie, .homeVideo].map(\.rawValue),
    descriptions: [
      "MOVIE": "A movie.", "HOME_VIDEO": "A movie that did not come from the store.",
    ])
  let locationType = try enumeration(
    "LocationType", LocationType.allCases.map(\.rawValue),
    descriptions: [
      "FILE": "A file on this Mac.", "URL": "A URL.", "REMOTE": "In the cloud library.",
      "UNKNOWN": "The library does not say.",
    ])
  let direction = try enumeration(
    "SortDirection", SortDirection.allCases.map(\.rawValue),
    descriptions: ["ASC": "Smallest or earliest first.", "DESC": "Largest or latest first."])
  let sortDescriptions = [
    "EPISODE_ORDER": "Show title, then season, then episode number.",
    "TITLE": "The sort title, ignoring case.",
    "RELEASE_DATE": "When the video was released.",
    "ADDED_DATE": "When it was added to the library; for a show, its newest episode.",
    "LAST_PLAYED_DATE": "When it was last played; for a show, any of its episodes.",
    "DURATION": "Running time.", "PLAY_COUNT": "Number of times played through.",
    "EPISODE_COUNT": "Number of episodes in the library.",
    "UNPLAYED_EPISODE_COUNT": "Number of never-played episodes.",
  ]
  let movieSortField = try enumeration(
    "MovieSortField", VideoSortField.forMovies.map(\.rawValue), descriptions: sortDescriptions)
  let episodeSortField = try enumeration(
    "EpisodeSortField", VideoSortField.allCases.map(\.rawValue), descriptions: sortDescriptions)
  let showSortField = try enumeration(
    "ShowSortField", ShowSortField.allCases.map(\.rawValue), descriptions: sortDescriptions)

  // Fields a movie and an episode share; both resolve from a VideoRecord.
  func videoFields() -> GraphQLFieldMap {
    func date(_ value: KeyPath<VideoRecord, Date?> & Sendable, _ description: String)
      -> GraphQLField
    {
      field(
        dateTime, { (video: VideoRecord) in video[keyPath: value].map(timestamp) },
        description: description)
    }
    return [
      "id": field(GraphQLNonNull(GraphQLID), \VideoRecord.id, description: FieldDocs.Video.id),
      "title": field(
        GraphQLNonNull(GraphQLString), \VideoRecord.title, description: FieldDocs.Video.title),
      "sortTitle": field(
        GraphQLString, \VideoRecord.sortTitle, description: FieldDocs.Video.sortTitle),
      "genre": field(GraphQLString, \VideoRecord.genre, description: FieldDocs.Video.genre),
      "year": field(GraphQLInt, \VideoRecord.year, description: FieldDocs.Video.year),
      "releaseDate": date(\.releaseDate, FieldDocs.Video.releaseDate),
      "addedDate": date(\.addedDate, FieldDocs.Video.addedDate),
      "modifiedDate": date(\.modifiedDate, FieldDocs.Video.modifiedDate),
      "duration": field(
        GraphQLFloat, \VideoRecord.duration, description: FieldDocs.Video.duration),
      "description": field(
        GraphQLString, \VideoRecord.summary, description: FieldDocs.Video.description),
      "longDescription": GraphQLField(
        type: GraphQLString, description: FieldDocs.Video.longDescription,
        resolve: { source, _, context, _ in
          let id = try record(source, as: VideoRecord.self).id
          return try await requestContext(context).longDescription(id: id)
        }),
      "comments": field(
        GraphQLString, \VideoRecord.comments, description: FieldDocs.Video.comments),
      "contentRating": field(
        GraphQLString, \VideoRecord.contentRating, description: FieldDocs.Video.contentRating),
      "contentRatingSystem": field(
        GraphQLString, \VideoRecord.contentRatingSystem,
        description: FieldDocs.Video.contentRatingSystem),
      "rating": field(GraphQLInt, \VideoRecord.rating, description: FieldDocs.Video.rating),
      "playStatus": field(
        GraphQLNonNull(playStatus), { (video: VideoRecord) in video.playStatus.rawValue },
        description: FieldDocs.Video.playStatus),
      "playCount": field(
        GraphQLNonNull(GraphQLInt), \VideoRecord.playCount,
        description: FieldDocs.Video.playCount),
      "lastPlayedDate": date(\.lastPlayedDate, FieldDocs.Video.lastPlayedDate),
      "resumePosition": GraphQLField(
        type: GraphQLFloat, description: FieldDocs.Video.resumePosition,
        resolve: { source, _, context, _ in
          let id = try record(source, as: VideoRecord.self).id
          return try await requestContext(context).resumePosition(id: id)
        }),
      "hd": field(GraphQLNonNull(GraphQLBoolean), \VideoRecord.hd, description: FieldDocs.Video.hd),
      "videoWidth": field(
        GraphQLInt, \VideoRecord.videoWidth, description: FieldDocs.Video.videoWidth),
      "videoHeight": field(
        GraphQLInt, \VideoRecord.videoHeight, description: FieldDocs.Video.videoHeight),
      "purchased": field(
        GraphQLNonNull(GraphQLBoolean), \VideoRecord.purchased,
        description: FieldDocs.Video.purchased),
      "drmProtected": field(
        GraphQLNonNull(GraphQLBoolean), \VideoRecord.drmProtected,
        description: FieldDocs.Video.drmProtected),
      "cloud": field(
        GraphQLNonNull(GraphQLBoolean), \VideoRecord.cloud, description: FieldDocs.Video.cloud),
      "locationType": field(
        GraphQLNonNull(locationType), { (video: VideoRecord) in video.locationType.rawValue },
        description: FieldDocs.Video.locationType),
      "location": field(
        GraphQLString, \VideoRecord.location, description: FieldDocs.Video.location),
      // Sizes pass the 32-bit range of Int.
      "fileSize": field(
        GraphQLFloat, { (video: VideoRecord) in video.fileSize.map(Double.init) },
        description: FieldDocs.Video.fileSize),
      "artworkAvailable": field(
        GraphQLNonNull(GraphQLBoolean), \VideoRecord.artworkAvailable,
        description: FieldDocs.Video.artworkAvailable),
    ]
  }
  var movieFields = videoFields()
  movieFields["kind"] = field(
    GraphQLNonNull(movieKind), { (video: VideoRecord) in video.kind.rawValue },
    description: FieldDocs.Video.movieKind)
  let movie = try GraphQLObjectType(
    name: "Movie", description: "A movie or home video in the TV library.", fields: movieFields)
  var episodeFields = videoFields()
  episodeFields["showTitle"] = field(
    GraphQLString, \VideoRecord.showTitle, description: FieldDocs.Video.showTitle)
  episodeFields["seasonNumber"] = field(
    GraphQLInt, \VideoRecord.seasonNumber, description: FieldDocs.Video.seasonNumber)
  episodeFields["episodeNumber"] = field(
    GraphQLInt, \VideoRecord.episodeNumber, description: FieldDocs.Video.episodeNumber)
  episodeFields["episodeId"] = field(
    GraphQLString, \VideoRecord.episodeId, description: FieldDocs.Video.episodeId)
  let episode = try GraphQLObjectType(
    name: "Episode", description: "A TV episode in the TV library.", fields: episodeFields)

  let pageInfo = try GraphQLObjectType(
    name: "PageInfo",
    fields: [
      "offset": field(
        GraphQLNonNull(GraphQLInt), \PageInfo.offset, description: "Requested zero-based offset."),
      "limit": field(
        GraphQLNonNull(GraphQLInt), \PageInfo.limit, description: "Requested maximum page size."),
      "hasNextPage": field(
        GraphQLNonNull(GraphQLBoolean), \PageInfo.hasNextPage,
        description: "Whether results exist after this page."),
      "hasPreviousPage": field(
        GraphQLNonNull(GraphQLBoolean), \PageInfo.hasPreviousPage,
        description: "Whether matching results exist before the requested offset."),
    ])
  func pageType<Item: Sendable>(
    _ name: String, _ item: GraphQLObjectType, of _: Item.Type, items: String, totalCount: String
  ) throws -> GraphQLObjectType {
    try GraphQLObjectType(
      name: name,
      fields: [
        "items": field(
          GraphQLNonNull(GraphQLList(GraphQLNonNull(item))), \GraphQLPage<Item>.items,
          description: items),
        "totalCount": field(
          GraphQLNonNull(GraphQLInt), \GraphQLPage<Item>.totalCount, description: totalCount),
        "pageInfo": field(
          GraphQLNonNull(pageInfo), \GraphQLPage<Item>.pageInfo,
          description: "Position and availability of neighboring pages."),
      ])
  }
  let moviePageType = try pageType(
    "MoviePage", movie, of: VideoRecord.self, items: FieldDocs.MoviePage.items,
    totalCount: FieldDocs.MoviePage.totalCount)
  let episodePageType = try pageType(
    "EpisodePage", episode, of: VideoRecord.self, items: FieldDocs.EpisodePage.items,
    totalCount: FieldDocs.EpisodePage.totalCount)

  // Filter fields a movie and an episode filter share.
  func videoFilterFields() -> InputObjectFieldMap {
    let strings = GraphQLList(GraphQLNonNull(GraphQLString))
    return [
      "query": InputObjectField(type: GraphQLString, description: FieldDocs.VideoFilter.query),
      "playStatuses": InputObjectField(
        type: GraphQLList(GraphQLNonNull(playStatus)),
        description: FieldDocs.VideoFilter.playStatuses),
      "genres": InputObjectField(type: strings, description: FieldDocs.VideoFilter.genres),
      "hd": InputObjectField(type: GraphQLBoolean, description: FieldDocs.VideoFilter.hd),
      "downloaded": InputObjectField(
        type: GraphQLBoolean, description: FieldDocs.VideoFilter.downloaded),
      "releasedFrom": InputObjectField(
        type: GraphQLString, description: FieldDocs.VideoFilter.releasedFrom),
      "releasedBefore": InputObjectField(
        type: GraphQLString, description: FieldDocs.VideoFilter.releasedBefore),
      "addedFrom": InputObjectField(
        type: GraphQLString, description: FieldDocs.VideoFilter.addedFrom),
      "addedBefore": InputObjectField(
        type: GraphQLString, description: FieldDocs.VideoFilter.addedBefore),
      "playedFrom": InputObjectField(
        type: GraphQLString, description: FieldDocs.VideoFilter.playedFrom),
      "playedBefore": InputObjectField(
        type: GraphQLString, description: FieldDocs.VideoFilter.playedBefore),
    ]
  }
  func order(_ name: String, _ sortField: GraphQLEnumType) throws -> GraphQLInputObjectType {
    try GraphQLInputObjectType(
      name: name,
      fields: [
        "field": InputObjectField(
          type: GraphQLNonNull(sortField), description: FieldDocs.VideoOrder.field),
        "direction": InputObjectField(
          type: direction, defaultValue: "ASC", description: FieldDocs.VideoOrder.direction),
      ])
  }
  var movieFilterFields = videoFilterFields()
  movieFilterFields["kinds"] = InputObjectField(
    type: GraphQLList(GraphQLNonNull(movieKind)), description: FieldDocs.VideoFilter.kinds)
  let movieFilter = try GraphQLInputObjectType(name: "MovieFilter", fields: movieFilterFields)
  var episodeFilterFields = videoFilterFields()
  episodeFilterFields["showIds"] = InputObjectField(
    type: GraphQLList(GraphQLNonNull(GraphQLID)), description: FieldDocs.VideoFilter.showIds)
  episodeFilterFields["seasonNumbers"] = InputObjectField(
    type: GraphQLList(GraphQLNonNull(GraphQLInt)),
    description: FieldDocs.VideoFilter.seasonNumbers)
  let episodeFilter = try GraphQLInputObjectType(
    name: "EpisodeFilter", fields: episodeFilterFields)
  let showFilter = try GraphQLInputObjectType(
    name: "ShowFilter",
    fields: [
      "query": InputObjectField(type: GraphQLString, description: FieldDocs.ShowFilter.query),
      "genres": InputObjectField(
        type: GraphQLList(GraphQLNonNull(GraphQLString)),
        description: FieldDocs.ShowFilter.genres),
      "hasUnplayedEpisodes": InputObjectField(
        type: GraphQLBoolean, description: FieldDocs.ShowFilter.hasUnplayedEpisodes),
    ])
  let pageArgs: GraphQLArgumentConfigMap = [
    "limit": GraphQLArgument(type: GraphQLNonNull(GraphQLInt), defaultValue: 50),
    "offset": GraphQLArgument(type: GraphQLNonNull(GraphQLInt), defaultValue: 0),
  ]
  var movieArgs = pageArgs
  movieArgs["filter"] = GraphQLArgument(type: movieFilter)
  movieArgs["orderBy"] = GraphQLArgument(type: try order("MovieOrder", movieSortField))
  var episodeArgs = pageArgs
  episodeArgs["filter"] = GraphQLArgument(type: episodeFilter)
  episodeArgs["orderBy"] = GraphQLArgument(type: try order("EpisodeOrder", episodeSortField))
  var showArgs = pageArgs
  showArgs["filter"] = GraphQLArgument(type: showFilter)
  showArgs["orderBy"] = GraphQLArgument(type: try order("ShowOrder", showSortField))
  let idArg: GraphQLArgumentConfigMap = ["id": GraphQLArgument(type: GraphQLNonNull(GraphQLID))]

  let season = try GraphQLObjectType(
    name: "Season", description: "One season of a show, counting the episodes in the library.",
    fields: [
      "id": field(GraphQLNonNull(GraphQLID), \SeasonRecord.id, description: FieldDocs.Season.id),
      "number": field(GraphQLInt, \SeasonRecord.number, description: FieldDocs.Season.number),
      "episodeCount": field(
        GraphQLNonNull(GraphQLInt), \SeasonRecord.episodeCount,
        description: FieldDocs.Season.episodeCount),
      "unplayedEpisodeCount": field(
        GraphQLNonNull(GraphQLInt), \SeasonRecord.unplayedEpisodeCount,
        description: FieldDocs.Season.unplayedEpisodeCount),
      "episodes": GraphQLField(
        type: episodePageType, description: "Episodes in this season; filters apply within it.",
        args: episodeArgs,
        resolve: { source, args, context, _ in
          let season = try record(source, as: SeasonRecord.self)
          return try await episodePage(
            args: args, context: context, showID: season.showId, season: season.number ?? 0)
        }),
    ])
  let show = try GraphQLObjectType(
    name: "Show", description: "A TV show, derived from its episodes in the library.",
    fields: [
      "id": field(GraphQLNonNull(GraphQLID), \ShowRecord.id, description: FieldDocs.Show.id),
      "title": field(
        GraphQLNonNull(GraphQLString), \ShowRecord.title, description: FieldDocs.Show.title),
      "sortTitle": field(
        GraphQLString, \ShowRecord.sortTitle, description: FieldDocs.Show.sortTitle),
      "genre": field(GraphQLString, \ShowRecord.genre, description: FieldDocs.Show.genre),
      "episodeCount": field(
        GraphQLNonNull(GraphQLInt), \ShowRecord.episodeCount,
        description: FieldDocs.Show.episodeCount),
      "unplayedEpisodeCount": field(
        GraphQLNonNull(GraphQLInt), \ShowRecord.unplayedEpisodeCount,
        description: FieldDocs.Show.unplayedEpisodeCount),
      "addedDate": field(
        dateTime, { (show: ShowRecord) in show.addedDate.map(timestamp) },
        description: FieldDocs.Show.addedDate),
      "lastPlayedDate": field(
        dateTime, { (show: ShowRecord) in show.lastPlayedDate.map(timestamp) },
        description: FieldDocs.Show.lastPlayedDate),
      "seasons": field(
        GraphQLNonNull(GraphQLList(GraphQLNonNull(season))), \ShowRecord.seasons,
        description: FieldDocs.Show.seasons),
      "episodes": GraphQLField(
        type: episodePageType, description: "Episodes of this show; filters apply within it.",
        args: episodeArgs,
        resolve: { source, args, context, _ in
          let id = try record(source, as: ShowRecord.self).id
          return try await episodePage(args: args, context: context, showID: id)
        }),
    ])
  let showPageType = try pageType(
    "ShowPage", show, of: ShowRecord.self, items: FieldDocs.ShowPage.items,
    totalCount: FieldDocs.ShowPage.totalCount)
  var episodeLinks = try episode.fields()
  episodeLinks["show"] = GraphQLField(
    type: show, description: "The episode's show.",
    resolve: { source, _, context, _ in
      guard let id = try record(source, as: VideoRecord.self).showId else { return nil }
      return try await library(context).show(id: id)
    })
  episode.fields = { episodeLinks }

  func count(_ value: KeyPath<KindSummary, Int> & Sendable, _ description: String) -> GraphQLField {
    field(
      GraphQLNonNull(GraphQLInt), { (summary: KindSummary) in summary[keyPath: value] },
      description: description)
  }
  let kindSummary = try GraphQLObjectType(
    name: "KindSummary", description: "Counts for one kind of video across the library.",
    fields: [
      "total": count(\.total, FieldDocs.Summary.total),
      "unplayed": count(\.unplayed, FieldDocs.Summary.unplayed),
      "partiallyPlayed": count(\.partiallyPlayed, FieldDocs.Summary.partiallyPlayed),
      "played": count(\.played, FieldDocs.Summary.played),
      "durationSeconds": field(
        GraphQLNonNull(GraphQLFloat), \KindSummary.durationSeconds,
        description: FieldDocs.Summary.durationSeconds),
      "unplayedDurationSeconds": field(
        GraphQLNonNull(GraphQLFloat), \KindSummary.unplayedDurationSeconds,
        description: FieldDocs.Summary.unplayedDurationSeconds),
    ])
  let librarySummary = try GraphQLObjectType(
    name: "LibrarySummary",
    fields: [
      "movies": field(
        GraphQLNonNull(kindSummary), \LibrarySummary.movies,
        description: FieldDocs.Summary.movies),
      "episodes": field(
        GraphQLNonNull(kindSummary), \LibrarySummary.episodes,
        description: FieldDocs.Summary.episodes),
      "shows": field(
        GraphQLNonNull(GraphQLInt), \LibrarySummary.shows, description: FieldDocs.Summary.shows),
    ])
  let playerState = try enumeration("PlayerState", PlayerState.allCases.map(\.rawValue))
  let video = try GraphQLUnionType(
    name: "Video",
    resolveType: { value, _ in
      try record(value, as: VideoRecord.self).isMovie ? movie.name : episode.name
    },
    types: [movie, episode])
  let nowPlayingType = try GraphQLObjectType(
    name: "NowPlaying",
    fields: [
      "appRunning": field(
        GraphQLNonNull(GraphQLBoolean), \NowPlaying.appRunning,
        description: FieldDocs.NowPlaying.appRunning),
      "state": field(
        GraphQLNonNull(playerState), { (playing: NowPlaying) in playing.state.rawValue },
        description: FieldDocs.NowPlaying.state),
      "position": field(
        GraphQLFloat, \NowPlaying.position, description: FieldDocs.NowPlaying.position),
      "video": GraphQLField(
        type: video, description: FieldDocs.NowPlaying.video,
        resolve: { source, _, context, _ in
          guard let id = try record(source, as: NowPlaying.self).videoId else { return nil }
          return try await library(context).video(id: id)
        }),
    ])
  let mutation = try makeMutationType(movie: movie, episode: episode)
  return try GraphQLSchema(
    query: GraphQLObjectType(
      name: "Query",
      fields: [
        "movies": GraphQLField(
          type: moviePageType, description: "Movies and home videos in the TV library.",
          args: movieArgs,
          resolve: { _, args, context, _ in try await moviePage(args: args, context: context) }),
        "movie": GraphQLField(
          type: movie, description: "Find a movie by its ID; null when missing.", args: idArg,
          resolve: { _, args, context, _ in
            let id = try decodeInput(GraphQLIDArguments.self, from: args).id
            return try await library(context).movie(id: id)
          }),
        "shows": GraphQLField(
          type: showPageType, description: "TV shows that have episodes in the TV library.",
          args: showArgs,
          resolve: { _, args, context, _ in
            let arguments = try decodeInput(GraphQLShowSearch.self, from: args)
            return try await page(
              arguments.search.shows(library(context)), limit: arguments.limit,
              offset: arguments.offset)
          }),
        "show": GraphQLField(
          type: show, description: "Find a show by its ID; null when missing.", args: idArg,
          resolve: { _, args, context, _ in
            let id = try decodeInput(GraphQLIDArguments.self, from: args).id
            return try await library(context).show(id: id)
          }),
        "episodes": GraphQLField(
          type: episodePageType,
          description:
            "TV episodes in the TV library, in show, season, and episode order unless ordered otherwise.",
          args: episodeArgs,
          resolve: { _, args, context, _ in try await episodePage(args: args, context: context) }),
        "episode": GraphQLField(
          type: episode, description: "Find an episode by its ID; null when missing.",
          args: idArg,
          resolve: { _, args, context, _ in
            let id = try decodeInput(GraphQLIDArguments.self, from: args).id
            return try await library(context).episode(id: id)
          }),
        "summary": GraphQLField(
          type: librarySummary, description: "Counts and running time for the whole library.",
          resolve: { _, _, context, _ in LibrarySummary(try await library(context)) }),
        "nowPlaying": GraphQLField(
          type: nowPlayingType, description: FieldDocs.NowPlaying.description,
          resolve: { _, _, _, _ in try await nowPlaying() }),
      ]), mutation: mutation, types: [video])
}
