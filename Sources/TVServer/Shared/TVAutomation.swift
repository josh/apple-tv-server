import AppKit
import Carbon
import Foundation

// TV scripting supplies what iTunesLibrary cannot: resume positions, long descriptions,
// the player's state, and every write. Sending TV an Apple event launches it, so only API
// requests that need these reach this file; metrics collection never does.
let tvBundleID = "com.apple.TV"
private let automationSettingsPath = "System Settings > Privacy & Security > Automation"

// -1743: the user has not allowed this server to control TV.
private let notPermittedCode = -1743
// -1728: no such object; a track the library lists but scripting cannot address.
private let noSuchObjectCode = -1728
// -10006: cannot set the property; -10003: the object is not modifiable; -54: the
// permission error TV gives for a play count on an item in the cloud library.
private let cannotSetCodes: Set<Int> = [-10006, -10003, -54]

// -1712: TV did not answer an event in time. Whatever the event was sent to do may
// still have happened.
private let timedOutCode = -1712
struct AutomationTimedOut: Error {}

// A failed Apple event, as the error clients act on.
private func automationError(_ error: NSDictionary, what: String) -> Error {
  let code = error[NSAppleScript.errorNumber] as? Int ?? 0
  let message = error[NSAppleScript.errorMessage] as? String ?? "unknown"
  if code == timedOutCode { return AutomationTimedOut() }
  if code == notPermittedCode {
    return ServerError.notAuthorized(
      "This server is not allowed to control TV; allow it in \(automationSettingsPath)")
  }
  if code == noSuchObjectCode {
    return ServerError.notFound("TV scripting cannot see this item (code \(code)): \(message)")
  }
  if cannotSetCodes.contains(code) {
    return ServerError.unsupportedOperation(
      "TV refused the change (code \(code)): \(message). Items in the cloud library do not accept a play count"
    )
  }
  return ServerError.internalError("\(what) failed (code \(code)): \(message)")
}

// Fixed handlers compiled once per process. No client text becomes source.
@MainActor private var compiledScripts: [String: NSAppleScript] = [:]
@MainActor
func compiledScript(_ source: String, what: String) throws -> NSAppleScript {
  if let script = compiledScripts[source] { return script }
  guard let script = NSAppleScript(source: source) else {
    throw ServerError.internalError("Cannot create \(what)")
  }
  var error: NSDictionary?
  guard script.compileAndReturnError(&error) else {
    throw ServerError.internalError(
      "Cannot compile \(what) (code \(error?[NSAppleScript.errorNumber] as? Int ?? 0))")
  }
  compiledScripts[source] = script
  return script
}
// A fixed AppleScript handler, written once: its name is both the `on` line of its
// source and the subroutine the server calls.
struct AutomationHandler: Sendable {
  let name: String
  let parameters: [String]
  let body: String
  var source: String {
    "on \(name)(\(parameters.joined(separator: ", ")))\n\(body)\nend \(name)\n"
  }
}
// Calls a handler with typed Apple-event arguments, one per parameter.
@MainActor
func call(_ handler: AutomationHandler, _ arguments: [NSAppleEventDescriptor]) throws
  -> NSAppleEventDescriptor
{
  guard arguments.count == handler.parameters.count else {
    throw ServerError.internalError("Wrong argument count for \(handler.name)")
  }
  let script = try compiledScript(handler.source, what: "TV handler \(handler.name)")
  let list = NSAppleEventDescriptor.list()
  for (index, value) in arguments.enumerated() { list.insert(value, at: index + 1) }
  let event = NSAppleEventDescriptor(
    eventClass: AEEventClass(kASAppleScriptSuite), eventID: AEEventID(kASSubroutineEvent),
    targetDescriptor: nil, returnID: -1, transactionID: 0)
  event.setParam(.init(string: handler.name), forKeyword: AEKeyword(keyASSubroutineName))
  event.setParam(list, forKeyword: AEKeyword(keyDirectObject))
  var error: NSDictionary?
  let result = script.executeAppleEvent(event, error: &error)
  if let error { throw automationError(error, what: "TV handler \(handler.name)") }
  return result
}

