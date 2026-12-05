import Foundation

enum SortField: String, CaseIterable, Identifiable {
    case type
    case name
    case custom
    case rating
    case flag
    case label
    case dateModified
    case dateCreated
    /// Capture date (EXIF / QuickTime / PNG / generator), else creation, else
    /// modification date (GeoMetadata.swift, `CaptureDateResolver`).
    case captureDate
    case size

    var id: String { rawValue }

    var title: String {
        switch self {
        case .type: return "Kind"
        case .name: return "Name"
        case .custom: return "Custom Order"
        case .rating: return "Rating"
        case .flag: return "Flag"
        case .label: return "Label"
        case .dateModified: return "Date Modified"
        case .dateCreated: return "Date Created"
        case .captureDate: return "Capture Date"
        case .size: return "Size"
        }
    }

    var systemImage: String {
        switch self {
        case .type: return "square.grid.2x2"
        case .name: return "textformat.abc"
        case .custom: return "line.3.horizontal.decrease.circle"
        case .rating: return "star.fill"
        case .flag: return "flag.fill"
        case .label: return "circle.fill"
        case .dateModified: return "clock"
        case .dateCreated: return "calendar"
        case .captureDate: return "camera"
        case .size: return "internaldrive"
        }
    }

    /// Whether the field has an ascending/descending choice.
    var supportsDirection: Bool { self != .custom }
}

enum SortDirection: String, CaseIterable {
    case asc
    case desc

    var title: String {
        switch self {
        case .asc: return "Ascending"
        case .desc: return "Descending"
        }
    }
}

/// How the content browser lays out the listing.
enum BrowserViewMode: String, CaseIterable, Identifiable {
    case grid
    case list

    var id: String { rawValue }

    var title: String {
        switch self {
        case .grid: return "Grid"
        case .list: return "List"
        }
    }

    var systemImage: String {
        switch self {
        case .grid: return "square.grid.2x2"
        case .list: return "list.bullet"
        }
    }
}

/// Field the listing is grouped by (sections in the content browser).
enum GroupByField: String, CaseIterable, Identifiable {
    case none
    case model
    case sampler
    case seed
    case day
    /// Month / year of the capture date (else creation, else modification date).
    case month
    case year
    case type
    case flag
    case label
    /// Hue bucket of the first dominant colour (from the visual index).
    case colorFamily

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "None"
        case .model: return "Model"
        case .sampler: return "Sampler"
        case .seed: return "Seed"
        case .day: return "Day Modified"
        case .month: return "Month"
        case .year: return "Year"
        case .type: return "Kind"
        case .flag: return "Flag"
        case .label: return "Label"
        case .colorFamily: return "Colour Family"
        }
    }
}

/// One section of the grouped listing. `indices` point into `processedFolderContents`
/// and keep that list's order.
struct ContentGroup: Identifiable, Hashable {
    let id: String
    let title: String
    let indices: [Int]
}

struct SortConfig: Equatable {
    var field: SortField = .type
    var direction: SortDirection = .asc
}

enum FileTypeFilter: String, CaseIterable, Hashable {
    case plib
    case aoe
    case moodboard
    case story
    case png
    case jpg
    case webp
    case gif
    case otherImages
    case video
    case audio
    case unsupported

    var displayName: String {
        switch self {
        case .plib: return "Prompt Library (.plib)"
        case .aoe: return "Art Official Elements (.aoe)"
        case .moodboard: return "Mood Boards (.mlmboard)"
        case .story: return "Story Projects (.stry)"
        case .png: return "PNG Images"
        case .jpg: return "JPEG Images"
        case .webp: return "WebP Images"
        case .gif: return "GIF Images"
        case .otherImages: return "Other Images"
        case .video: return "Videos"
        case .audio: return "Audio"
        case .unsupported: return "Unsupported Files"
        }
    }
}

struct FilterConfig: Equatable {
    static let defaultHiddenFileTypes: Set<FileTypeFilter> = [.unsupported]

    var hiddenFileTypes: Set<FileTypeFilter> = Self.defaultHiddenFileTypes

    var filterMinRating: Int = 0

    /// Pick / reject filter.
    var flagFilter: FlagFilter = .all

    /// Finder label numbers to show (any of; 0 = no label). Empty = no filter.
    var labelFilter: Set<Int> = []

    /// Dominant-colour filter (1–3 colours + tolerance). Nil = no filter.
    var colorFilter: ColorFilter?

    var activeCount: Int {
        hiddenFileTypes.subtracting(Self.defaultHiddenFileTypes).count
            + (filterMinRating > 0 ? 1 : 0)
            + (flagFilter != .all ? 1 : 0)
            + (labelFilter.isEmpty ? 0 : 1)
            + (colorFilter == nil ? 0 : 1)
    }

    /// True when the flag and label filters let a file with these values through.
    func passesCullFilters(flag: FileFlag, labelNumber: Int?) -> Bool {
        guard flagFilter.includes(flag) else { return false }
        return labelFilter.isEmpty || labelFilter.contains(FinderLabel(labelNumber: labelNumber).rawValue)
    }

    func hides(_ fileType: FileTypeFilter) -> Bool {
        hiddenFileTypes.contains(fileType)
    }

    mutating func setHidden(_ hidden: Bool, for fileType: FileTypeFilter) {
        if hidden {
            hiddenFileTypes.insert(fileType)
        } else {
            hiddenFileTypes.remove(fileType)
        }
    }
}

/// The browser header's All / Images / Videos / Audio switch (v2). A view onto
/// `FilterConfig.hiddenFileTypes`: picking one shows only its file types (and
/// folders); any other mix of types matches no segment.
enum BrowserMedia: String, CaseIterable, Hashable {
    case all, images, videos, audio

    var title: String {
        switch self {
        case .all: return "All"
        case .images: return "Images"
        case .videos: return "Videos"
        case .audio: return "Audio"
        }
    }

    /// The file types shown; nil means every supported type.
    var visibleTypes: Set<FileTypeFilter>? {
        switch self {
        case .all: return nil
        // .plib and .aoe are prompt images.
        case .images: return [.png, .jpg, .webp, .gif, .otherImages, .plib, .aoe]
        case .videos: return [.video]
        case .audio: return [.audio]
        }
    }
}

extension FilterConfig {
    private static var supportedTypes: Set<FileTypeFilter> {
        Set(FileTypeFilter.allCases).subtracting([.unsupported])
    }

    /// The segment matching the file-type filter, or nil for a custom mix.
    var media: BrowserMedia? {
        let visible = Self.supportedTypes.subtracting(hiddenFileTypes)
        if visible == Self.supportedTypes { return .all }
        return BrowserMedia.allCases.first { $0.visibleTypes == visible }
    }

    /// Shows only `media`'s file types. Unsupported files stay as they were.
    mutating func setMedia(_ media: BrowserMedia) {
        let keepUnsupported = hiddenFileTypes.contains(.unsupported)
        if let visible = media.visibleTypes {
            hiddenFileTypes = Self.supportedTypes.subtracting(visible)
        } else {
            hiddenFileTypes = []
        }
        if keepUnsupported { hiddenFileTypes.insert(.unsupported) }
    }
}
