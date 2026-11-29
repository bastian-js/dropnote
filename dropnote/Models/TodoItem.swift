import Foundation

struct TodoItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var isCompleted: Bool = false
    var dueDate: Date?
    var tags: [String] = []
    var createdAt: Date = Date()
    /// The note this todo was made from (⌘⇧T on a line). Optional, so todos
    /// saved by older versions still decode.
    var sourceNoteID: UUID?
}
