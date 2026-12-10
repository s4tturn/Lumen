import Foundation
import Observation

@MainActor @Observable
final class CollectionStore {

    private(set) var entries: [(id: CollectionTask.ID, completedAt: Date)] = []

    private var _earnedTaskIDs: Set<CollectionTask.ID> = []

    var earnedTaskIDs: Set<CollectionTask.ID> { _earnedTaskIDs }

    private let keychain = KeychainStore(service: "s4tturn.Lumen.collectionCompletion")

    func isCompleted(_ id: CollectionTask.ID) -> Bool {
        _earnedTaskIDs.contains(id)
    }

    func complete(_ id: CollectionTask.ID) {
        guard !_earnedTaskIDs.contains(id) else { return }
        entries.insert((id, Date()), at: 0)
        _earnedTaskIDs.insert(id)
        Task { [keychain] in
            guard !(await keychain.write(id.rawValue)) else { return }

            entries.removeAll { $0.id == id }
            _earnedTaskIDs.remove(id)
        }
    }

    func undo(_ id: CollectionTask.ID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let removed = entries.remove(at: index)
        _earnedTaskIDs.remove(id)
        Task { [keychain] in
            guard !(await keychain.remove(id.rawValue)) else { return }

            entries.insert(removed, at: min(index, entries.endIndex))
            _earnedTaskIDs.insert(id)
        }
    }

    func refresh() async {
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
