import Foundation

enum PDFResolutionResult: Equatable {
    /// Successfully resolved the PDF URL; `updatedReference` is non-nil if the bookmark
    /// or path was refreshed and should be persisted.
    case resolved(url: URL, updatedReference: PDFFileReference?)
    /// Neither bookmark nor fallback path resolved to an existing file on disk.
    case missing(lastKnownPath: String)
}

enum PDFBookmarkResolver {
    static func createReference(for url: URL) -> PDFFileReference {
        let standardized = url.standardizedFileURL
        let bookmarkData = try? standardized.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        return PDFFileReference(
            bookmarkData: bookmarkData,
            lastKnownPath: standardized.path
        )
    }

    static func resolve(_ reference: PDFFileReference) -> PDFResolutionResult {
        let fileManager = FileManager.default

        // 1. Try macOS bookmark resolution first (tracks renames & moves on local volume).
        if let bookmarkData = reference.bookmarkData {
            var isStale = false
            if let resolvedURL = try? URL(
                resolvingBookmarkData: bookmarkData,
                options: [.withoutUI],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) {
                let standardized = resolvedURL.standardizedFileURL
                if fileManager.fileExists(atPath: standardized.path) {
                    let pathChanged = standardized.path != reference.lastKnownPath
                    if isStale || pathChanged {
                        let refreshed = createReference(for: standardized)
                        return .resolved(url: standardized, updatedReference: refreshed)
                    }
                    return .resolved(url: standardized, updatedReference: nil)
                }
            }
        }

        // 2. Fallback to human-readable path (e.g., library synced to another Mac).
        if !reference.lastKnownPath.isEmpty {
            let fallbackURL = URL(fileURLWithPath: reference.lastKnownPath).standardizedFileURL
            if fileManager.fileExists(atPath: fallbackURL.path) {
                let refreshed = createReference(for: fallbackURL)
                return .resolved(url: fallbackURL, updatedReference: refreshed)
            }
        }

        // 3. File cannot be found — surface recovery banner without losing score data.
        return .missing(lastKnownPath: reference.lastKnownPath)
    }
}
