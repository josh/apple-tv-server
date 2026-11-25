import Foundation

import struct os.OSAllocatedUnfairLock

private let processStart = Date()
private struct RequestKey: Hashable { let route: String, code: Int }
private let requestCounts = OSAllocatedUnfairLock<[RequestKey: Int]>(initialState: [:])

func recordRequest(route: String, code: Int) {
  requestCounts.withLock { $0[RequestKey(route: route, code: code), default: 0] += 1 }
}

// Prometheus metric types the exposition uses.
enum MetricType: String { case counter, gauge }
private func familyHeader(_ name: String, _ type: MetricType, _ help: String) -> [String] {
  ["# HELP \(name) \(help)", "# TYPE \(name) \(type.rawValue)"]
}

// Served even when the library gauges are not: a failed library read must not blank the
// request and liveness series that explain it.
func runtimeMetrics(libraryUp: Bool) -> String {
  var lines: [String] = []
  lines += familyHeader(
    "process_start_time_seconds", .gauge,
    "Start time of the process since the Unix epoch; a change is a restart.")
  lines.append("process_start_time_seconds \(Int(processStart.timeIntervalSince1970))")
  lines += familyHeader(
    "tv_http_requests_total", .counter, "HTTP requests answered, by route and status code.")
  let counts = requestCounts.withLock { $0 }
  for (key, count) in counts.sorted(by: {
    ($0.key.route, $0.key.code) < ($1.key.route, $1.key.code)
  }) {
    lines.append(
      "tv_http_requests_total{route=\"\(metricEscape(key.route))\",code=\"\(key.code)\"} \(count)"
    )
  }
  lines += familyHeader(
    "tv_main_actor_heartbeat_age_seconds", .gauge,
    "Seconds since the main actor last ran a watchdog heartbeat; the process exits past \(mainActorWatchdogLimit.components.seconds)."
  )
  lines.append("tv_main_actor_heartbeat_age_seconds \(mainActorHeartbeatAge() / .seconds(1))")
  lines += familyHeader(
    "tv_library_up", .gauge,
    "1 when the last background library read succeeded and its gauges follow; 0 also while access to the media library is missing."
  )
  lines.append("tv_library_up \(libraryUp ? 1 : 0)")
  lines += familyHeader(
    "tv_library_access_pending", .gauge,
    "1 while the media library has kept an open waiting, as it does while macOS shows its Media & Apple Music prompt; /graphql and /mcp answer NOT_AUTHORIZED meanwhile."
  )
  lines.append("tv_library_access_pending \(libraryAccessPending ? 1 : 0)")
  return lines.joined(separator: "\n") + "\n"
}

func metricEscape(_ text: String) -> String {
  text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\n", with: "\\n")
    .replacingOccurrences(of: "\"", with: "\\\"")
}
actor MetricsCollector {
  private(set) var exposition: String?

  func run(interval: Duration) async {
    var failed = false
    var delay = interval
    while !Task.isCancelled {
      do {
        exposition = try await collectMetrics()
        if failed { serverLogger.info("Metrics collection recovered") }
        failed = false
        delay = interval
      } catch {
        logFailure("Metrics collection failed", error: error)
        exposition = nil
        // Retry after a minute, doubling toward the interval so a lasting failure stays quiet.
        delay = failed ? min(delay * 2, interval) : min(.seconds(60), interval)
        failed = true
      }
      do { try await Task.sleep(for: delay) } catch { return }
    }
  }
}

// Label spellings; case order is the exposition order.
private func label(_ status: PlayStatus) -> String { status.rawValue.lowercased() }
private func label(_ kind: VideoKind) -> String { kind.rawValue.lowercased() }
private enum MediaLocation: String, CaseIterable {
  case local, cloud
  init(_ video: VideoRecord) { self = video.locationType == .file ? .local : .cloud }
}

// Library gauges come from iTunesLibrary alone, so collecting them never launches TV.
// Every label combination is emitted, zeros included, so a series never disappears.
func collectMetrics() async throws -> String {
  let now = Date()
  let data = try await currentLibrary()
  var lines: [String] = []
  func family(_ name: String, _ help: String) { lines += familyHeader(name, .gauge, help) }
  family(
    "tv_observation_timestamp_seconds",
    "When the library gauges were read, since the Unix epoch.")
  lines.append("tv_observation_timestamp_seconds \(Int(now.timeIntervalSince1970))")

  family("tv_movies", "Movies and home videos in the library, by kind, play status, and location.")
  for kind in [VideoKind.movie, .homeVideo] {
    for status in PlayStatus.allCases {
      for location in MediaLocation.allCases {
        let count = data.movies.count {
          $0.kind == kind && $0.playStatus == status && MediaLocation($0) == location
        }
        lines.append(
          "tv_movies{kind=\"\(label(kind))\",play_status=\"\(label(status))\",location=\"\(location.rawValue)\"} \(count)"
        )
      }
    }
  }
  family("tv_episodes", "TV episodes in the library, by play status and location.")
  for status in PlayStatus.allCases {
    for location in MediaLocation.allCases {
      let count = data.episodes.count {
        $0.playStatus == status && MediaLocation($0) == location
      }
      lines.append(
        "tv_episodes{play_status=\"\(label(status))\",location=\"\(location.rawValue)\"} \(count)"
      )
    }
  }
  func duration(_ items: [VideoRecord], _ status: PlayStatus) -> Int {
    Int(items.filter { $0.playStatus == status }.reduce(0) { $0 + ($1.duration ?? 0) })
  }
  family(
    "tv_movies_duration_seconds", "Total running time of movies and home videos, by play status.")
  for status in PlayStatus.allCases {
    lines.append(
      "tv_movies_duration_seconds{play_status=\"\(label(status))\"} \(duration(data.movies, status))"
    )
  }
  family("tv_episodes_duration_seconds", "Total running time of TV episodes, by play status.")
  for status in PlayStatus.allCases {
    lines.append(
      "tv_episodes_duration_seconds{play_status=\"\(label(status))\"} \(duration(data.episodes, status))"
    )
  }
  family("tv_library_bytes", "Total media size the library reports, by kind and location.")
  for kind in VideoKind.allCases {
    for location in MediaLocation.allCases {
      let bytes = (data.movies + data.episodes).filter {
        $0.kind == kind && MediaLocation($0) == location
      }.reduce(0) { $0 + ($1.fileSize ?? 0) }
      lines.append(
        "tv_library_bytes{kind=\"\(label(kind))\",location=\"\(location.rawValue)\"} \(bytes)")
    }
  }

  family("tv_shows", "TV shows with at least one episode in the library.")
  lines.append("tv_shows \(data.shows.count)")
  family("tv_show_info", "One series per show, carrying its title; the value is always 1.")
  for show in data.shows {
    lines.append(
      "tv_show_info{show_id=\"\(metricEscape(show.id))\",title=\"\(metricEscape(show.title))\"} 1")
  }
  family("tv_show_episodes", "Episodes of each show in the library, by play status.")
  let byShow = Dictionary(grouping: data.episodes.filter { $0.showId != nil }, by: { $0.showId! })
  for show in data.shows {
    for status in PlayStatus.allCases {
      let count = (byShow[show.id] ?? []).count { $0.playStatus == status }
      lines.append(
        "tv_show_episodes{show_id=\"\(metricEscape(show.id))\",play_status=\"\(label(status))\"} \(count)"
      )
    }
  }
  return lines.joined(separator: "\n") + "\n"
}
