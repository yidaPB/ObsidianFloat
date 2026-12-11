import SwiftUI
import ObsidianFloatCore

struct QuickSwitcherOverlay: View {
    @EnvironmentObject private var appState: AppState
    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @FocusState private var searchFocused: Bool

    private var results: [NoteItem] {
        appState.searchNotes(query: query, limit: 25)
    }

    private var canCreateNewNote: Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return !results.contains { $0.title.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.24)
                .ignoresSafeArea()
                .onTapGesture {
                    appState.showQuickSwitcher = false
                }

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索 Vault 笔记或输入名称新建…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                        .focused($searchFocused)
                        .onSubmit {
                            confirmSelection()
                        }

                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        appState.showQuickSwitcher = false
                    } label: {
                        Text("Esc")
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.escape, modifiers: [])
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

                Divider().opacity(0.4)

                // Quick shortcuts row
                HStack(spacing: 6) {
                    Button {
                        appState.showQuickSwitcher = false
                        appState.openDailyNoteInLiveMode()
                    } label: {
                        Label("今日日记", systemImage: "calendar")
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        appState.showQuickSwitcher = false
                        appState.openInboxInLiveMode()
                    } label: {
                        Label("收集箱", systemImage: "tray")
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Spacer()
                    Text("\(appState.indexedNotes.count) 篇笔记")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)

                Divider().opacity(0.3)

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            if canCreateNewNote {
                                Button {
                                    let title = query.trimmingCharacters(in: .whitespacesAndNewlines)
                                    appState.createAndOpenNote(title: title)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "plus.circle.fill")
                                            .foregroundStyle(Color.accentColor)
                                        Text("新建笔记：\(query.trimmingCharacters(in: .whitespacesAndNewlines))")
                                            .font(.system(size: 13, weight: .medium))
                                        Spacer()
                                        Text("新建")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                                }
                                .buttonStyle(.plain)
                            }

                            ForEach(Array(results.enumerated()), id: \.element.id) { idx, note in
                                Button {
                                    appState.openLiveNote(note)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "doc.text")
                                            .font(.caption)
                                            .foregroundStyle(idx == selectedIndex ? Color.white : Color.secondary)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(note.title)
                                                .font(.system(size: 13, weight: .medium))
                                                .lineLimit(1)
                                            if !note.folderPath.isEmpty {
                                                Text(note.folderPath)
                                                    .font(.system(size: 10.5))
                                                    .opacity(0.7)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(idx == selectedIndex ? Color.accentColor : Color.clear)
                                    )
                                    .foregroundStyle(idx == selectedIndex ? Color.white : Color.primary)
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: selectedIndex) { _, newIdx in
                        proxy.scrollTo(newIdx, anchor: .center)
                    }
                }
                .frame(maxHeight: 260)
            }
            .frame(maxWidth: 370)
            .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
            .padding(18)
        }
        .onAppear {
            selectedIndex = 0
            searchFocused = true
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
        .onKeyPress(.downArrow) {
            if !results.isEmpty {
                selectedIndex = (selectedIndex + 1) % results.count
            }
            return .handled
        }
        .onKeyPress(.upArrow) {
            if !results.isEmpty {
                selectedIndex = (selectedIndex - 1 + results.count) % results.count
            }
            return .handled
        }
    }

    private func confirmSelection() {
        if !results.isEmpty && selectedIndex < results.count {
            appState.openLiveNote(results[selectedIndex])
        } else if canCreateNewNote {
            let title = query.trimmingCharacters(in: .whitespacesAndNewlines)
            appState.createAndOpenNote(title: title)
        }
    }
}
