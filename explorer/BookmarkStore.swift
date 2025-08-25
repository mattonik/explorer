//
//  BookmarkStore.swift
//  explorer
//
//  Created by Martin Puškáč on 24/08/2025.
//

import Foundation

/// Stores multiple security-scoped bookmarks (e.g., Home, external drives, project folders).
/// On load, resolves bookmarks and starts access for this app session.
final class BookmarkStore {
    static let shared = BookmarkStore()
    private init() {
        migrateFromOldSingleRootIfNeeded()
    }

    // New multi-root storage key
    private let keyMulti = "RootBookmarksV1"
    // Old single-root key (from earlier sample) – used for one-time migration
    private let keyLegacy = "RootFolderBookmarkV1"
    private let defaults = UserDefaults.standard

    // MARK: - Public API used by DirectoryPaneView

    /// Resolve and return all saved root URLs (security scope started).
    func all() -> [URL] {
        guard let datas = defaults.array(forKey: keyMulti) as? [Data], !datas.isEmpty else { return [] }
        var urls: [URL] = []
        for data in datas {
            var isStale = false
            if let url = try? URL(resolvingBookmarkData: data,
                                  options: [.withSecurityScope, .withoutUI],
                                  relativeTo: nil,
                                  bookmarkDataIsStale: &isStale),
               !isStale {
                _ = url.startAccessingSecurityScopedResource()
                urls.append(url)
            }
        }
        return urls
    }

    /// Add a new root (de-duped by standardized path).
    func add(_ url: URL) {
        var datas = (defaults.array(forKey: keyMulti) as? [Data]) ?? []
        let existingURLs = urls(from: datas)
        let newPath = url.standardizedFileURL.path
        guard !existingURLs.contains(where: { $0.standardizedFileURL.path == newPath }) else { return }

        if let data = try? url.bookmarkData(options: [.withSecurityScope],
                                            includingResourceValuesForKeys: nil,
                                            relativeTo: nil) {
            datas.append(data)
            defaults.set(datas, forKey: keyMulti)
        }
    }

    /// Remove a specific root (and stop its security scope).
    func remove(_ url: URL) {
        let path = url.standardizedFileURL.path
        let datas = (defaults.array(forKey: keyMulti) as? [Data]) ?? []
        let urlsResolved = urls(from: datas)
        let filtered: [Data] = zip(datas, urlsResolved).filter { _, u in
            u.standardizedFileURL.path != path
        }.map { $0.0 }
        defaults.set(filtered, forKey: keyMulti)
        url.stopAccessingSecurityScopedResource()
    }

    /// Clear all saved roots.
    func clearAll() {
        let urls = all()
        urls.forEach { $0.stopAccessingSecurityScopedResource() }
        defaults.removeObject(forKey: keyMulti)
    }

    /// True if `url` is inside any saved root.
    func contains(_ url: URL) -> Bool {
        let candidate = url.standardizedFileURL.path
        return all().contains { root in
            let base = root.standardizedFileURL.path
            return candidate.hasPrefix(base.hasSuffix("/") ? base : base + "/") || candidate == base
        }
    }

    // MARK: - Helpers

    private func urls(from datas: [Data]) -> [URL] {
        datas.compactMap { data in
            var isStale = false
            return try? URL(resolvingBookmarkData: data,
                            options: [.withSecurityScope, .withoutUI],
                            relativeTo: nil,
                            bookmarkDataIsStale: &isStale)
        }
    }

    private func migrateFromOldSingleRootIfNeeded() {
        // If multi-root already exists, nothing to do.
        if let datas = defaults.array(forKey: keyMulti) as? [Data], !datas.isEmpty { return }
        // If legacy single-root exists, import it as the first entry.
        guard let legacy = defaults.data(forKey: keyLegacy) else { return }
        defaults.set([legacy], forKey: keyMulti)
        defaults.removeObject(forKey: keyLegacy)
    }
}
