import AppKit
import CoreSpotlight
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct IndexContext: Sendable {
    public let sourceID: String
    public let appURL: URL?
    public let bundledIconName: String?
    public let isMissingBinary: Bool

    public init(
        sourceID: String,
        appURL: URL?,
        bundledIconName: String?,
        isMissingBinary: Bool
    ) {
        self.sourceID = sourceID
        self.appURL = appURL
        self.bundledIconName = bundledIconName
        self.isMissingBinary = isMissingBinary
    }
}

public protocol SearchIndexer: Sendable {
    func index(
        entries: [HistoryEntry],
        staleIDs: [String],
        context: IndexContext
    ) async throws
    func touch(entry: HistoryEntry, context: IndexContext) async throws
    func clear(sourceID: String) async throws
    func clearIconCache() async
}

public extension SearchIndexer {
    func clearIconCache() async {}
}

public enum SpotlightIndexerError: LocalizedError, Sendable {
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .timedOut:
            return "CoreSpotlight request timed out."
        }
    }
}

private final class OnceContinuation: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?

    init(_ continuation: CheckedContinuation<Void, Error>) {
        self.continuation = continuation
    }

    func resume(with result: Result<Void, Error>) {
        let cont: CheckedContinuation<Void, Error>? = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        cont?.resume(with: result)
    }
}

public final class SpotlightIndexer: SearchIndexer, @unchecked Sendable {
    private let searchableIndex: CSSearchableIndex
    private let touchTimeout: TimeInterval
    private let iconCacheLock = NSLock()
    private var iconPNGCache: [String: Data] = [:]

    public init(
        searchableIndex: CSSearchableIndex = .default(),
        touchTimeout: TimeInterval = 2.0
    ) {
        self.searchableIndex = searchableIndex
        self.touchTimeout = touchTimeout
    }

    public static func domainIdentifier(for sourceID: String) -> String {
        "blog.illusion.omnihistory.source.\(sourceID)"
    }

    public func index(
        entries: [HistoryEntry],
        staleIDs: [String],
        context: IndexContext
    ) async throws {
        guard CSSearchableIndex.isIndexingAvailable() else {
            NSLog("[OmniHistory] CoreSpotlight indexing is not available on this system.")
            return
        }

        if !staleIDs.isEmpty {
            try await deleteIdentifiers(staleIDs)
        }

        guard !entries.isEmpty else { return }

        let domain = Self.domainIdentifier(for: context.sourceID)
        let iconData = resolveIconPNG(appURL: context.appURL, bundledIconName: context.bundledIconName)
        let batchSize = 15
        for start in stride(from: 0, to: entries.count, by: batchSize) {
            let end = min(start + batchSize, entries.count)
            let batch: [CSSearchableItem] = autoreleasepool {
                (start..<end).map { index in
                    makeSearchableItem(
                        for: entries[index],
                        rankIndex: index,
                        domain: domain,
                        iconData: iconData,
                        isMissingBinary: context.isMissingBinary
                    )
                }
            }
            try await submitItems(batch)
        }
    }

    public func touch(entry: HistoryEntry, context: IndexContext) async throws {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        let domain = Self.domainIdentifier(for: entry.sourceID)
        let iconData = resolveIconPNG(appURL: context.appURL, bundledIconName: context.bundledIconName)
        let item = makeSearchableItem(
            for: entry,
            rankIndex: 0,
            domain: domain,
            iconData: iconData,
            isMissingBinary: context.isMissingBinary,
            overrideRankingHint: entry.category.rankingRange.upperBound
        )
        try await submitItems([item], timeout: touchTimeout)
    }

    public func clear(sourceID: String) async throws {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        try await deleteDomain(Self.domainIdentifier(for: sourceID))
    }

    public func clearIconCache() async {
        iconCacheLock.withLock {
            iconPNGCache.removeAll()
        }
    }

    private func submitItems(_ items: [CSSearchableItem], timeout: TimeInterval? = nil) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = OnceContinuation(continuation)

