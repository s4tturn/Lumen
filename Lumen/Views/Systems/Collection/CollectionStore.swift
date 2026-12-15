import Foundation
import Observation

@MainActor @Observable
final class CollectionStore {

    private(set) var entries: [(id: CollectionTask.ID, completedAt: Date)] = []

    private var _earnedTaskIDs: Set<CollectionTask.ID> = []

    private let keychain = KeychainStore(service: "s4tturn.Lumen.collectionCompletion")

    func isCompleted(_ id: CollectionTask.ID) -> Bool {
        _earnedTaskIDs.contains(id)
    }

    func complete(_ id: CollectionTask.ID) {
        guard !_earnedTaskIDs.contains(id) else { return }
        let entry = (id: id, completedAt: Date())
        entries.insert(entry, at: 0)
        _earnedTaskIDs.insert(id)
        Task { [self, keychain] in
            guard !(await keychain.write(id.rawValue)) else { return }
            // Keychain write failed — revert the optimistic update so UI
            // doesn't show a completion that wasn't persisted.
            entries.removeAll { $0.id == id }
            _earnedTaskIDs.remove(id)
        }
    }

    func undo(_ id: CollectionTask.ID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let removed = entries.remove(at: index)
        _earnedTaskIDs.remove(id)
        Task { [self, keychain] in
            guard !(await keychain.remove(id.rawValue)) else { return }
            // Keychain remove failed — restore the entry at its original
            // position (clamped to valid range in case entries changed meanwhile).
            entries.insert(removed, at: min(index, entries.endIndex))
            _earnedTaskIDs.insert(id)
        }
    }

    // Coalesce concurrent refresh calls: if a refresh is already in flight,
    // queue one trailing refresh instead of dropping the request.
    @ObservationIgnored private var refreshInFlight = false
    @ObservationIgnored private var refreshPending = false

    func refresh() async {
        if refreshInFlight {
            refreshPending = true
            return
        }
        refreshInFlight = true
        defer {
            refreshInFlight = false
            if refreshPending {
                refreshPending = false
                Task { [weak self] in await self?.refresh() }
            }
        }
        let keychain = self.keychain
        let stored = await keychain.records()

        let refreshed = stored
            .sorted { $0.modified > $1.modified }
            .compactMap { record in
                CollectionCatalog.entry(for: CollectionTask.ID(record.account))
                    .map { (id: $0.1.id, completedAt: record.modified) }
            }
        entries = refreshed
        _earnedTaskIDs = Set(refreshed.map(\.id))
    }
}
