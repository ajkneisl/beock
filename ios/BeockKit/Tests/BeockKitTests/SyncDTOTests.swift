import Foundation
import Testing
@testable import BeockKit

struct SyncDTOTests {
    @Test func decodesPullWithMissingTables() throws {
        // What the server sent for an empty database before it started sending every key.
        let json = #"{"changes":{"deletions":[]},"cursor":0,"hasMore":false}"#
        let response = try JSONDecoder().decode(PullResponse.self, from: Data(json.utf8))
        #expect(response.changes.isEmpty)
        #expect(response.cursor == 0)
    }

    @Test func roundTripsChangeSet() throws {
        var changes = ChangeSet()
        changes.deletions = [DeletionDTO(kind: "set_log", id: "a", deletedAt: 1)]
        let decoded = try JSONDecoder().decode(ChangeSet.self, from: JSONEncoder().encode(changes))
        #expect(decoded == changes)
    }
}
