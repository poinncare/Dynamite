import SwiftUI

struct UsageOpenButton: View {
    let rowID: String
    let agentName: String
    let account: UsageAccount?
    let desktop: UsageDesktopApp
    let app: URL?
    @ObservedObject private var service = RateLimitService.shared
    @State private var icon: NSImage?

    private var opening: Bool { service.openingRow == rowID }
    private var failed: Bool { service.failedRow == rowID }
    private var appName: String { desktop.displayName ?? app?.deletingPathExtension().lastPathComponent ?? agentName }
    private var title: String {
        if app == nil { return L("Not installed") }
        if opening { return L("Opening…") }
        if failed { return L("Open failed") }
        return appName
    }

    var body: some View {
        Button {
            if let app {
                Task { await service.openDesktop(rowID: rowID, app: app, using: desktop, account: account) }
            }
        } label: {
            HStack(spacing: 6) {
                if opening {
                    ProgressView().controlSize(.small).frame(width: 20, height: 20)
                } else if let icon {
                    Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                }
                Text(title).font(.notch(size: 11, weight: .semibold))
            }
            .foregroundStyle(failed ? Color.orange : Color.white.opacity(0.92))
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.08)))
        }
        .disabled(app == nil || service.openingRow != nil)
        .accessibilityLabel("\(L("Open")) · \(appName)")
        .help(app == nil || opening || failed ? title : "\(L("Open")) · \(appName)")
        .task(id: app) {
            icon = app.map { NSWorkspace.shared.icon(forFile: $0.path).normalizedOpenButtonIcon() }
        }
    }
}

private extension NSImage {
    func normalizedOpenButtonIcon() -> NSImage {
        let side = 192
        var canvas = CGRect(x: 0, y: 0, width: side, height: side)
        guard let source = cgImage(forProposedRect: &canvas, context: nil, hints: nil),
              let bitmap = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
              ), let pixels = bitmap.data?.assumingMemoryBound(to: UInt8.self)
        else { return self }

        bitmap.draw(source, in: canvas)
        // Include even faint edge pixels so the original corners and shadows survive.
        var bounds = CGRect.null
        for y in 0..<side {
            for x in 0..<side where pixels[(y * side + x) * 4 + 3] != 0 {
                bounds = bounds.union(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        guard !bounds.isNull, let tile = bitmap.makeImage()?.cropping(to: bounds) else { return self }

        // Leave a 10-pixel margin on each side (about 1 point at display size).
        let scale = 172.0 / max(bounds.width, bounds.height)
        let width = bounds.width * scale
        let height = bounds.height * scale
        bitmap.clear(canvas)
        bitmap.draw(tile, in: CGRect(x: canvas.midX - width / 2, y: canvas.midY - height / 2,
                                     width: width, height: height))
        guard let result = bitmap.makeImage() else { return self }
        return NSImage(cgImage: result, size: canvas.size)
    }
}
