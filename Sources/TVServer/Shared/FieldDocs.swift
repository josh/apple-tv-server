// Field descriptions shared by the GraphQL schema and the MCP catalog.
enum FieldDocs {
  enum Video {
    static let id =
      "The item's persistent ID in the TV library: 16 hexadecimal digits that do not change over time."
    static let movieKind = "MOVIE, or HOME_VIDEO for a movie that did not come from the store."
    static let kind = "MOVIE, HOME_VIDEO, or EPISODE."
    static let title = "The title."
    static let sortTitle = "The title TV sorts by, when it differs from the title."
    static let genre = "The genre."
    static let year = "The year of release."
    static let releaseDate = "When the video was released."
    static let addedDate = "When the video was added to the library."
    static let modifiedDate = "When the library entry last changed."
    static let duration = "Running time in seconds."
    static let description = "The short description."
    static let longDescription =
      "The long description. Read from TV through scripting, which launches TV when it is not running."
    static let comments = "Free-form comments stored on the item."
    static let contentRating = "The content rating label, such as PG-13 or TV-MA."
    static let contentRatingSystem =
      "The rating system the label belongs to, such as mpaa or us-tv."
    static let rating = "The user's rating from 1 through 100, 20 per star; absent when unrated."
    static let playStatus =
      "UNPLAYED when never played, PARTIALLY_PLAYED when started but not played through, otherwise PLAYED."
    static let playCount = "Number of times the video has been played through."
    static let lastPlayedDate = "When the video was last played."
    static let resumePosition =
      "Seconds into the video where playback resumes; 0 when it starts from the beginning. Read from TV through scripting, which launches TV when it is not running."
    static let hd = "Whether the video is high definition."
    static let videoWidth = "Width in pixels, when the library knows it."
    static let videoHeight = "Height in pixels, when the library knows it."
    static let purchased = "Whether the library marks the item as purchased."
    static let drmProtected = "Whether the media is DRM protected."
    static let cloud = "Whether the item is in the cloud library."
    static let locationType =
      "Where the media is: FILE on this Mac, URL, REMOTE in the cloud, or UNKNOWN."
    static let location = "URL of the media file, when it is on this Mac."
    static let fileSize = "Size of the media in bytes."
    static let artworkAvailable = "Whether the item has artwork."
    static let showId = "Identifier of the episode's show."
    static let showTitle = "The title of the episode's show."
    static let seasonNumber = "The season number; absent when the episode has none."
    static let episodeNumber = "The episode's position within its season."
    static let episodeId = "The episode identifier the store assigns, such as a production code."
  }
  enum VideoFilter {
    static let query =
      "Case-insensitive substring of the title, the show title, or the short description."
    static let playStatuses = "Match any of these play statuses; [] matches nothing."
    static let kinds = "Match any of these kinds; [] matches nothing."
    static let genres = "Match any of these genres, ignoring case; [] matches nothing."
    static let hd = "Match high-definition or standard-definition videos."
    static let downloaded = "Match videos whose media is, or is not, a file on this Mac."
    static let releasedFrom =
      "Released at or after this instant: an RFC 3339 timestamp, or YYYY-MM-DD for that day's midnight in the host zone."
    static let releasedBefore = "Released before this instant; same forms as releasedFrom."
    static let addedFrom =
      "Added to the library at or after this instant; same forms as releasedFrom."
    static let addedBefore = "Added to the library before this instant; same forms as releasedFrom."
    static let playedFrom =
      "Last played at or after this instant; same forms as releasedFrom. Never-played videos do not match."
    static let playedBefore =
      "Last played before this instant; same forms as releasedFrom. Never-played videos do not match."
    static let showIds = "Match episodes of any of these shows; [] matches nothing."
    static let seasonNumbers =
      "Match episodes in any of these seasons; 0 matches episodes without a season number."
  }
  enum VideoOrder {
    static let field = "The value to sort by. Missing values sort last; ties use title, then ID."
    static let direction = "Direction of the ordering."
  }
  enum MoviePage {
    static let items = "Movies in this page."
    static let totalCount = "Number of matching movies before pagination."
  }
  enum EpisodePage {
    static let items = "Episodes in this page."
    static let totalCount = "Number of matching episodes before pagination."
  }
  enum Show {
    static let id =
      "Identifier of the show, derived from its title because the library stores only episodes. Treat it as opaque."
    static let title = "The show's title."
    static let sortTitle = "The title TV sorts by, when it differs from the title."
    static let genre = "The genre most of the show's episodes carry."
    static let episodeCount = "Number of the show's episodes in the library."
    static let unplayedEpisodeCount = "Number of those episodes that have never been played."
    static let seasons = "The show's seasons that have episodes in the library, in order."
    static let addedDate = "When the most recently added episode was added."
    static let lastPlayedDate = "When any episode of the show was last played."
  }
  enum Season {
    static let id = "Identifier of the season. Treat it as opaque."
    static let showId = "Identifier of the season's show."
    static let number = "The season number; absent for episodes without one."
    static let episodeCount = "Number of the season's episodes in the library."
    static let unplayedEpisodeCount = "Number of those episodes that have never been played."
  }
  enum ShowFilter {
    static let query = "Case-insensitive substring of the show's title."
    static let genres = "Match shows in any of these genres, ignoring case; [] matches nothing."
    static let hasUnplayedEpisodes = "Match shows that do, or do not, have a never-played episode."
  }
  enum ShowPage {
    static let items = "Shows in this page."
    static let totalCount = "Number of matching shows before pagination."
  }
  enum Summary {
    static let movies = "Counts for movies and home videos."
    static let episodes = "Counts for TV episodes."
    static let shows = "Number of TV shows with at least one episode in the library."
    static let total = "Number of videos."
    static let unplayed = "Number never played."
    static let partiallyPlayed = "Number started but not played through."
    static let played = "Number played through."
    static let durationSeconds = "Total running time in seconds."
    static let unplayedDurationSeconds =
      "Total running time of the never-played videos, in seconds."
  }
  enum NowPlaying {
    static let description =
      "What TV is playing. When TV is not running this answers STOPPED without launching it."
    static let appRunning = "Whether TV is running."
    static let state = "The player's state."
    static let position = "Seconds into the current video; absent when nothing is loaded."
    static let video =
      "The library video being played; absent when stopped or when TV is playing something outside the library."
  }
  enum WatchState {
    static let update =
      "Change a video's watch state through TV, launching TV when it is not running. Only the fields in patch change. Marking a video unwatched cannot be undone on a cloud item, because TV will not accept its play count back. An error with code WRITE_APPLIED means TV accepted the change but did not keep every value; refetch before retrying."
    static let patch = "Fields to change; at least one, and none may be null."
    static let unplayed =
      "true marks the video unwatched, which also resets its play count to 0 and clears its resume position. false removes the unwatched mark without adding a play, so a never-played video becomes PARTIALLY_PLAYED. Applied after the other fields."
    static let playCount =
      "Number of times the video has been played through. TV refuses this for items in the cloud library, with UNSUPPORTED_OPERATION and nothing changed."
    static let rating = "Rating from 0 through 100, 20 per star; 0 removes the rating."
    static let resumePosition =
      "Seconds into the video where playback should resume; 0 starts from the beginning."
  }
}
