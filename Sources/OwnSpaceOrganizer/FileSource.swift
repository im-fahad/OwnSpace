import Foundation

/// Where a file came from, as far as the file itself can tell.
public enum FileSource: Hashable, Sendable {
    /// The phone or camera that took it, such as "Apple iPhone 15 Pro".
    case camera(String)
    /// The app or site it came from, such as WhatsApp or Facebook.
    case app(String)
    case screenshot
    case screenRecording
    case airDrop
    /// Saved from a web browser, from a site that isn't one of the known apps.
    case downloaded
    case unknown

    public static let unknownFolder = "Unknown Source"

    /// The folder it goes into when sorting by source.
    public var folderName: String {
        switch self {
        case .camera(let name), .app(let name): OrganizePlanner.folderName(name)
        case .screenshot: "Screenshots"
        case .screenRecording: "Screen Recordings"
        case .airDrop: "AirDrop"
        case .downloaded: "Downloaded"
        case .unknown: Self.unknownFolder
        }
    }
}

/// What a file says about where it came from: its name, what is written inside it, and what macOS
/// noted when it arrived.
public struct SourceClues: Sendable, Equatable {
    public var fileName: String
    /// From the photo or video, such as "Apple iPhone 15 Pro".
    public var camera: String?
    /// The Software tag of a photo, such as "Instagram".
    public var software: String?
    /// The EXIF user comment. iPhone screenshots say "Screenshot".
    public var userComment: String?
    /// IPTC special instructions. Facebook writes a code there that starts with "FBMD".
    public var iptcInstructions: String?
    /// macOS marks the screenshots and screen recordings it takes.
    public var isScreenCapture: Bool
    /// The addresses a browser or app noted when it saved the file: the file's own, then the page.
    public var whereFroms: [String]
    /// The app that saved it, from the quarantine mark macOS keeps on files from outside.
    public var quarantineAgent: String?

    public init(
        fileName: String,
        camera: String? = nil,
        software: String? = nil,
        userComment: String? = nil,
        iptcInstructions: String? = nil,
        isScreenCapture: Bool = false,
        whereFroms: [String] = [],
        quarantineAgent: String? = nil
    ) {
        self.fileName = fileName
        self.camera = camera
        self.software = software
        self.userComment = userComment
        self.iptcInstructions = iptcInstructions
        self.isScreenCapture = isScreenCapture
        self.whereFroms = whereFroms
        self.quarantineAgent = quarantineAgent
    }
}

public enum SourceDetector {
    /// Screen captures first, then an app that names itself, then the camera, then how it arrived.
    /// A photo sent over WhatsApp goes to WhatsApp even when it kept the sender's camera, and a photo
    /// AirDropped from the user's own phone goes to that phone.
    public static func source(of clues: SourceClues) -> FileSource {
        let name = clues.fileName
        if clues.isScreenCapture {
            return FileKinds.mediaKind(of: URL(filePath: name)) == .video ? .screenRecording : .screenshot
        }
        if clues.userComment?.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("Screenshot") == .orderedSame {
            return .screenshot
        }
        if let named = nameRules.first(where: { name.range(of: $0.pattern, options: [.regularExpression, .caseInsensitive]) != nil }) {
            return named.source
        }
        if clues.iptcInstructions?.hasPrefix("FBMD") == true { return .app("Facebook") }
        if let software = clues.software, software.localizedCaseInsensitiveContains("Instagram") { return .app("Instagram") }

        let addresses = clues.whereFroms.compactMap { URL(string: $0) }
        // The page comes after the file's own address and says more: Instagram serves from Facebook's servers.
        for address in addresses.reversed() {
            if address.scheme == "message" { return .app("Mail") }
            if let host = address.host()?.lowercased(), let site = siteApps.first(where: { $0.domains.contains { host == $0 || host.hasSuffix("." + $0) } }) {
                return .app(site.app)
            }
        }
        let agent = clues.quarantineAgent?.trimmingCharacters(in: .whitespaces) ?? ""
        if let app = agentApps[agent] { return .app(app) }

        if let camera = clues.camera, !camera.isEmpty { return .camera(camera) }
        if airDropAgents.contains(agent) { return .airDrop }
        if addresses.contains(where: { ["http", "https", "ftp"].contains($0.scheme?.lowercased() ?? "") }) { return .downloaded }
        if browsers.contains(agent) { return .downloaded }
        return .unknown
    }

