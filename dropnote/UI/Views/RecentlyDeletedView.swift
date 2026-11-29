import SwiftUI

/// Notes that were deleted or self-destructed in the last 7 days.
struct RecentlyDeletedView: View {
    @ObservedObject var store: NotesStore = .shared
    /// Called with the note's id after it was restored, so the caller can show it.
    var onRestored: (UUID) -> Void = { _ in }

    @State private var confirmEmpty = false

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return f
    }()

    var body: some View {
        Group {
            if store.trash.isEmpty {
                emptyState
            } else {
                list
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .alert("Empty Recently Deleted?", isPresented: $confirmEmpty) {
            Button("Delete All", role: .destructive) { store.emptyTrash() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(store.trash.count) \(store.trash.count == 1 ? "note" : "notes") will be deleted permanently. This can't be undone.")
        }
    }

    // MARK: List

    @ViewBuilder
    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Deleted notes stay here for 7 days, then they're removed for good.")
                        .font(.callout)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("Empty") { confirmEmpty = true }
                        .buttonStyle(.plain)
                        .font(.callout.weight(.semibold))
                        .foregroundColor(.red)
                }
                .padding(.bottom, 14)

                VStack(spacing: 0) {
                    ForEach(store.trash) { note in
                        row(note)
                        if note.id != store.trash.last?.id {
                            Divider()
                        }
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(ColorSchemeHelper.borderColor(), lineWidth: 1)
                )
            }
            .padding(.vertical, 20)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 40)
        }
    }

    @ViewBuilder
    private func row(_ note: Note) -> some View {
        HStack(spacing: 12) {
            Image(systemName: note.isLocked ? "lock.fill" : "note.text")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.secondary.opacity(0.7))
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 3) {
                Text(note.title.isEmpty ? "Untitled note" : note.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                // A locked note's body must not leak through the preview line.
                if !note.isLocked, !note.text.isEmpty {
                    Text(note.text)
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Text(statusLine(for: note))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary.opacity(0.7))
            }

            Spacer()

            Button {
                if store.restore(id: note.id) { onRestored(note.id) }
            } label: {
                Text("Restore")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.accentColor.opacity(0.12)))
                    .foregroundColor(.accentColor)
            }
            .buttonStyle(.plain)

            Button {
                store.deletePermanently(trashedID: note.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
                    .padding(5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Delete Now")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contextMenu {
            Button("Restore") {
                if store.restore(id: note.id) { onRestored(note.id) }
            }
            Divider()
            Button("Delete Now", role: .destructive) { store.deletePermanently(trashedID: note.id) }
        }
    }

    private func statusLine(for note: Note) -> String {
        guard let deletedAt = note.deletedAt else { return "" }
        let deleted = "Deleted " + Self.relativeFormatter.localizedString(for: deletedAt, relativeTo: Date())
        let remaining = deletedAt.addingTimeInterval(NotesStore.trashRetention).timeIntervalSinceNow
        let days = max(1, Int((remaining / 86_400).rounded(.up)))
        return "\(deleted) · \(days == 1 ? "1 day" : "\(days) days") left"
    }

    // MARK: Empty

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "trash")
                .font(.system(size: 44, weight: .thin))
                .foregroundColor(.secondary.opacity(0.22))
            Text("Nothing deleted")
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .foregroundColor(.secondary.opacity(0.65))
            Text("Deleted and expired notes stay here for 7 days.")
                .font(.callout)
                .foregroundColor(.secondary.opacity(0.45))
            Spacer()
        }
    }
}
