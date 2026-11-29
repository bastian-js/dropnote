import Foundation

final class TodoFileService: ObservableObject {
    static let shared = TodoFileService()

    @Published var todos: [TodoItem] = []

    private let todosPath: URL

    private init() {
        self.todosPath = DataFileGuard.folder.appendingPathComponent("todos.json")
        todos = loadFromDisk()
    }

    func save() {
        let snapshot = todos
        let url = todosPath
        DispatchQueue.global(qos: .utility).async {
            let folderURL = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            do {
                try data.write(to: url, options: .atomic)
                DataFileGuard.backupIfNeeded(url)
            } catch {
                print("DropNote: writing todos.json failed: \(error)")
            }
        }
    }

    // MARK: - Mutations by id

    func update(id: UUID, _ mutate: (inout TodoItem) -> Void) {
        guard let i = todos.firstIndex(where: { $0.id == id }) else { return }
        mutate(&todos[i])
        save()
    }

    func add(_ items: [TodoItem]) {
        guard !items.isEmpty else { return }
        todos.append(contentsOf: items)
        save()
    }

    // MARK: - Private

    /// A damaged `todos.json` is moved aside and the newest backup restored —
    /// it used to come back as an empty list, which the next save then wrote over
    /// the real file.
    private func loadFromDisk() -> [TodoItem] {
        switch DataFileGuard.load([TodoItem].self, from: todosPath) {
        case .missing, .unrecoverable:
            return []
        case .loaded(let todos):
            return todos
        case .recovered(let todos, let backupDate):
            NotificationCoordinator.shared.notifyRecoveredFromBackup(what: "todos", backupDate: backupDate)
            return todos
        }
    }
}