private func isMissing(_ value: NSAppleEventDescriptor) -> Bool {
  value.descriptorType == DescType(typeType) && value.typeCodeValue == OSType(cMissingValue)
}
private func scriptBoolean(_ value: NSAppleEventDescriptor) throws -> Bool {
  let booleans = [DescType(typeBoolean), DescType(typeTrue), DescType(typeFalse)]
  guard booleans.contains(value.descriptorType) else {
    throw ServerError.internalError("Unsupported boolean value from TV")
  }
  return value.booleanValue
}
// Seconds, which TV reports as a real; a missing value reads as zero.
@Sendable private func scriptSeconds(_ value: NSAppleEventDescriptor) throws -> Double {
  if isMissing(value) { return 0 }
  guard let real = value.coerce(toDescriptorType: DescType(typeIEEE64BitFloatingPoint)) else {
    throw ServerError.internalError("Unsupported number value from TV")
  }
  return real.doubleValue
}
@Sendable private func scriptText(_ value: NSAppleEventDescriptor) -> String? {
  guard !isMissing(value), let text = value.stringValue, !text.isEmpty else { return nil }
  return text
}
// TV sends a date as local wall-clock seconds since 1904, converted with the UTC offset in
// force now rather than on that date. NSAppleEventDescriptor's own conversion uses the
// date's offset, which is an hour off for a date on the other side of a daylight-saving
// change, so the offset in force now is removed here instead.
private func scriptDate(_ value: NSAppleEventDescriptor) -> Date? {
  guard !isMissing(value),
    let long = value.coerce(toDescriptorType: DescType(typeLongDateTime)),
    long.data.count == MemoryLayout<Int64>.size
  else { return nil }
  let wallClock = long.data.withUnsafeBytes { $0.loadUnaligned(as: Int64.self) }
  let macEpoch: TimeInterval = 2_082_844_800
  return Date(
    timeIntervalSince1970: TimeInterval(wallClock) - macEpoch
      - TimeInterval(TimeZone.current.secondsFromGMT()))
}
// Persistent IDs are validated before they are sent, so a malformed one never reaches TV.
func requirePersistentID(_ id: String) throws -> String {
  guard id.range(of: #"^[0-9A-Fa-f]{16}\z"#, options: .regularExpression) != nil else {
    throw ServerError.invalidArgument("id must be the 16 hexadecimal digits of a library item")
  }
  return normalizedID(id)
}

// One property of every library track, keyed by persistent ID.
struct ScriptProperty<Value: Sendable>: Sendable {
  let expression: String
  let decode: @Sendable (NSAppleEventDescriptor) throws -> Value
}
extension ScriptProperty where Value == Double {
  static let resumePositions = Self(expression: "bookmark", decode: scriptSeconds)
}
extension ScriptProperty where Value == String? {
  static let longDescriptions = Self(expression: "long description", decode: scriptText)
}
// Reads the IDs before and after the property so a library that changed in between is
// reported instead of pairing values with the wrong items.
func readProperty<Value: Sendable>(_ property: ScriptProperty<Value>) async throws
  -> [String: Value]
{
  try await onMainActor {
    let source = """
      with timeout of 30 seconds
          tell application id "\(tvBundleID)"
              set lib to library playlist 1
              set idsBefore to persistent ID of every track of lib
              set rows to \(property.expression) of every track of lib
              set idsAfter to persistent ID of every track of lib
              return {idsBefore, rows, idsAfter}
          end tell
      end timeout
      """
    let script = try compiledScript(source, what: "TV property read")
    var error: NSDictionary?
    let result = script.executeAndReturnError(&error)
    if let error {
      let failure = automationError(error, what: "TV property read")
      throw failure is AutomationTimedOut ? ServerError.internalError(timedOutMessage) : failure
    }
    guard result.numberOfItems == 3, let before = result.atIndex(1), let rows = result.atIndex(2),
      let after = result.atIndex(3),
      [before, rows, after].allSatisfy({ $0.descriptorType == DescType(typeAEList) }),
      before.numberOfItems == rows.numberOfItems, after.numberOfItems == rows.numberOfItems
    else { throw ServerError.internalError("Inconsistent TV property read") }
    var output: [String: Value] = [:]
    for index in 0..<rows.numberOfItems {
      guard let value = rows.atIndex(index + 1),
        let id = before.atIndex(index + 1)?.stringValue,
        id == after.atIndex(index + 1)?.stringValue
      else { throw ServerError.internalError("The TV library changed during the read; retry") }
      // updateValue preserves an explicit nil payload when Value is Optional.
      output.updateValue(try property.decode(value), forKey: normalizedID(id))
    }
    return output
  }
}

// Changes to one track's watch state; nil leaves a property alone.
struct WatchStateChanges: Sendable {
  var unplayed: Bool?
  var playCount: Int?
  var rating: Int?
  var resumePosition: Double?
}

extension AutomationHandler {
  // The track is matched by persistent ID before any set event. The play count is set
  // first: TV refuses it for cloud items, and failing there leaves nothing changed.
  // `unplayed` is set last, so an explicit value wins over what TV infers from the count.
  static let trackState = AutomationHandler(
    name: "trackstate",
    parameters: [
      "trackID", "changeCount", "countValue", "changeRating", "ratingValue", "changeBookmark",
      "bookmarkValue", "changeUnplayed", "unplayedValue",
    ],
    body: """
          with timeout of 15 seconds
              tell application id "\(tvBundleID)"
                  set matches to (every track of library playlist 1 whose persistent ID is trackID)
                  if (count of matches) > 1 then error "Track identity is ambiguous"
                  if (count of matches) is 0 then error "No library track has this persistent ID" number -1728
                  set target to item 1 of matches
                  if changeCount then set played count of target to countValue
                  if changeRating then set rating of target to ratingValue
                  if changeBookmark then set bookmark of target to bookmarkValue
                  if changeUnplayed then set unplayed of target to unplayedValue
                  return {persistent ID of target, unplayed of target, played count of target, played date of target, rating of target, bookmark of target, long description of target}
              end tell
          end timeout
      """)
  // Variable names avoid TV's own terms: inside the tell block `position` and `state`
  // would name application properties.
  static let playerState = AutomationHandler(
    name: "playerstate", parameters: [],
    body: """
          with timeout of 10 seconds
              tell application id "\(tvBundleID)"
                  set currentState to player state
                  set currentID to ""
                  set currentSeconds to missing value
                  if currentState is not stopped then
                      try
                          set currentID to persistent ID of current track
                      end try
                      try
                          set currentSeconds to player position
                      end try
                  end if
                  return {currentState, currentID, currentSeconds}
              end tell
          end timeout
      """)
}

