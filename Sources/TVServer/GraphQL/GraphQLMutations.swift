import Foundation
import GraphQL

// A write can change what this request already read, so the request's cached reads are
// dropped afterward, whether or not it succeeded.
private func afterWrite<T: Sendable>(
  _ context: (any Sendable)?, _ write: () async throws -> T
) async throws -> T {
  let value: T
  do { value = try await write() } catch {
    await (context as? GraphQLContext)?.invalidate()
    throw error
  }
  await (context as? GraphQLContext)?.invalidate()
  return value
}

// An input object's fields, named by the coding keys its decoder reads, in schema order.
private func inputFields<Key: CodingKey>(
  _: Key.Type, _ fields: KeyValuePairs<Key, InputObjectField>
) -> InputObjectFieldMap {
  InputObjectFieldMap(uniqueKeysWithValues: fields.map { ($0.key.stringValue, $0.value) })
}

func makeMutationType(movie: GraphQLObjectType, episode: GraphQLObjectType) throws
  -> GraphQLObjectType
{
  let patch = try GraphQLInputObjectType(
    name: "WatchStatePatch",
    fields: inputFields(
      WatchStateInput.CodingKeys.self,
      [
        .unplayed: InputObjectField(
          type: GraphQLBoolean, description: FieldDocs.WatchState.unplayed),
        .playCount: InputObjectField(type: GraphQLInt, description: FieldDocs.WatchState.playCount),
        .rating: InputObjectField(type: GraphQLInt, description: FieldDocs.WatchState.rating),
        .resumePosition: InputObjectField(
          type: GraphQLFloat, description: FieldDocs.WatchState.resumePosition),
      ]))
  let args: GraphQLArgumentConfigMap = [
    "id": GraphQLArgument(type: GraphQLNonNull(GraphQLID)),
    "patch": GraphQLArgument(
      type: GraphQLNonNull(patch), description: FieldDocs.WatchState.patch),
  ]
  // The saved video resolves like any other; what TV reported for it is kept so its
  // scripting-only fields need no second read.
  func update(_ type: GraphQLObjectType, _ scope: VideoScope) -> GraphQLField {
    GraphQLField(
      type: type, description: FieldDocs.WatchState.update, args: args,
      resolve: { _, args, context, _ in
        let update = try decodeInput(GraphQLPatchArguments<WatchStateInput>.self, from: args)
        let detail = try await afterWrite(context) {
          try await writeWatchState(id: update.id, scope: scope, input: update.patch)
        }
        try await requestContext(context).remember(detail)
        return detail.record
      })
  }
  return try GraphQLObjectType(
    name: "Mutation",
    fields: [
      "updateMovie": update(movie, .movie),
      "updateEpisode": update(episode, .episode),
    ])
}
