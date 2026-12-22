//
//  SpacesSettingsView.swift
//  Dynamite — configure notch spaces order
//

import SwiftUI

struct SpacesSettingsView: View {
    @ObservedObject private var spaces = SpacesStore.shared
    @ObservedObject private var language = LanguageManager.shared
    @ObservedObject private var accentColor = AccentColorStore.shared

    var body: some View {
        let _ = accentColor.revision
        Form {
            Section {
                SpaceSettingsRow()
                    .help(L("Drag cards or use the arrows to reorder tabs. ⌘1–⌘N follow the visible order."))
                    .padding(.vertical, 6)

                Button(L("Reset tab order")) {
                    spaces.resetOrder()
                }
            } header: {
                Text(L("Spaces")).font(SettingsFont.header)
            }
        }
        .formStyle(.grouped)
        .id(language.revision)
    }
}

private struct SpaceSettingsRow: View {
    static let cardWidth: CGFloat = 138
    private static let spacing: CGFloat = 8
    private static var stride: CGFloat { cardWidth + spacing }

    @ObservedObject private var spaces = SpacesStore.shared
    @State private var drag: DragPreview?
    @GestureState private var isDragging = false
    @Namespace private var row

    private struct DragPreview {
        let kind: SpaceKind
        let source: Int
        let translation: CGFloat
        let destination: Int

        init(kind: SpaceKind, source: Int, width: CGFloat, count: Int) {
            self.kind = kind
            self.source = source
            let stride = SpaceSettingsRow.stride
            translation = min(max(width, -CGFloat(source) * stride),
                              CGFloat(count - 1 - source) * stride)
            destination = source + Int((translation / stride).rounded())
        }

        func offset(at index: Int) -> CGFloat {
            if index == source { return translation }
            if source < index && index <= destination { return -SpaceSettingsRow.stride }
            if destination <= index && index < source { return SpaceSettingsRow.stride }
            return 0
        }
    }

    var body: some View {
        let entries = spaces.orderedEntries
        HStack(spacing: Self.spacing) {
            ForEach(Array(entries.enumerated()), id: \.element.kind) { index, entry in
                let active = drag?.kind == entry.kind
                SpaceSettingsCard(entry: entry, index: index, count: entries.count, active: active) { delta in
                    withAnimation(.easeInOut(duration: 0.18)) {
                        move(entry.kind, to: index + delta)
                    }
                }
                .highPriorityGesture(reorder(entry.kind))
                .offset(x: drag?.offset(at: index) ?? 0)
                .transaction { if active { $0.animation = nil } }
                .zIndex(active ? 1 : 0)
            }
        }
        .coordinateSpace(name: row)
        .onChange(of: isDragging) { _, tracking in
            // Cancellation skips onEnded.
            if !tracking, drag != nil {
                withAnimation(.easeOut(duration: 0.14)) { drag = nil }
            }
        }
    }

    private func preview(_ kind: SpaceKind, width: CGFloat) -> DragPreview? {
        let entries = spaces.orderedEntries
        guard let source = entries.firstIndex(where: { $0.kind == kind }) else { return nil }
        return DragPreview(kind: kind, source: source, width: width, count: entries.count)
    }

    private func reorder(_ kind: SpaceKind) -> some Gesture {
        // Keep translation independent of the moving card. Track cancellation separately.
        DragGesture(minimumDistance: 6, coordinateSpace: .named(row))
            .updating($isDragging) { _, state, _ in state = true }
            .onChanged { value in
                let next = preview(kind, width: value.translation.width)
                withAnimation(.easeOut(duration: 0.14)) { drag = next }
            }
            .onEnded { value in
                // Reset offsets and move the HStack slots in the same transaction.
                withAnimation(.easeInOut(duration: 0.18)) {
                    drag = nil
                    if let final = preview(kind, width: value.translation.width) {
                        move(kind, to: final.destination)
                    }
                }
            }
    }

    private func move(_ kind: SpaceKind, to destination: Int) {
        guard let source = spaces.orderedEntries.firstIndex(where: { $0.kind == kind }),
              spaces.orderedEntries.indices.contains(destination), source != destination else { return }
        spaces.move(fromOffsets: IndexSet(integer: source),
                    toOffset: destination > source ? destination + 1 : destination)
    }
}

private struct SpaceSettingsCard: View {
    let entry: SpaceConfigEntry
    let index: Int
    let count: Int
    let active: Bool
    let moveBy: (Int) -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                moveButton(-1)
                SpaceIconView(icon: entry.icon, size: entry.icon.prefersLargerTabSize ? 30 : 24)
                    .frame(width: 36, height: 36)
                    .accessibilityHidden(true)
                moveButton(1)
            }
            Text(L(entry.kind.defaultLabelKey))
                .font(SettingsFont.row.weight(.medium))
            if entry.kind.isFeatureEnabled {
                Text(L(entry.icon.displayNameKey))
                    .foregroundStyle(.secondary)
            } else {
                Text(L("Hidden"))
                    .foregroundStyle(.orange)
            }
        }
        .font(SettingsFont.value)
        .lineLimit(1)
        .frame(width: SpaceSettingsRow.cardWidth)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(active ? Color.effectiveAccent : Color.secondary.opacity(0.2),
                              lineWidth: active ? 2 : 1)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(L(entry.kind.defaultLabelKey)))
    }

    private func moveButton(_ delta: Int) -> some View {
        let label = L(delta < 0 ? "Move left" : "Move right")
        return Button {
            moveBy(delta)
        } label: {
            Image(systemName: delta < 0 ? "chevron.left" : "chevron.right")
                .frame(width: 22, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!(0..<count).contains(index + delta))
        .accessibilityLabel(Text(label))
        .help(label)
    }
}
