import SwiftUI
import AppKit
import OneLeafCore

enum OL {
    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(hex: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
        })
    }

    // Separate ink and fill so white labels stay legible in either appearance.
    static let accent = dynamic(light: 0x167956, dark: 0x6FD6B0)
    static let fill = LinearGradient(
        colors: [Color(nsColor: NSColor(hex: 0x208460)), Color(nsColor: NSColor(hex: 0x14684A))],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    static let window = dynamic(light: 0xF5F5F4, dark: 0x1A1A1C)
    static let sidebarBg = dynamic(light: 0xF3F3F2, dark: 0x1B1B1D)
    static let paper = dynamic(light: 0xFFFFFF, dark: 0x232326)
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x2B2B2F)
    static let fieldFill = dynamic(light: 0xE8E8E6, dark: 0x262629)
    static let muted = dynamic(light: 0x7A7A7E, dark: 0x98989D)
    static let selection = dynamic(light: 0xE6F3EE, dark: 0x213B32)
    static let rowSelection = dynamic(light: 0xFFFFFF, dark: 0x2E2E32)
    static let hairline = dynamic(light: 0xE5E5E3, dark: 0x323236)
    static let hover = Color.primary.opacity(0.048)
    static let backdrop = sidebarBg
    static let titleHeight: CGFloat = 44
    static let toolIconSize: CGFloat = 14.5
    static let toolButtonSize: CGFloat = 28

    public static func color(for kind: LeafItemKind) -> Color {
        switch kind {
        case .note:   return dynamic(light: 0x127255, dark: 0x80DFBB)
        case .sketch: return dynamic(light: 0xBA5C22, dark: 0xF28F5C)
        case .image:  return dynamic(light: 0x8E5CE0, dark: 0xA582EE)
        case .file:   return dynamic(light: 0x6B7280, dark: 0x9CA3AF)
        }
    }

    public static func icon(for kind: LeafItemKind) -> String {
        switch kind {
        case .note: return "doc.text"
        case .sketch: return "scribble"
        case .image: return "photo"
        case .file: return "doc.fill"
        }
    }
}

extension View {
    func leafSurface(_ color: Color = OL.paper, radius: CGFloat = 11) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(shape.fill(color)
            .shadow(color: .black.opacity(0.045), radius: 4, y: 1))
            .overlay(shape.strokeBorder(OL.hairline.opacity(0.85)).allowsHitTesting(false))
    }
}

struct LeafDivider: View {
    var body: some View {
        Rectangle().fill(OL.hairline).frame(height: 1)
    }
}

/// Keep content centered when it fits, with reachable controls in small pop-outs.
struct CenteredContent<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                content.frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

// MARK: - Components

/// Rounded, kind-colored icon tile used in lists and empty states.
public struct KindTile: View {
    public let kind: LeafItemKind
    public var size: CGFloat = 30

    public var body: some View {
        let c = OL.color(for: kind)
        Image(systemName: OL.icon(for: kind))
            .font(.system(size: size * 0.43, weight: .semibold))
            .foregroundColor(c)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
                    .fill(c.opacity(0.12))
            )
    }
}

struct LeafRowStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        RowLabel(label: configuration.label, selected: selected, pressed: configuration.isPressed)
    }

    private struct RowLabel: View {
        let label: ButtonStyleConfiguration.Label
        let selected: Bool
        let pressed: Bool
        @State private var hovered = false

        var body: some View {
            label
                .background(selected ? OL.selection : (hovered || pressed ? OL.hover : .clear),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .opacity(pressed ? 0.7 : 1)
                .onHover { hovered = $0 }
        }
    }
}

struct OLButtonStyle: ButtonStyle {
    var prominent = false
    var destructive = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(prominent ? .white : .primary)
            .padding(.horizontal, 11)
            .frame(minHeight: 28)
            .background {
                if destructive {
                    shape.fill(Color(nsColor: NSColor(hex: 0xBD3536)))
                } else if prominent {
                    shape.fill(OL.fill)
                } else {
                    shape.fill(OL.surface).overlay(shape.strokeBorder(OL.hairline))
                }
            }
            .contentShape(shape)
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.45)
    }
}

extension ButtonStyle where Self == OLButtonStyle {
    static var olSoft: OLButtonStyle { OLButtonStyle() }
    static var olProminent: OLButtonStyle { OLButtonStyle(prominent: true) }
    static var olDestructive: OLButtonStyle { OLButtonStyle(prominent: true, destructive: true) }
}

/// Small rounded square icon button with hover feedback.
public struct OLIconButton: View {
    public let systemName: String
    public let helpText: String
    public var isActive: Bool = false
    public var showBadgeDot: Bool = false
    public let action: () -> Void
    @State private var hover = false

    public init(systemName: String, helpText: String, isActive: Bool = false,
                showBadgeDot: Bool = false, action: @escaping () -> Void) {
        self.systemName = systemName
        self.helpText = helpText
        self.isActive = isActive
        self.showBadgeDot = showBadgeDot
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: systemName)
                    .font(.system(size: OL.toolIconSize, weight: .medium))
                    .foregroundColor(isActive ? OL.accent : (hover ? .primary : OL.muted))
                    .frame(width: OL.toolButtonSize, height: OL.toolButtonSize)
                    .contentShape(Rectangle())
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isActive ? OL.selection : (hover ? OL.hover : .clear))
                    )
                if showBadgeDot {
                    Circle().fill(Color.orange).frame(width: 6, height: 6).offset(x: -3, y: 3)
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
        .help(helpText)
        .accessibilityLabel(Text(helpText))
    }
}

struct OLEmptyState<Actions: View>: View {
    let systemImage: String
    let title: String
    let subtitle: String
    var tint: Color = OL.accent
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        CenteredContent {
            VStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 26, weight: .medium))
                    .foregroundColor(tint)
                    .frame(width: 56, height: 56)
                    .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
                Text(title).font(.system(size: 18, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundColor(OL.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
                actions().padding(.top, 6)
            }
            .padding(20)
        }
    }
}

struct UnavailableEditor: View {
    @ObservedObject var appState: AppState
    let item: LeafItem
    let path: String

    var body: some View {
        OLEmptyState(systemImage: "exclamationmark.triangle",
                     title: appState.t("\(item.kind.rawValue).corrupted_title"),
                     subtitle: appState.t("\(item.kind.rawValue).corrupted_message"), tint: .orange) {
            HStack(spacing: 8) {
                if FileManager.default.fileExists(atPath: path) {
                    Button(appState.t("action.reveal_finder")) {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                    }
                    .buttonStyle(.olSoft)
                }
                Button(appState.t("action.delete"), role: .destructive) {
                    appState.requestDelete(id: item.id)
                }
                .buttonStyle(.olDestructive)
            }
        }
    }
}
