import Cocoa

/// AppKit pasteboard helper for copying discovered output images to the system clipboard.
enum OutputPasteboard {
    @discardableResult
    static func copyImage(_ url: URL) -> Bool {
        guard let image = NSImage(contentsOf: url) else { return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        let wroteImage = pb.writeObjects([image])
        if let rawData = try? Data(contentsOf: url), url.pathExtension.lowercased() == "png" {
            pb.setData(rawData, forType: .png)
        }
        return wroteImage
    }
}
