// Deploy Center — pictures in a chat. In the text a picture is its path on a line of its own at the very top; the field and
// the message show it as a small picture. The chat sends the picture itself along, so it still reads no files.

import ImageIO
import SwiftUI

enum ChatImages {
    static let types: Set = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tif", "tiff"]
    /// Pasted pictures, readable for this user only.
    static var folder: URL { QuitApps.configDir.appendingPathComponent("chat-images") }

    static func isImage(_ path: String) -> Bool {
        path.hasPrefix("/") && types.contains((path as NSString).pathExtension.lowercased()) && FileManager.default.fileExists(atPath: path)
    }

    /// The pictures at the top of a text, and the rest.
    static func split(_ text: String) -> (paths: [String], text: String) {
        var paths: [String] = [], rest = Substring(text)
        while rest.hasPrefix("/") {
            let line = rest.prefix { $0 != "\n" }
            guard isImage(String(line)) else { break }
            paths.append(String(line)); rest = rest.dropFirst(line.count + 1)
        }
        return (paths, String(rest))
    }
    static func join(_ paths: [String], _ text: String) -> String { paths.map { $0 + "\n" }.joined() + text }

    /// What ⌘V brings besides text: copied files, or a copied picture, which is saved first. Empty: an ordinary paste.
    static func pasted(_ board: NSPasteboard) -> [URL] {
        if let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty { return files }
        guard board.string(forType: .string) == nil,
              let png = board.data(forType: .png) ?? board.data(forType: .tiff).flatMap({ NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) })
        else { return [] }
        let file = folder.appendingPathComponent(UUID().uuidString + ".png")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard FileManager.default.createFile(atPath: file.path, contents: png, attributes: [.posixPermissions: 0o600]) else { return [] }
        return [file]
    }

    /// Deletes a pasted picture. A file the person added stays.
    static func drop(_ path: String) {
        if (path as NSString).deletingLastPathComponent == folder.path { try? FileManager.default.removeItem(atPath: path) }
    }

    static func scaled(_ path: String, _ side: Int) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                          kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary)
    }

    /// One user message for `claude --input-format stream-json`: the pictures, then the text. A picture that cannot be read is named.
    static func message(_ paths: [String], text: String) -> Data {
        var content: [[String: Any]] = [], text = text
        for p in paths {
            // 2000 pixels are as many as the model looks at; the API takes at most 5 MB per picture, counted as base64.
            guard let rep = scaled(p, 2000).map(NSBitmapImageRep.init(cgImage:)), let png = rep.representation(using: .png, properties: [:]) else {
                text += "\n(This picture could not be read: \(p))"; continue
            }
            let jpeg = png.count > 3_500_000 ? rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) : nil
            content.append(["type": "image", "source": ["type": "base64", "media_type": jpeg == nil ? "image/png" : "image/jpeg", "data": (jpeg ?? png).base64EncodedString()]])
        }
        if !text.isEmpty { content.append(["type": "text", "text": text]) }
        let o: [String: Any] = ["type": "user", "message": ["role": "user", "content": content] as [String: Any]]
        return ((try? JSONSerialization.data(withJSONObject: o)) ?? Data()) + Data("\n".utf8)
    }
}

/// The pictures of a text in a row; `remove` puts a cross on each.
struct ChatThumbs: View {
    let paths: [String]
    var remove: ((String) -> Void)? = nil
    @MainActor private static let cache = NSCache<NSString, NSImage>()

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { ForEach(Array(paths.enumerated()), id: \.offset) { thumb($0.element) } }.padding(.top, 6).padding(.trailing, 6)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func thumb(_ path: String) -> some View {
        Group {
            if !Demo.on, let i = Self.image(path) { Image(nsImage: i).resizable().scaledToFill() } else { Image(systemName: "photo").foregroundStyle(.secondary) }
        }
        .frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(ChatLook.line))
        .accessibilityElement(children: .ignore).accessibilityLabel(L("Picture", "Bild"))
        .overlay(alignment: .topTrailing) {
            if let remove {
                Button { remove(path) } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 16)).symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.7)) }
                    .buttonStyle(.plain).offset(x: 6, y: -6)
                    .help(L("Remove the picture", "Bild entfernen")).accessibilityLabel(L("Remove the picture", "Bild entfernen"))
            }
        }
    }

    @MainActor private static func image(_ path: String) -> NSImage? {
        if let i = cache.object(forKey: path as NSString) { return i }
        guard let c = ChatImages.scaled(path, 288) else { return nil }
        let i = NSImage(cgImage: c, size: .zero); cache.setObject(i, forKey: path as NSString); return i
    }
}