    /// File names apps give the files they save. Checked against the whole name, ignoring case.
    static let nameRules: [(pattern: String, source: FileSource)] = [
        // "Screenshot 2024-03-15 at 10.30.00.png" (Mac), "Screenshot_20240315-103000.png" (Android)
        (#"^(screenshot|screen shot|cleanshot)[ _-]"#, .screenshot),
        // "Screen Recording 2024-03-15 at 10.30.00.mov", "RPReplay_Final1710495000.MP4" (iPhone)
        (#"^(screen[ _-]?recording|screenrecorder|rpreplay)"#, .screenRecording),
        // "IMG-20240315-WA0001.jpg" (phone), "WhatsApp Image 2024-03-15 at 10.30.00.jpeg" (Mac and web)
        (#"^(img|vid|aud|ptt|doc|stk)-\d{8}-wa\d+"#, .app("WhatsApp")),
        (#"^whatsapp (image|video|audio|ptt|document|sticker|gif|unknown)"#, .app("WhatsApp")),
        // "FB_IMG_1710495000000.jpg" (phone), "123456_789012345_678901234_n.jpg" (saved from the site)
        (#"^fb_img_\d+"#, .app("Facebook")),
        (#"^\d+_\d+_\d+_[nos]\.[a-z0-9]+$"#, .app("Facebook")),
        // "received_1234567890123456.jpeg"
        (#"^received_\d+"#, .app("Messenger")),
        // "photo_2024-03-15_10-30-00.jpg"
        (#"^(photo|video|sticker)_\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2}"#, .app("Telegram")),
        (#"^snapchat-\d+"#, .app("Snapchat")),
        // "signal-2024-03-15-103000.jpg"
        (#"^signal-\d{4}-\d{2}-\d{2}"#, .app("Signal")),
    ]

    /// Sites matched by the end of the address, so "scontent.xx.fbcdn.net" is Facebook.
    static let siteApps: [(app: String, domains: [String])] = [
        ("Instagram", ["instagram.com", "cdninstagram.com"]),
        ("Messenger", ["messenger.com"]),
        ("Facebook", ["facebook.com", "fb.com", "fbcdn.net", "fbsbx.com"]),
        ("WhatsApp", ["whatsapp.com", "whatsapp.net"]),
        ("Telegram", ["telegram.org", "t.me"]),
        ("TikTok", ["tiktok.com", "tiktokcdn.com", "tiktokcdn-us.com"]),
        ("X (Twitter)", ["x.com", "twitter.com", "twimg.com"]),
        ("Pinterest", ["pinterest.com", "pinimg.com"]),
        ("Reddit", ["reddit.com", "redd.it", "redditmedia.com"]),
        ("Snapchat", ["snapchat.com"]),
    ]

    /// Apps that put their name on what they save. Other apps also do, such as Preview on a screenshot
    /// it edited, so an agent not listed here says nothing.
    static let agentApps: [String: String] = [
        "WhatsApp": "WhatsApp",
        "Telegram": "Telegram",
        "Telegram Desktop": "Telegram",
        "Messenger": "Messenger",
        "Signal": "Signal",
        "Viber": "Viber",
        "Slack": "Slack",
        "Discord": "Discord",
        "Microsoft Teams": "Microsoft Teams",
        "Microsoft Teams (work or school)": "Microsoft Teams",
        "Skype": "Skype",
        "zoom.us": "Zoom",
        "Mail": "Mail",
        "Microsoft Outlook": "Outlook",
        "Messages": "Messages",
    ]

    static let airDropAgents: Set<String> = ["sharingd", "AirDrop"]

    static let browsers: Set<String> = [
        "Safari", "Safari Technology Preview", "Google Chrome", "Google Chrome Canary", "Chromium", "Firefox",
        "Arc", "Microsoft Edge", "Brave Browser", "Opera", "Vivaldi", "Orion", "Dia", "Zen", "DuckDuckGo",
    ]

    // MARK: What macOS noted

    /// The screenshot mark, the download addresses and the quarantine agent, from the file's extended
    /// attributes. A file without them gives empty clues; nothing is read from inside the file.
    public static func systemClues(for url: URL) -> SourceClues {
        var clues = SourceClues(fileName: url.lastPathComponent)
        if let data = attribute("com.apple.metadata:kMDItemIsScreenCapture", of: url),
           let value = try? PropertyListSerialization.propertyList(from: data, format: nil) {
            clues.isScreenCapture = (value as? Bool) ?? (value as? NSNumber)?.boolValue ?? false
        }
        if let data = attribute("com.apple.metadata:kMDItemWhereFroms", of: url),
           let value = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String] {
            clues.whereFroms = value
        }
        if let data = attribute("com.apple.quarantine", of: url) {
            clues.quarantineAgent = quarantineAgent(String(decoding: data, as: UTF8.self))
        }
        return clues
    }

    /// The agent from a quarantine mark such as "0083;65f41a2b;Safari;1D6C…".
    static func quarantineAgent(_ mark: String) -> String? {
        let parts = mark.split(separator: ";", omittingEmptySubsequences: false)
        guard parts.count > 2 else { return nil }
        let agent = parts[2].trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return agent.isEmpty ? nil : agent
    }

    static func attribute(_ name: String, of url: URL) -> Data? {
        url.withUnsafeFileSystemRepresentation { path -> Data? in
            guard let path else { return nil }
            let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
            guard size > 0, size < 1 << 20 else { return nil }
            var data = Data(count: size)
            let read = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
            return read > 0 ? data.prefix(read) : nil
        }
    }
}
