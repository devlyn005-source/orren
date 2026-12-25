import AppKit
import QuickLookThumbnailing
import SceneKit

/// What he is holding for you. Drop files on him and he keeps them in his hands until you drag them off again.
/// Your own files stay where they are; he only remembers them. Things with no lasting place of their own, such as
/// a screenshot's thumbnail or a picture from a web page, are kept in his folder until you take them.
final class Held {
    struct Thing: Equatable { let id: String; var files: [URL] }

    private final class Card {
        let node = SCNNode()
        var size = CharacterView.Spring(), at: SIMD3<Double>?, tilt = CharacterView.Spring()
    }

    private(set) var things: [Thing] = []           // the last one is on top
    private var cards: [String: Card] = [:]
    private let root: SCNNode, folder: URL, key: String
    private let incoming = OperationQueue()
    var onChange: (() -> Void)?

    static let shown = 3
    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff] + NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) }
    static let grip = Arm.Pose(wrist: [0.44, -0.70, 0.66], elbow: [0.74, -0.14, 0.62], hand: [0, 0, 0])
    static let reach = Arm.Pose(wrist: [0.40, -0.86, 0.86], elbow: [0.76, -0.28, 0.66], hand: [-0.25, 0, 0])

    var isEmpty: Bool { things.isEmpty }
    var moving: Bool { cards.values.contains { abs($0.size.velocity) > 0.02 } }

    static var home: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Orren/Held", isDirectory: true) }

    init(_ r: SCNNode, folder: URL = Held.home, key: String = "held") {
        root = r
        self.folder = folder
        self.key = key
        for saved in UserDefaults.standard.array(forKey: key) as? [[Data]] ?? [] {
            let files = saved.compactMap { d -> URL? in
                var stale = false
                return try? URL(resolvingBookmarkData: d, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale)
            }
            if !files.isEmpty { things.append(Thing(id: UUID().uuidString, files: files)) }
        }
        tidy()
        things.forEach(show)
    }

    // MARK: Taking and giving back

    /// Takes whatever is on offer. Returns false if there is nothing he can hold.
    func take(_ p: NSPasteboard) -> Bool {
        if let urls = p.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            let files = urls.compactMap { Self.fleeting($0) ? keep($0) : $0.standardizedFileURL }
            if !files.isEmpty { add(files); return true }
        }
        if let promises = p.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver], !promises.isEmpty, let place = room() {
            let id = UUID().uuidString              // files promised together stay together
            for r in promises {
                r.receivePromisedFiles(atDestination: place, options: [:], operationQueue: incoming) { [weak self] url, error in
                    guard error == nil else { return }
                    DispatchQueue.main.async { self?.add([url], to: id) }
                }
            }
            return true
        }
        if let d = p.data(forType: .png) ?? p.data(forType: .tiff).flatMap({ NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }), let place = room() {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
            let url = place.appendingPathComponent("Picture \(f.string(from: Date())).png")
            guard (try? d.write(to: url)) != nil else { return false }
            add([url])
            return true
        }
        return false
    }

    private func add(_ files: [URL], to id: String = UUID().uuidString) {
        if let i = things.firstIndex(where: { $0.id == id }) { things[i].files += files } else {
            things.removeAll { t in let same = t.files == files; if same { hide(t.id) }; return same }     // the same thing again just comes to the top
            things.append(Thing(id: id, files: files))
        }
        if let t = things.first(where: { $0.id == id }) { show(t) }
        save()
        onChange?()
    }

    /// Something has left his hands.
    func release(_ id: String) {
        guard things.contains(where: { $0.id == id }) else { return }
        things.removeAll { $0.id == id }
        hide(id)
        save()
        onChange?()
    }

    /// He lets go of everything. Your files are already where they belong; anything only he had goes to the desktop.
    /// Returns what he couldn't put down, which he goes on holding.
    func putDown() -> [String] {
        var stuck: [String] = []
        let desk = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        for t in things {
            var left: [URL] = []
            for f in t.files where isOurs(f) && FileManager.default.fileExists(atPath: f.path) {
                do { try FileManager.default.moveItem(at: f, to: Self.free(f.lastPathComponent, in: desk)) } catch { left.append(f); stuck.append(f.lastPathComponent) }
            }
            if left.isEmpty { release(t.id) } else if let i = things.firstIndex(of: t) { things[i].files = left }
        }
        save()
        return stuck
    }

    /// The files to hand over, or nil if they are gone.
    func files(_ id: String) -> [URL]? {
        guard let t = things.first(where: { $0.id == id }) else { return nil }
        let here = t.files.filter { FileManager.default.fileExists(atPath: $0.path) }
        return here.isEmpty ? nil : here
    }

    func name(_ t: Thing) -> String { t.files.count == 1 ? FileManager.default.displayName(atPath: t.files[0].path) : "\(t.files.count) things" }
    func symbol(_ t: Thing) -> String { t.files.count > 1 ? "square.stack.fill" : t.files[0].hasDirectoryPath ? "folder.fill" : "doc.fill" }

    // MARK: Files

    func isOurs(_ u: URL) -> Bool { u.standardizedFileURL.path.hasPrefix(folder.standardizedFileURL.path + "/") }

    /// Files that macOS will soon clear away by itself.
    static func fleeting(_ u: URL) -> Bool {
        let p = u.resolvingSymlinksInPath().path, temp = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().path
        return p.hasPrefix(temp) || p.hasPrefix("/var/folders/") || p.hasPrefix("/private/var/folders/")
    }

    private func room() -> URL? {
        let u = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        return (try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)) == nil ? nil : u
    }

    private func keep(_ u: URL) -> URL? {
        guard let to = room()?.appendingPathComponent(u.lastPathComponent) else { return nil }
        return (try? FileManager.default.copyItem(at: u, to: to)) == nil ? nil : to
    }

    static func free(_ name: String, in place: URL) -> URL {
        let n = name as NSString, dot = n.pathExtension.isEmpty ? "" : "." + n.pathExtension
        var u = place.appendingPathComponent(name), i = 2
        while FileManager.default.fileExists(atPath: u.path) { u = place.appendingPathComponent("\(n.deletingPathExtension) \(i)\(dot)"); i += 1 }
        return u
    }

    private func save() {
        UserDefaults.standard.set(things.map { $0.files.compactMap { try? $0.bookmarkData() } }.filter { !$0.isEmpty }, forKey: key)
    }

    /// Copies you have already taken may still be uploading somewhere, so they are only cleared a day later, and only to the Trash.
    private func tidy() {
        let fm = FileManager.default
        for d in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
            if things.contains(where: { $0.files.contains { $0.standardizedFileURL.path.hasPrefix(d.standardizedFileURL.path + "/") } }) { continue }
            if (try? fm.contentsOfDirectory(atPath: d.path))?.isEmpty == true { try? fm.removeItem(at: d); continue }
            if let made = try? d.resourceValues(forKeys: [.creationDateKey]).creationDate, Date().timeIntervalSince(made) > 86400 { try? fm.trashItem(at: d, resultingItemURL: nil) }
        }
    }

    // MARK: Cards

    private static let wide = 0.86, tall = 0.78

    private func hide(_ id: String) { cards.removeValue(forKey: id)?.node.removeFromParentNode() }

    private func show(_ t: Thing) {
        let c = cards[t.id] ?? Card()
        if cards[t.id] == nil {
            let g = SCNPlane(width: Self.wide, height: Self.tall), m = SCNMaterial()
            m.lightingModel = .constant
            m.writesToDepthBuffer = false
            m.diffuse.mipFilter = .linear
            m.diffuse.maxAnisotropy = 8
            m.isDoubleSided = true
            g.materials = [m]
            c.node.geometry = g
            c.node.name = "Held:" + t.id
            c.node.castsShadow = false
            root.addChildNode(c.node)
            cards[t.id] = c
        }
        let label = name(t), count = t.files.count, first = t.files[0]
        c.node.geometry?.firstMaterial?.diffuse.contents = Self.draw(NSWorkspace.shared.icon(forFile: first.path), photo: false, label: label, count: count)
        if first.hasDirectoryPath { return }
        let ask = QLThumbnailGenerator.Request(fileAt: first, size: CGSize(width: 480, height: 330), scale: 1, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: ask) { [weak c] r, _ in
            guard let image = r?.nsImage else { return }
            DispatchQueue.main.async { c?.node.geometry?.firstMaterial?.diffuse.contents = Self.draw(image, photo: true, label: label, count: count) }
        }
    }

    /// A picture of the thing, with its name on a strip of parchment.
    static func draw(_ image: NSImage, photo: Bool, label: String, count: Int) -> NSImage {
        let box = NSSize(width: wide * 700, height: tall * 700)
        return NSImage(size: box, flipped: false) { _ in
            let ink = NSColor(srgbRed: 0.10, green: 0.08, blue: 0.11, alpha: 1), paper = NSColor(srgbRed: 0.95, green: 0.89, blue: 0.76, alpha: 1)
            let strip = NSRect(x: 14, y: 14, width: box.width - 28, height: 118)
            let area = NSRect(x: 34, y: strip.maxY + 4, width: box.width - 68, height: box.height - strip.maxY - 26)
            let k = min(area.width / max(1, image.size.width), area.height / max(1, image.size.height))
            let z = NSSize(width: image.size.width * k, height: image.size.height * k)
            let at = NSRect(x: area.midX - z.width / 2, y: photo ? area.midY - z.height / 2 : area.minY - z.height * 0.03, width: z.width, height: z.height)
            if photo {
                let edge = NSBezierPath(roundedRect: at.insetBy(dx: -12, dy: -12), xRadius: 8, yRadius: 8)
                paper.setFill(); edge.fill()
                ink.setStroke(); edge.lineWidth = 8; edge.stroke()
            }
            NSGraphicsContext.current?.imageInterpolation = .high
            image.draw(in: at, from: .zero, operation: .sourceOver, fraction: 1)
            let tag = NSBezierPath(roundedRect: strip, xRadius: 16, yRadius: 16)
            paper.setFill(); tag.fill()
            ink.setStroke(); tag.lineWidth = 8; tag.stroke()
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byTruncatingMiddle
            var size = 80.0
            func text() -> NSAttributedString { NSAttributedString(string: label, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: ink, .paragraphStyle: style]) }
            while text().size().width > strip.width - 40, size > 60 { size -= 2 }
            let h = text().size().height
            text().draw(with: NSRect(x: strip.minX + 20, y: strip.midY - h / 2, width: strip.width - 40, height: h), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            if count > 1 {
                let r = NSRect(x: box.width - 132, y: box.height - 132, width: 118, height: 118), dot = NSBezierPath(ovalIn: r)
                NSColor(srgbRed: 0.56, green: 0.17, blue: 0.205, alpha: 1).setFill(); dot.fill()
                ink.setStroke(); dot.lineWidth = 8; dot.stroke()
                let n = NSAttributedString(string: "\(count)", attributes: [.font: NSFont.systemFont(ofSize: 72, weight: .bold), .foregroundColor: NSColor.white]), s = n.size()
                n.draw(at: NSPoint(x: r.midX - s.width / 2, y: r.midY - s.height / 2))
            }
            return true
        }
    }

    /// The drawing that follows the pointer while you pull something off him.
    func picture(_ id: String) -> NSImage? { cards[id]?.node.geometry?.firstMaterial?.diffuse.contents as? NSImage }

    /// Keeps the cards between his hands. `lifted` is where his hands are, or nil while they are busy and things rest on his lap.
    func step(dt: Double, lifted: V3?, facing: simd_quatf?) {
        let place = lifted.map { $0 + V3(0, 0.16, 0.05) } ?? V3(0, 0.74, 0.78)
        for (i, t) in things.reversed().enumerated() {
            guard let c = cards[t.id] else { continue }
            c.node.isHidden = i >= Self.shown
            c.size.step(to: 1, rate: 13, damping: 0.62, dt: dt)
            let side = i == 0 ? 0.0 : i == 1 ? 1.0 : -1.0
            c.tilt.step(to: -0.20 * side, rate: 9, dt: dt)
            let goal = place + V3(0.17 * side, i == 0 ? 0 : 0.13, -0.03 * Double(i)), was = c.at ?? goal
            let now = was + (goal - was) * min(1, dt * 14)
            c.at = now
            c.node.simdPosition = SIMD3<Float>(now)
            let s = Float(max(0.01, c.size.value))
            c.node.simdScale = [s, s, s]
            c.node.renderingOrder = 12 - i
            if let facing { c.node.simdOrientation = facing * simd_quatf(angle: Float(c.tilt.value), axis: [0, 0, 1]) }
        }
    }
}
