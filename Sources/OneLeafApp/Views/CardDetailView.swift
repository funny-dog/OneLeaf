import SwiftUI
import AppKit
import QuickLookThumbnailing
import OneLeafCore

public struct ImageCardDetailView: View {
    @ObservedObject public var appState: AppState
    public let item: LeafItem

    @State private var loadedImage: NSImage?
    @State private var loadFailed = false

    public var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                NativeDraggableSurface(item: { item }, appState: appState) {
                    ZStack {
                        OL.window
                        if let image = loadedImage {
                            Image(nsImage: image)
                                .resizable()
                                .scaledToFit()
                                .shadow(color: .black.opacity(0.13), radius: 5, y: 2)
                                .padding(18)
                        } else if loadFailed {
                            Label(appState.t("image.unavailable"), systemImage: "photo")
                                .foregroundColor(OL.muted)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                }
                .contextMenu {
                    Button(appState.t("action.copy")) { _ = appState.copyItem(item) }
                }
            }
            LeafDivider()
            HStack(spacing: 6) {
                if let w = item.pixelWidth, let h = item.pixelHeight {
                    Text("\(w) × \(h)").font(.system(size: 11)).monospacedDigit()
                        .foregroundColor(OL.muted).lineLimit(1).minimumScaleFactor(0.85)
                }
                Spacer(minLength: 0)
                OLIconButton(systemName: "doc.on.doc", helpText: appState.t("action.copy")) {
                    _ = appState.copyItem(item)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 46)
        }
        .background(OL.paper)
        .task(id: item.id) {
            loadedImage = nil
            loadFailed = false
            guard let rel = item.managedRelativePath else {
                loadFailed = true
                return
            }
            let url = appState.repository.layout.url(forRelativePath: rel)
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
            guard !Task.isCancelled else { return }
            loadedImage = data.flatMap { NSImage(data: $0) }
            loadFailed = loadedImage == nil
        }
    }
}

public struct FileCardDetailView: View {
    @ObservedObject public var appState: AppState
    public let item: LeafItem

    @State private var previewImage: NSImage?

    public var body: some View {
        let status = appState.fileStatus(for: item)

        CenteredContent {
            VStack(alignment: .leading, spacing: 16) {
                NativeDraggableSurface(
                    item: { item },
                    appState: appState,
                    onClick: { clicks in
                        if clicks == 2, let url = status.resolvedURL { NSWorkspace.shared.open(url) }
                    }
                ) {
                    HStack(spacing: 14) {
                        if let image = previewImage {
                            Image(nsImage: image).resizable().scaledToFit()
                                .frame(width: 72, height: 72)
                                .shadow(color: .black.opacity(0.1), radius: 4, y: 2)
                        } else {
                            KindTile(kind: item.kind, size: 64)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.displayTitle)
                                .font(.system(size: 17, weight: .semibold))
                                .lineLimit(2).truncationMode(.middle)
                            HStack(spacing: 5) {
                                if !status.isAvailable {
                                    HStack(spacing: 4) {
                                        Image(systemName: "exclamationmark.triangle").font(.system(size: 10.5))
                                        Text(appState.t("badge.missing")).font(.system(size: 11.5))
                                    }
                                    .foregroundColor(.orange)
                                }
                                if let size = item.fileSizeBytes {
                                    let prefix = status.isAvailable ? "" : "· "
                                    Text("\(prefix)\(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))")
                                        .font(.system(size: 11.5)).foregroundColor(OL.muted)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, minHeight: 86, maxHeight: 86)
                .contextMenu {
                    if let url = status.resolvedURL {
                        Button(appState.t("action.open_file")) { NSWorkspace.shared.open(url) }
                        Button(appState.t("action.reveal_finder")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        Divider()
                        Button(appState.t("action.copy")) { _ = appState.copyItem(item) }
                    }
                }
                if !status.isAvailable {
                    Text(appState.t("file.missing_short"))
                        .font(.system(size: 12))
                        .foregroundColor(.orange)
                }

                if let url = status.resolvedURL {
                    HStack(spacing: 8) {
                        Button(appState.t("action.reveal_finder")) {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                        .buttonStyle(.olProminent)

                        Button(appState.t("action.open_file")) {
                            NSWorkspace.shared.open(url)
                        }
                        .buttonStyle(.olSoft)
                    }
                }
            }
            .frame(maxWidth: 414, alignment: .leading)
            .padding(20)
        }
        .task(id: "\(item.id.uuidString)-\(appState.statusRefreshToken)") {
            await loadThumbnailAsync(for: status)
        }
    }

    private func loadThumbnailAsync(for status: FileAvailabilityStatus) async {
        guard let url = status.resolvedURL else {
            previewImage = nil
            return
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 96, height: 96)
        previewImage = icon

        let req = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: 320, height: 320),
            scale: 2.0,
            representationTypes: .thumbnail
        )
        if let thumb = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req) {
            guard !Task.isCancelled else { return }
            previewImage = thumb.nsImage
        }
    }
}
