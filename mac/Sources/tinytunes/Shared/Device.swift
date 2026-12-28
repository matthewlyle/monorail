import MediaPlayer
import SwiftUI
import Synchronization

/// The few things that differ between the Mac, iPhone and iPad in the files they share.
enum Device {
    #if os(macOS)
    static let name = "Mac", icon = "laptopcomputer"
    /// Whether it has mobile data, and how many seconds without a connection count as none. A Mac takes a few to find its Wi-Fi after sleeping.
    static let roams = false, wait = 4.0
    /// The most covers a row on Home has room for.
    static let across = 16
    #else
    static let roams = true, wait = 1.0
    static let isPad = UIDevice.current.userInterfaceIdiom == .pad
    static let name = isPad ? "iPad" : "iPhone", icon = isPad ? "ipad" : "iphone"
    static let across = isPad ? 10 : 6
    #endif

    /// The colours covers are kept in. On a Mac, any but the screen's own make macOS keep a second copy of each cover, converted on the main thread.
    nonisolated static let colours = Mutex(CGColorSpace(name: CGColorSpace.sRGB)!)

    /// The app isn't on screen.
    static var isAway: Bool {
        #if os(macOS)
        NSApp.isHidden
        #else
        UIApplication.shared.applicationState == .background
        #endif
    }

    /// VoiceOver takes longer to get to something.
    static var isRead: Bool {
        #if os(macOS)
        NSWorkspace.shared.isVoiceOverEnabled
        #else
        UIAccessibility.isVoiceOverRunning
        #endif
    }

    static func parts(_ c: Color) -> (Double, Double, Double) {
        #if os(macOS)
        let n = NSColor(c).usingColorSpace(.sRGB)!
        return (n.redComponent, n.greenComponent, n.blueComponent)
        #else
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: nil)
        return (r, g, b)
        #endif
    }

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> CTFont {
        #if os(macOS)
        let f = NSFont.systemFont(ofSize: size, weight: weight == .bold ? .bold : .regular)
        return f.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? f
        #else
        let f = UIFont.systemFont(ofSize: size, weight: weight == .bold ? .bold : .regular)
        return f.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? f
        #endif
    }

    /// The system asks for the Now Playing picture on its own queue.
    nonisolated static func picture(_ i: CGImage) -> MPMediaItemArtwork {
        let size = CGSize(width: i.width, height: i.height)
        return MPMediaItemArtwork(boundsSize: size) { _ in
            #if os(macOS)
            NSImage(cgImage: i, size: size)
            #else
            UIImage(cgImage: i)
            #endif
        }
    }
}
