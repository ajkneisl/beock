import BeockKit
import Foundation
import SwiftData

@Observable
final class SyncService {
    private(set) var isSyncing = false
    private(set) var lastSync: Date? = UserDefaults.standard.object(forKey: "lastSync") as? Date
    private(set) var lastError: String?
    private(set) var lastResult: SyncResult?

    /// Push local changes and pull remote ones. Safe to call often; no-ops when signed out.
    func syncNow(context: ModelContext, settings: AppSettings) async {
        guard let config = settings.syncConfig, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            lastResult = try await SyncEngine(context: context, config: config).sync()
            lastSync = .now
            lastError = nil
            UserDefaults.standard.set(lastSync, forKey: "lastSync")
        } catch SyncError.http(401, _) {
            lastError = "Session expired. Sign in again."
        } catch is URLError {
            // Offline at the gym is normal: keep the data local and retry next time.
            lastError = "Offline."
        } catch {
            lastError = "Couldn't sync. \(error.localizedDescription)"
        }
    }

    /// Forget sync state so the next account starts from a clean pull.
    func reset() {
        SyncEngine.resetCursor()
        UserDefaults.standard.removeObject(forKey: "lastSync")
        lastSync = nil
        lastResult = nil
        lastError = nil
    }
}
