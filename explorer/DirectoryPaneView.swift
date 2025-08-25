import SwiftUI
import AppKit
import Darwin

@MainActor
private final class RootAccessCoordinator {
    static let shared = RootAccessCoordinator()
    var hasPromptedOnce: Bool = false
    var isPromptShowing: Bool = false
}

private extension Notification.Name {
    static let initialRootSelected = Notification.Name("InitialRootSelected")
}

private func realUserHomeURL() -> URL {
    if let pwd = getpwuid(getuid()), let dirPtr = pwd.pointee.pw_dir {
        let path = String(cString: dirPtr)
        return URL(fileURLWithPath: path, isDirectory: true)
    }
    return FileManager.default.homeDirectoryForCurrentUser
}


// MARK: - Directory Watcher (GCD)
private final class DirectoryWatcher {
    private var fileDescriptor: CInt = -1
    private var source: DispatchSourceFileSystemObject?
    private var debounceWork: DispatchWorkItem?

    init() {}

    func start(url: URL, debounceMillis: Int = 250, onChange: @escaping () -> Void) {
        stop()
        // Open directory "for events only" so we don't need read permission
        fileDescriptor = open(url.path, O_EVTONLY)
        guard fileDescriptor >= 0 else { return }

        let mask: DispatchSource.FileSystemEvent = [.write, .delete, .rename, .attrib, .extend]
        let queue = DispatchQueue.global(qos: .utility)
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fileDescriptor,
                                                            eventMask: mask,
                                                            queue: queue)
        source = src

        src.setEventHandler { [weak self] in
            guard let self else { return }
            // Coalesce bursts of events (e.g., copy in progress)
            self.debounceWork?.cancel()
            let work = DispatchWorkItem { DispatchQueue.main.async { onChange() } }
            self.debounceWork = work
            queue.asyncAfter(deadline: .now() + .milliseconds(debounceMillis), execute: work)
        }
        src.setCancelHandler { [weak self] in
            if let fd = self?.fileDescriptor, fd >= 0 { close(fd) }
            self?.fileDescriptor = -1
        }
        src.resume()
    }

    func stop() {
        debounceWork?.cancel(); debounceWork = nil
        source?.cancel(); source = nil
        if fileDescriptor >= 0 { close(fileDescriptor); fileDescriptor = -1 }
    }

    deinit { stop() }
}

private enum SortKey: String, CaseIterable, Identifiable {
    case nameAsc = "Name ↑"
    case nameDesc = "Name ↓"
    case modifiedDesc = "Modified ↓"
    var id: String { rawValue }
}

struct DirectoryPaneView: View {
    // State
    @State private var currentURL: URL
    @State private var items: [DirectoryItem] = []
    @State private var pathField: String
    @State private var errorText: String?

    // Selection
    @State private var selection = Set<DirectoryItem.ID>()

    // Roots
    @State private var roots: [URL] = []

    // UX controls
    @State private var query = ""
    @State private var sortKey: SortKey = .nameAsc
    @State private var foldersFirst: Bool = true

    @State private var watcher = DirectoryWatcher()
    @State private var watchingPath: String? = nil

    private let reader = DirectoryReader()

    init(initialURL: URL) {
        let sandboxHome = FileManager.default.homeDirectoryForCurrentUser
        let normalized: URL
        if initialURL == sandboxHome && sandboxHome.path.contains("/Library/Containers/") {
            normalized = realUserHomeURL()
        } else {
            normalized = initialURL
        }
        _currentURL = State(initialValue: normalized)
        _pathField  = State(initialValue: normalized.path)
    }

    // MARK: - Derived data

    private var filteredSortedItems: [DirectoryItem] {
        var list = items

        if !query.isEmpty {
            let q = query.lowercased()
            list = list.filter { $0.name.lowercased().contains(q) }
        }

        list.sort { (lhs, rhs) in
            // Primary: Folders first (if enabled)
            if foldersFirst {
                if lhs.isDirectory != rhs.isDirectory {
                    return lhs.isDirectory && !rhs.isDirectory
                }
            }

            // Secondary: chosen sort key
            switch sortKey {
            case .nameAsc:
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case .nameDesc:
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedDescending
            case .modifiedDesc:
                let l = lhs.modified
                let r = rhs.modified
                switch (l, r) {
                case (nil, nil):
                    // Tie-breaker by name
                    return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
                case (nil, _):
                    return false // nil (unknown) is older → goes after known dates
                case (_, nil):
                    return true
                case let (l?, r?):
                    if l != r { return l > r } // newest first
                    // Tie-breaker by name
                    return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
                }
            }
        }

        return list
    }

