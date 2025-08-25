//
//  DirectoryModel.swift
//  explorer
//
//  Created by Martin Puškáč on 24/08/2025.
//

import Foundation
import UniformTypeIdentifiers

struct DirectoryItem: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    let name: String
    let isDirectory: Bool
    let modified: Date?
    let contentTypeIdentifier: String?
    let fileSize: Int64?   // nil for directories

    var contentType: UTType? {
        guard let id = contentTypeIdentifier else { return nil }
        return UTType(id)
    }
}

enum DirectoryError: Error {
    case notDirectory
}

final class DirectoryReader {
    private let fm = FileManager.default

    func list(url: URL) throws -> [DirectoryItem] {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            throw DirectoryError.notDirectory
        }

        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .contentModificationDateKey,
            .localizedNameKey,
            .typeIdentifierKey,
            .fileSizeKey
        ]

        let children = try fm.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsPackageDescendants, .skipsHiddenFiles]
        )

        let items: [DirectoryItem] = children.compactMap { child in
            let v = try? child.resourceValues(forKeys: keys)
            let isDir = v?.isDirectory ?? false
            let name = v?.localizedName ?? child.lastPathComponent
            let modified = v?.contentModificationDate
            let uti = v?.typeIdentifier
            let size = (isDir ? nil : (v?.fileSize).map { Int64($0) })
            return DirectoryItem(url: child,
                                 name: name,
                                 isDirectory: isDir,
                                 modified: modified,
                                 contentTypeIdentifier: uti,
                                 fileSize: size)
        }

        return items
    }
}
