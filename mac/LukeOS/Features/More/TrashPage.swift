import SwiftUI

/// Everything deleted in the last 30 days: put it back, or delete it for good.
struct TrashPage: View {
    @State private var items: [TrashItem] = []
    @State private var loaded = false
    @State private var confirmEmpty = false

    private static let symbols = ["task": "checkmark.circle", "note": "square.and.pencil", "document": "doc.text", "project": "folder",
                                  "inspiration": "lightbulb", "card": "rectangle.on.rectangle", "entry": "archivebox", "folder": "folder",
                                  "whiteboard": "square.on.circle", "episode": "music.note", "link": "link"]

    var body: some View {
        PageScroll {
            if !loaded {
                DelayedSpinner()
            } else if items.isEmpty {
                EmptyNote(text: "Trash is empty.", symbol: "trash")
            } else {
                Card {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                        if i > 0 { Hairline() }
                        TrashRow(item: item, symbol: Self.symbols[item.type] ?? "doc", restore: { restore(item) }, delete: { deleteForever(item) })
                    }
                }
            }
        }
        .navigationTitle("Trash")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Empty Trash") { confirmEmpty = true }.disabled(items.isEmpty)
            }
        }
        .confirmationDialog("Empty Trash?", isPresented: $confirmEmpty) {
            Button("Delete \(items.count) for Good", role: .destructive) {
                items = []
                Task { await Repo.change("empty_trash", [:]) }
            }
        } message: {
            Text("This can't be undone.")
        }
        .loads {
            if let f = try? await Repo.fetch("list_trash", as: [TrashItem].self) { items = f }
            loaded = true
        }
    }

    private func restore(_ i: TrashItem) {
        withAnimation(Motion.snappy) { items.removeAll { $0 == i } }
        Task {
            await Repo.change("restore_from_trash", ["type": .string(i.type), "id": .string(i.id)])
            await TaskStore.shared.refresh()
        }
        Toasts.shared.show("Restored")
    }

    private func deleteForever(_ i: TrashItem) {
        withAnimation(Motion.snappy) { items.removeAll { $0 == i } }
        Task { await Repo.change("delete_forever", ["type": .string(i.type), "id": .string(i.id)]) }
    }
}

private struct TrashRow: View {
    var item: TrashItem
    var symbol: String
    var restore: () -> Void
    var delete: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: Space.m) {
            Image(systemName: symbol).font(.icon(.row)).foregroundStyle(Color.icon).frame(width: Size.iconColumn)
            VStack(alignment: .leading, spacing: 2) {
                Text((item.title ?? "").isEmpty ? "Untitled" : item.title!).textStyle(.control, color: .text).lineLimit(1)
                Text("\(item.type.capitalized) · deleted \(Stamp.relative(item.deletedAt))").textStyle(.meta, color: .mutedText)
            }
            Spacer()
            if let p = item.project {
                HStack(spacing: Space.xs) {
                    ProjectDot(color: p.color, size: 7)
                    Text(p.name).textStyle(.meta, color: .mutedText)
                }
            }
            Button("Restore", action: restore).controlSize(.small).opacity(hovering ? 1 : 0)
        }
        .padding(.horizontal, Space.inset)
        .padding(.vertical, Space.row)
        .background(hovering ? Color.muted.opacity(0.6) : .clear)
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Restore", systemImage: "arrow.uturn.backward", action: restore)
            Button("Delete Forever", systemImage: "trash", role: .destructive, action: delete)
        }
    }
}