// Reads a track's state, applying `changes` first when there are any. One event keeps
// the write and its readback together.
@MainActor
private func trackState(id: String, changes: WatchStateChanges) throws -> TrackState {
  let id = try requirePersistentID(id)
  let result = try call(
    .trackState,
    [
      .init(string: id),
      .init(boolean: changes.playCount != nil), .init(int32: Int32(changes.playCount ?? 0)),
      .init(boolean: changes.rating != nil), .init(int32: Int32(changes.rating ?? 0)),
      .init(boolean: changes.resumePosition != nil), .init(double: changes.resumePosition ?? 0),
      .init(boolean: changes.unplayed != nil), .init(boolean: changes.unplayed ?? false),
    ])
  guard result.numberOfItems == 7, result.atIndex(1)?.stringValue.map(normalizedID) == id,
    let unplayed = result.atIndex(2), let count = result.atIndex(3),
    let played = result.atIndex(4), let rating = result.atIndex(5),
    let bookmark = result.atIndex(6), let long = result.atIndex(7)
  else { throw ServerError.internalError("TV returned an inconsistent track state") }
  return TrackState(
    id: id, unplayed: try scriptBoolean(unplayed), playCount: Int(count.int32Value),
    lastPlayedDate: scriptDate(played),
    rating: Int(rating.int32Value), resumePosition: try scriptSeconds(bookmark),
    longDescription: scriptText(long))
}
private let timedOutMessage = "TV did not answer in time"
// nil when scripting cannot see the track.
@MainActor
func readTrackState(id: String) throws -> TrackState? {
  do { return try trackState(id: id, changes: WatchStateChanges()) } catch let error
    as ServerError
    where error.code == .notFound
  {
    return nil
  } catch is AutomationTimedOut {
    throw ServerError.internalError(timedOutMessage)
  }
}
// Applies the changes and confirms TV kept each one. A value TV did not keep is reported
// as WRITE_APPLIED, since the other changes in the same event may have been stored; so
// is an event TV did not answer, which it may have applied all the same.
@MainActor
func writeTrackState(id: String, changes: WatchStateChanges) throws -> TrackState {
  let state: TrackState
  do { state = try trackState(id: id, changes: changes) } catch is AutomationTimedOut {
    throw ServerError.writeApplied(
      "\(timedOutMessage), so the change to \(id) may or may not have been stored; refetch the item before retrying"
    )
  }
  var dropped: [String] = []
  if let unplayed = changes.unplayed, state.unplayed != unplayed { dropped.append("unplayed") }
  if let count = changes.playCount, state.playCount != count { dropped.append("playCount") }
  if let rating = changes.rating, state.rating != rating { dropped.append("rating") }
  if let position = changes.resumePosition, abs(state.resumePosition - position) >= 1 {
    dropped.append("resumePosition")
  }
  guard dropped.isEmpty else {
    throw ServerError.writeApplied(
      "TV accepted the change to \(id) but did not keep \(dropped.joined(separator: ", ")); refetch the item before retrying"
    )
  }
  return state
}

// TV's four-character codes for its player states.
private let playerStates: [String: PlayerState] = [
  "kPSS": .stopped, "kPSP": .playing, "kPSp": .paused, "kPSF": .fastForwarding,
  "kPSR": .rewinding,
]
private func fourCharacters(_ code: OSType) -> String {
  String(decoding: (0..<4).map { UInt8(code >> (24 - 8 * $0) & 0xFF) }, as: UTF8.self)
}
// The player's state. When TV is not running nothing is playing, and asking would launch it.
@MainActor
func readNowPlaying() throws -> NowPlaying {
  guard !NSRunningApplication.runningApplications(withBundleIdentifier: tvBundleID).isEmpty
  else { return NowPlaying(appRunning: false, state: .stopped, videoId: nil, position: nil) }
  let result: NSAppleEventDescriptor
  do { result = try call(.playerState, []) } catch is AutomationTimedOut {
    throw ServerError.internalError(timedOutMessage)
  }
  guard result.numberOfItems == 3, let code = result.atIndex(1), let track = result.atIndex(2),
    let position = result.atIndex(3),
    let state = playerStates[fourCharacters(code.enumCodeValue)]
  else { throw ServerError.internalError("TV returned an unsupported player state") }
  return NowPlaying(
    appRunning: true, state: state, videoId: scriptText(track).map(normalizedID),
    position: isMissing(position) ? nil : try scriptSeconds(position))
}
