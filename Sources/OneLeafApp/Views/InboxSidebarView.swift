import SwiftUI
import AppKit
import OneLeafCore

public struct InboxSidebarView: View {
    @ObservedObject public var appState: AppState
    public var autoCollapseOnSelect: Bool = false

    @State private var hoveredItemId: UUID? = nil
    @FocusState private var searching: Bool

    private var filtering: Bool {
        !appState.searchQuery.isEmpty
    }

    public var body: some View {
        let visible = appState.visibleItems
        VStack(spacing: 0) {
            topHeader
            searchField
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if visible.isEmpty {
                            emptyList
                        } else {
                            ForEach(visible) { cardRow($0) }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 2)
                    .padding(.bottom, 10)
                }
                .onChange(of: appState.activeItemId) { id in
                    if let id, visible.contains(where: { $0.id == id }) {
                        reader.scrollTo(id)
                    }
                }
            }
            LeafDivider().opacity(0.65)
            bottomBar
        }
        .onReceive(NotificationCenter.default.publisher(for: .oneLeafFocusSearch)) { _ in
            searching = true
        }
    }

    private var topHeader: some View {
        HStack(spacing: 2) {
            Spacer(minLength: 0)
            OLIconButton(systemName: "sidebar.left", helpText: "\(appState.t("sidebar.inbox")) (⌘\\)") {
                appState.toggleSidebar()
            }
        }
        .padding(.leading, 72)
        .padding(.trailing, 8)
        .frame(height: OL.titleHeight)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(OL.muted.opacity(0.85))
            TextField(appState.t("sidebar.search_placeholder"), text: $appState.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused($searching)
                .onSubmit {
                    if let first = appState.visibleItems.first {
                        appState.selectItem(first.id)
                        if autoCollapseOnSelect && !appState.isSidebarCollapsed {
                            appState.toggleSidebar()
                        }
                    }
                }
            if !appState.searchQuery.isEmpty {
                Button(action: { appState.searchQuery = "" }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(OL.muted.opacity(0.75))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(appState.t("sidebar.reset")))
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 29)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(searching ? OL.surface : OL.fieldFill.opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(searching ? OL.accent.opacity(0.65) : Color.clear, lineWidth: 1)
        )
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private var emptyList: some View {
        VStack(spacing: 8) {
            Image(systemName: filtering ? "magnifyingglass" : "leaf")
                .font(.system(size: 20, weight: .light))
                .foregroundColor(OL.muted.opacity(0.65))
            Text(appState.t(filtering ? "sidebar.no_results" : "sidebar.empty_title"))
                .font(.system(size: 12.5))
                .foregroundColor(OL.muted)
            if filtering {
                Button(appState.t("sidebar.reset")) {
                    appState.searchQuery = ""
                }
                .buttonStyle(.olSoft)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }

    private var bottomBar: some View {
        HStack(spacing: 4) {
            createActionButton("square.and.pencil", "kind.note", "action.new_note", "⌘N") {
                appState.createNewNote()
            }
            createActionButton("scribble", "kind.sketch", "action.new_sketch", "⇧⌘D") {
                appState.createNewSketch()
            }
            Spacer(minLength: 4)
            OLIconButton(systemName: "gearshape", helpText: appState.t("menu.settings")) {
                appState.onRequestOpenSettings?()
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
    }

    private func createActionButton(
        _ icon: String,
        _ label: String,
        _ hint: String,
        _ shortcut: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            action()
            if autoCollapseOnSelect && !appState.isSidebarCollapsed { appState.toggleSidebar() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .medium))
                Text(appState.t(label))
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundColor(.primary.opacity(0.82))
            .padding(.horizontal, 9)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(LeafRowStyle())
        .help("\(appState.t(hint)) (\(shortcut))")
        .accessibilityLabel(Text(appState.t(hint)))
    }

    private func cardRow(_ item: LeafItem) -> some View {
        let isActive = appState.activeItemId == item.id
        let isHovered = hoveredItemId == item.id
        let status = item.kind == .file ? appState.fileStatus(for: item) : nil
        let subtitle = compactSubtitle(for: item, status: status)
        let isUnavailableFile = status?.isAvailable == false

        return NativeDraggableSurface(
            item: { item },
            appState: appState,
            onClick: { _ in
                appState.selectItem(item.id)
                if autoCollapseOnSelect && !appState.isSidebarCollapsed {
                    appState.toggleSidebar()
                }
            }
        ) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.displayTitle.isEmpty ? appState.t("note.untitled") : item.displayTitle)
                        .font(.system(size: 13, weight: isActive ? .semibold : .medium))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(compactDateString(for: item.updatedAt))
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundColor(OL.muted.opacity(0.82))
                        .fixedSize()
                }

                HStack(spacing: 5) {
                    if isUnavailableFile {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundColor(.orange)
                    } else if item.kind != .note {
                        Image(systemName: OL.icon(for: item.kind))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(OL.color(for: item.kind).opacity(0.9))
                    }
                    Text(subtitle.isEmpty ? appState.t("kind.\(item.kind.rawValue)") : subtitle)
                        .font(.system(size: 11.5))
                        .foregroundColor(OL.muted)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
                if isActive {
                    shape.fill(OL.rowSelection)
                        .shadow(color: .black.opacity(0.055), radius: 2.5, y: 1)
                        .overlay(shape.strokeBorder(OL.hairline.opacity(0.85), lineWidth: 0.75))
                } else if isHovered {
                    shape.fill(OL.hover)
                }
            }
            .contentShape(Rectangle())
        }
        .frame(maxWidth: .infinity, minHeight: 54, maxHeight: 54)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityAction {
            appState.selectItem(item.id)
            if autoCollapseOnSelect && !appState.isSidebarCollapsed { appState.toggleSidebar() }
        }
        .onHover { hoveredItemId = $0 ? item.id : nil }
        .contextMenu {
            Button(appState.t("action.rename")) {
                appState.selectItem(item.id)
                if autoCollapseOnSelect && !appState.isSidebarCollapsed {
                    appState.toggleSidebar()
                }
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .oneLeafRenameActiveItem, object: item.id)
                }
            }
            Button(appState.t("action.copy")) {
                _ = appState.copyItem(item)
            }
            Divider()
            Button(role: .destructive) {
                appState.requestDelete(id: item.id)
            } label: {
                Text(appState.t("action.delete"))
            }
        }
    }

    private func compactSubtitle(for item: LeafItem, status: FileAvailabilityStatus?) -> String {
        switch item.kind {
        case .note, .sketch, .image:
            return item.summary
        case .file:
            if case .missing = status { return appState.t("badge.missing") }
            return item.summary
        }
    }

    private func compactDateString(for date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return Self.timeFormatter.string(from: date)
        }
        if cal.isDate(date, equalTo: Date(), toGranularity: .year) {
            return Self.shortDateFormatter.string(from: date)
        }
        return Self.yearDateFormatter.string(from: date)
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d"
        return f
    }()

    private static let yearDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yy/M/d"
        return f
    }()
}