            if let timeout {
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                    once.resume(with: .failure(SpotlightIndexerError.timedOut))
                }
            }

            searchableIndex.indexSearchableItems(items) { error in
                if let error {
                    once.resume(with: .failure(error))
                } else {
                    once.resume(with: .success(()))
                }
            }
        }
    }

    private func deleteIdentifiers(_ identifiers: [String]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            searchableIndex.deleteSearchableItems(withIdentifiers: identifiers) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    private func deleteDomain(_ domain: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            searchableIndex.deleteSearchableItems(withDomainIdentifiers: [domain]) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    /// Computes a category-tiered 0–100 Spotlight rankingHint:
    /// Editors (80–100) > SSH Hosts (75–95) > Coding Agent sessions (60–85).
    static func rankingHint(for category: SourceCategory, rankIndex: Int) -> Int {
        let range = category.rankingRange
        if rankIndex <= 0 { return range.upperBound }
        let span = range.upperBound - range.lowerBound
        if rankIndex < 5 {
            return max(range.lowerBound, range.upperBound - rankIndex * 2)
        }
        let step = min(span, 8 + (rankIndex - 4))
        return max(range.lowerBound, range.upperBound - step)
    }

    func makeSearchableItem(
        for entry: HistoryEntry,
        rankIndex: Int,
        domain: String,
        iconData: Data?,
        isMissingBinary: Bool,
        overrideRankingHint: Int? = nil
    ) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .item)

        // Pure title for exact-match scoring in Spotlight
        attributes.title = entry.title
        attributes.displayName = entry.title

        var badges: [String] = []
        if let kindBadge = entry.kind.badgeLabel {
            badges.append("[\(kindBadge)]")
        }
        if isMissingBinary {
            let missingTag = L10n.string("spotlight.missing_binary_badge", fallback: "App/CLI Missing")
            badges.append("[\(missingTag)]")
        }
        let badgePrefix = badges.isEmpty ? "" : " " + badges.joined(separator: " ")
        attributes.contentDescription = "\(entry.sourceDisplayName)\(badgePrefix) • \(entry.subtitle)"

        var alternates: [String] = [
            "\(entry.title) — \(entry.sourceDisplayName)",
            "\(entry.sourceDisplayName) \(entry.title)",
            "ws \(entry.title)"
        ]
        for prefix in entry.searchPrefixes {
            alternates.append("\(prefix) \(entry.title)")
        }
        attributes.alternateNames = PathUtilities.deduplicateKeywords(alternates)

        attributes.keywords = entry.keywords
        attributes.creator = entry.sourceDisplayName
        let hint = overrideRankingHint ?? Self.rankingHint(for: entry.category, rankIndex: rankIndex)
        attributes.rankingHint = NSNumber(value: hint)
        attributes.lastUsedDate = entry.lastOpened ?? Date()
        attributes.contentModificationDate = entry.lastOpened ?? Date()
        attributes.relatedUniqueIdentifier = entry.id

        if let iconData {
            attributes.thumbnailData = iconData
        }

        let item = CSSearchableItem(
            uniqueIdentifier: entry.id,
            domainIdentifier: domain,
            attributeSet: attributes
        )
        item.expirationDate = Date().addingTimeInterval(60 * 60 * 24 * 30)
        return item
    }

    public func resolveIconImage(appURL: URL?, bundledIconName: String?) -> NSImage? {
        if let appURL, FileManager.default.fileExists(atPath: appURL.path) {
            return NSWorkspace.shared.icon(forFile: appURL.path)
        }
        if let bundledIconName, let url = bundledIconURL(named: bundledIconName) {
            return NSImage(contentsOf: url)
        }
        return nil
    }

    func resolveIconPNG(appURL: URL?, bundledIconName: String?, pixelSize: Int = 96) -> Data? {
        if let appURL, FileManager.default.fileExists(atPath: appURL.path) {
            return cachedAppIconPNG(forAppURL: appURL, pixelSize: pixelSize)
        }
        if let bundledIconName {
            return cachedBundledIconPNG(named: bundledIconName)
        }
        return nil
    }

    private func bundledIconURL(named name: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Icons") {
            return url
        }
        if let url = Bundle.main.url(forResource: name, withExtension: "png") {
            return url
        }
        return nil
    }

    private func cachedBundledIconPNG(named name: String) -> Data? {
        let key = "bundled::\(name)"
        iconCacheLock.lock()
        if let cached = iconPNGCache[key] {
            iconCacheLock.unlock()
            return cached
        }
        iconCacheLock.unlock()

        guard let url = bundledIconURL(named: name),
              let data = try? Data(contentsOf: url) else {
            return nil
        }

        iconCacheLock.lock()
        iconPNGCache[key] = data
        iconCacheLock.unlock()
        return data
    }

    private func cachedAppIconPNG(forAppURL appURL: URL, pixelSize: Int) -> Data? {
        let key = "app::\(appURL.path)@\(pixelSize)"
        iconCacheLock.lock()
        if let cached = iconPNGCache[key] {
            iconCacheLock.unlock()
            return cached
        }
        iconCacheLock.unlock()

        let pngData = autoreleasepool {
            renderAppIconViaImageIO(appURL: appURL, pixelSize: pixelSize)
                ?? renderAppIconViaAppKit(appURL: appURL, pixelSize: pixelSize)
        }
        guard let pngData else { return nil }

        iconCacheLock.lock()
        iconPNGCache[key] = pngData
        iconCacheLock.unlock()
        return pngData
    }

    private func renderAppIconViaImageIO(appURL: URL, pixelSize: Int) -> Data? {
        guard let bundle = Bundle(url: appURL) else { return nil }
        let iconName = (bundle.infoDictionary?["CFBundleIconFile"] as? String)
            ?? (bundle.infoDictionary?["CFBundleIconName"] as? String)
        guard let iconName else { return nil }

        let base = iconName.hasSuffix(".icns") ? String(iconName.dropLast(5)) : iconName
        guard let iconURL = bundle.url(forResource: base, withExtension: "icns"),
              let source = CGImageSourceCreateWithURL(iconURL as CFURL, nil) else {
            return nil
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private func renderAppIconViaAppKit(appURL: URL, pixelSize: Int) -> Data? {
        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize,
            pixelsHigh: pixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = NSSize(width: pixelSize, height: pixelSize)

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
            return nil
        }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high

        icon.draw(
            in: NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize),
            from: .zero,
            operation: .copy,
            fraction: 1.0
        )

        return rep.representation(using: .png, properties: [:])
    }
}
