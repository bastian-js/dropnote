import SwiftUI

/// "Deleted “Groceries” · Undo" — replaces the old "Delete note?" alert. The
/// note is already safe in Recently Deleted; this is just the fast way back.
/// Disappears on its own after a few seconds.
struct UndoDeleteToast: View {
    @ObservedObject var store: NotesStore = .shared

    private static let visibleFor: UInt64 = 5_000_000_000

    var body: some View {
        ZStack {
            if let deletion = store.lastDeletion {
                toast(for: deletion)
                    .id(deletion.token)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: deletion.token) {
                        try? await Task.sleep(nanoseconds: Self.visibleFor)
                        guard !Task.isCancelled else { return }
                        await MainActor.run {
                            withAnimation { store.dismissLastDeletion(token: deletion.token) }
                        }
                    }
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: store.lastDeletion)
    }

    @ViewBuilder
    private func toast(for deletion: NotesStore.Deletion) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "trash")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.secondary)

            Text(deletion.title.isEmpty ? "Note deleted" : "Deleted “\(deletion.title)”")
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 6)

            Button {
                let id = deletion.noteID
                withAnimation { store.undoLastDeletion() }
                // Put the restored note back on screen in the popover.
                SearchManager.shared.openNote(id)
            } label: {
                Text("Undo")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.accentColor)
                    .padding(.horizontal, 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .frame(maxWidth: 360)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.12), radius: 8, x: 0, y: 3)
    }
}
