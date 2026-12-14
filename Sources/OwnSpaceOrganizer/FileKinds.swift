import Foundation
import UniformTypeIdentifiers

public enum MediaKind: String, Sendable, Codable {
    case image, video, other
}

public enum FileKinds {
    /// Everyday formats plus the RAW formats of the main camera makers.
    public static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "jpe", "png", "heic", "heif", "hif", "tif", "tiff", "gif", "bmp", "webp", "avif",
        "dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "orf", "rw2", "raf", "srw", "pef", "x3f",
    ]
    public static let videoExtensions: Set<String> = [
        "mov", "mp4", "m4v", "avi", "mkv", "3gp", "3g2", "mts", "m2ts", "wmv", "webm", "mpg", "mpeg",
    ]
    public static var mediaExtensions: Set<String> { imageExtensions.union(videoExtensions) }

    public static func mediaKind(of url: URL) -> MediaKind {
        let ext = url.pathExtension.lowercased()
        if imageExtensions.contains(ext) { return .image }
        if videoExtensions.contains(ext) { return .video }
        return .other
    }
}

/// The folder a file goes into when sorting by type.
public enum FileCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case images = "Images"
    case videos = "Videos"
    case audio = "Audio"
    case documents = "Documents"
    case spreadsheets = "Spreadsheets"
    case presentations = "Presentations"
    case archives = "Archives"
    case installers = "Installers"
    case code = "Code"
    case fonts = "Fonts"
    case other = "Other"

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .images: "photo"
        case .videos: "film"
        case .audio: "music.note"
        case .documents: "doc.text"
        case .spreadsheets: "tablecells"
        case .presentations: "rectangle.on.rectangle"
        case .archives: "archivebox"
        case .installers: "shippingbox"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .fonts: "textformat"
        case .other: "questionmark.folder"
        }
    }

    private static let byExtension: [String: FileCategory] = {
        var table: [String: FileCategory] = [:]
        func add(_ category: FileCategory, _ extensions: [String]) {
            for ext in extensions { table[ext] = category }
        }
        add(.images, Array(FileKinds.imageExtensions) + ["svg", "psd", "ai", "ico", "icns", "eps", "sketch", "fig", "xcf"])
        add(.videos, Array(FileKinds.videoExtensions))
        add(.audio, ["mp3", "wav", "aac", "m4a", "flac", "aif", "aiff", "ogg", "opus", "wma", "mid", "midi"])
        add(.documents, ["pdf", "doc", "docx", "txt", "rtf", "rtfd", "md", "pages", "odt", "epub", "tex", "log"])
        add(.spreadsheets, ["xls", "xlsx", "csv", "tsv", "numbers", "ods"])
        add(.presentations, ["ppt", "pptx", "key", "odp"])
        add(.archives, ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "iso"])
        add(.installers, ["dmg", "pkg", "mpkg", "exe", "msi", "apk", "ipa", "deb", "rpm", "appimage"])
        add(.code, [
            "swift", "js", "mjs", "cjs", "ts", "tsx", "jsx", "py", "rb", "go", "rs", "java", "kt", "c", "cc", "cpp",
            "h", "hpp", "m", "mm", "cs", "php", "html", "htm", "css", "scss", "sass", "less", "json", "xml",
            "yml", "yaml", "toml", "sh", "zsh", "bash", "sql", "ipynb", "vue", "svelte", "dart", "lua",
        ])
        add(.fonts, ["ttf", "otf", "woff", "woff2", "ttc"])
        return table
    }()

    public static func of(_ url: URL) -> FileCategory {
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty else { return .other }
        if let known = byExtension[ext] { return known }
        guard let type = UTType(filenameExtension: ext) else { return .other }
        if type.conforms(to: .image) { return .images }
        if type.conforms(to: .audiovisualContent) && !type.conforms(to: .audio) { return .videos }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .spreadsheet) { return .spreadsheets }
        if type.conforms(to: .presentation) { return .presentations }
        if type.conforms(to: .diskImage) { return .installers }
        if type.conforms(to: .archive) { return .archives }
        if type.conforms(to: .sourceCode) || type.conforms(to: .script) { return .code }
        if type.conforms(to: .font) { return .fonts }
        if type.conforms(to: .pdf) || type.conforms(to: .text) || type.conforms(to: .compositeContent) { return .documents }
        return .other
    }
}
