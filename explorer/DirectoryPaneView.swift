//
//  DirectoryPaneFiles.swift
//  explorer
//
//  Created by Martin Puškáč on 24/08/2025.
//

import SwiftUI
import AppKit

struct DirectoryPaneView: View {
    @State private var currentURL: URL
    @State private var items: [DirectoryItem] = []
    @State private var pathField: String = ""
    @State private var errorText: String?
    private let reader = DirectoryReader()

    init(initialURL: URL) {
        _currentURL = State(initialValue: initialURL)
        _pathField = State(initialValue: initialURL.path)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top bar: path field + buttons
            HStack(spacing: 8) {
                TextField("Path", text: $pathField, onCommit: { navigateToPathField() })
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, weight: .regular, design: .monospaced))

                Button("Go") { navigateToPathField() }
                Button("Up") { goUp() }
                Button("Choose…") { chooseFolder() }
            }
            .padding(8)

            Divider()

            // Table of items
            Table(items) {
                TableColumn("Name", value: \.name) { item in
                    HStack(spacing: 6) {
                        Image(systemName: item.isDirectory ? "folder" : "doc.text")
                        Text(item.name)
                            .font(.system(size: 13))
                    }
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        if item.isDirectory {
                            navigate(to: item.url)
                        } else {
                            // later: QuickLook or open in Finder
                        }
                    }
                }
                TableColumn("Modified") { item in
                    Text(item.modified.map { RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: Date()) } ?? "—")
                        .foregroundColor(.secondary)
                }
                TableColumn("Kind") { item in
                    Text(item.isDirectory ? "Folder" : "File")
                        .foregroundColor(.secondary)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let errorText {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundColor(.red)
                        .padding(6)
                }
            }
        }
        .onAppear { refresh() }
    }

    // MARK: - Navigation

    private func refresh() {
        errorText = nil
        do {
            items = try reader.list(url: currentURL)
            pathField = currentURL.path
        } catch {
            errorText = "Cannot open: \(currentURL.path)"
            items.removeAll()
        }
    }

    private func navigate(to url: URL) {
        currentURL = url
        refresh()
    }

    private func navigateToPathField() {
        let candidate = URL(fileURLWithPath: pathField)
        navigate(to: candidate)
    }

    private func goUp() {
        guard let parent = currentURL.deletingLastPathComponentIfNeeded() else { return }
        navigate(to: parent)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = currentURL
        if panel.runModal() == .OK, let url = panel.url {
            navigate(to: url)
        }
    }
}

// Small URL helper
private extension URL {
    func deletingLastPathComponentIfNeeded() -> URL? {
        let parent = deletingLastPathComponent()
        if parent.path == self.path { return nil }
        return parent
    }
}