    private var statusText: String {
        let total = items.count
        let selected = selection.count
        if total == 0 { return "No items" }
        if selected == 0 { return "\(total) item\(total == 1 ? "" : "s")" }
        return "\(total) items • \(selected) selected"
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            // Toolbar
            HStack(spacing: 8) {
                // Path
                TextField("Path", text: $pathField, onCommit: navigateFromField)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, weight: .regular, design: .monospaced))
                    .disabled(roots.isEmpty)

                Button("Go", action: navigateFromField).disabled(roots.isEmpty)
                Button("Up", action: goUp).disabled(roots.isEmpty)

                Divider().frame(height: 18)

                // Search
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                    TextField("Search", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 140)
                }
            }
            .padding(8)
            
            HStack(spacing: 8) {
                // Sort + options
                Picker("Sort", selection: $sortKey) {
                    ForEach(SortKey.allCases) { key in
                        Text(key.rawValue).tag(key)
                    }
                }
                .pickerStyle(.menu)

                Toggle("Folders first", isOn: $foldersFirst)
                    .toggleStyle(.switch)

                Spacer()

                // Roots menu
                Menu("Roots") {
                    if roots.isEmpty {
                        Button("Add Home…") { promptForAccess(defaultURL: realUserHomeURL()) }
                    } else {
                        ForEach(roots, id: \.self) { root in
                            Button(root.path) { jump(to: root) }
                        }
                        Divider()
                        Button("Add Another…") { promptForAccess(defaultURL: currentURL) }
                        Button("Manage Roots…") { showManageRoots() }
                    }
                }
                .menuStyle(.borderlessButton)
            }
            .padding(8)

            Divider()

            // Table (selection-bound for native highlight)
            Table(filteredSortedItems, selection: $selection) {
                TableColumn("Name") { item in
                    HStack(spacing: 8) {
                        FileIconView(url: item.url, isDirectory: item.isDirectory)
                            .frame(width: 18, height: 18)
                        Text(item.name)
                            .font(.system(size: 13))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        if item.isDirectory { attemptNavigate(to: item.url) }
                    }
                    .contextMenu {
                        Button("Reveal in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([item.url])
                        }
                        Button("Copy Path") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(item.url.path, forType: .string)
                        }
                    }
                }
                .width(min: 240)

                TableColumn("Modified") { item in
                    Text(item.modified.map {
                        RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: Date())
                    } ?? "—")
                    .foregroundColor(.secondary)
                }
                .width(min: 120, ideal: 160)

                TableColumn("Kind") { item in
                    Text(item.isDirectory ? "Folder" : (item.contentType?.localizedDescription ?? "File"))
                        .foregroundColor(.secondary)
                }
                .width(min: 120, ideal: 160)
            }
            .environment(\.defaultMinListRowHeight, 24)
            .overlay(alignment: .bottomLeading) {
                if let errorText {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundColor(.red)
                        .padding(6)
                }
            }

            Divider()

            // Status bar
            HStack {
                Text(statusText)
                    .foregroundColor(.secondary)
                Spacer()
                Text(currentURL.path)
                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .help(currentURL.path)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(.bar)
        }
        .onAppear {
            // Listen for a root chosen in another pane and sync to it
            NotificationCenter.default.addObserver(forName: .initialRootSelected, object: nil, queue: .main) { note in
                guard let url = note.object as? URL else { return }
                roots = BookmarkStore.shared.all()
                currentURL = url
                pathField = url.path
                refresh()
            }

            roots = BookmarkStore.shared.all()

            if roots.isEmpty {
                currentURL = realUserHomeURL()
                pathField = currentURL.path
                // Only one pane should prompt; others will wait for the notification.
                if !RootAccessCoordinator.shared.hasPromptedOnce && !RootAccessCoordinator.shared.isPromptShowing {
                    RootAccessCoordinator.shared.isPromptShowing = true
                    DispatchQueue.main.async {
                        promptForAccess(
                            defaultURL: realUserHomeURL(),
                            forceFocus: true
                        )
                    }
                } else {
                    // Waiting for the first pane to pick a root; show a friendly status until then.
                    errorText = "Select a root folder to browse."
                }
            } else {
                if !isInsideAnyRoot(currentURL) {
                    currentURL = roots[0]
                    pathField = currentURL.path
                }
                refresh()
            }
        }
    }

    // MARK: - Navigation

    private func refresh() {
        errorText = nil
        guard !roots.isEmpty else {
            items = []; errorText = "Select a root folder to browse."; return
        }
        if !isInsideAnyRoot(currentURL) {
            if let nearest = roots.first { currentURL = nearest; pathField = nearest.path }
        }
        do {
            items = try reader.list(url: currentURL)
            pathField = currentURL.path
            selection.removeAll()
            ensureWatcher(for: currentURL)
        } catch {
            items = []
            errorText = "Cannot open: \(currentURL.path)\n\(error.localizedDescription)"
            ensureWatcher(for: currentURL)
        }
    }

    private func ensureWatcher(for url: URL) {
        let path = url.standardizedFileURL.path
        if watchingPath != path {
            watchingPath = path
            watcher.start(url: url) {
                // Refresh the listing on changes (runs on main via watcher)
                refresh()
            }
        }
    }

    private func isInsideAnyRoot(_ url: URL) -> Bool {
        let candidate = url.standardizedFileURL.path
        return roots.contains { root in
            let base = root.standardizedFileURL.path
            return candidate.hasPrefix(base.hasSuffix("/") ? base : base + "/") || candidate == base
        }
    }

    private func attemptNavigate(to url: URL) {
        if isInsideAnyRoot(url) {
            currentURL = url
            refresh()
        } else {
            promptForAccess(defaultURL: url)
        }
    }

    private func navigateFromField() {
        attemptNavigate(to: URL(fileURLWithPath: pathField))
    }

    private func goUp() {
        attemptNavigate(to: currentURL.deletingLastPathComponent())
    }

    private func jump(to root: URL) {
        currentURL = root
        pathField = root.path
        refresh()
    }

    // MARK: - Permissions prompt (focused/on top)

    private func promptForAccess(defaultURL: URL, forceFocus: Bool = false) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = defaultURL.isFileURL
            ? (defaultURL.hasDirectoryPath ? defaultURL : defaultURL.deletingLastPathComponent())
            : realUserHomeURL()
        panel.message = "Allow access to this folder so the app can browse it."
        panel.prompt  = "Allow Access"

        func accept(_ url: URL) {
            _ = url.startAccessingSecurityScopedResource()
            BookmarkStore.shared.add(url)
            roots = BookmarkStore.shared.all()
            currentURL = url
            pathField = url.path
            RootAccessCoordinator.shared.hasPromptedOnce = true
            NotificationCenter.default.post(name: .initialRootSelected, object: url)
            refresh()
        }

        if let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isKeyWindow }) {
            RootAccessCoordinator.shared.isPromptShowing = true
            if forceFocus { NSApp.activate(ignoringOtherApps: true) }
            panel.beginSheetModal(for: window) { response in
                RootAccessCoordinator.shared.isPromptShowing = false
                if response == .OK, let url = panel.url { accept(url) }
            }
        } else {
            NSApp.activate(ignoringOtherApps: true)
            RootAccessCoordinator.shared.isPromptShowing = true
            panel.makeKeyAndOrderFront(nil)
            if panel.runModal() == .OK, let url = panel.url { accept(url) }
            RootAccessCoordinator.shared.isPromptShowing = false
        }
    }

    // MARK: - Manage roots (simple)

    private func showManageRoots() {
        let alert = NSAlert()
        alert.messageText = "Saved Roots"
        alert.informativeText = roots.isEmpty ? "No saved roots." :
            roots.map { "• \($0.path)" }.joined(separator: "\n")
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Clear All")
        NSApp.activate(ignoringOtherApps: true)
        let resp = alert.runModal()
        if resp == .alertSecondButtonReturn {
            BookmarkStore.shared.clearAll()
            roots = []
            items = []
            selection.removeAll()
            errorText = "Select a root folder to browse."
        }
    }
}

// MARK: - System File Icon View

private struct FileIconView: View {
    let url: URL
    let isDirectory: Bool

    var body: some View {
        if let icon = systemIcon(for: url, isDirectory: isDirectory) {
            Image(nsImage: icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: isDirectory ? "folder" : "doc.text")
                .resizable()
                .aspectRatio(contentMode: .fit)
        }
    }

    private func systemIcon(for url: URL, isDirectory: Bool) -> NSImage? {
        let ws = NSWorkspace.shared
        if isDirectory {
            return ws.icon(forFile: url.path)
        } else {
            return ws.icon(forFile: url.path)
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
