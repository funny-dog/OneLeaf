import Foundation

public struct WindowRectRecord: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct WorkspaceState: Codable, Equatable, Sendable {
    public static let currentWindowLayoutVersion = 4

    public var activeItemId: UUID?
    public var isSidebarCollapsed: Bool
    public var mainWindowFrame: WindowRectRecord?
    /// Only migrate previous default layouts. Preserve custom frames and sidebar preferences.
    public var windowLayoutVersion: Int?

    public init(
        activeItemId: UUID? = nil,
        isSidebarCollapsed: Bool = false,
        mainWindowFrame: WindowRectRecord? = nil,
        windowLayoutVersion: Int? = WorkspaceState.currentWindowLayoutVersion
    ) {
        self.activeItemId = activeItemId
        self.isSidebarCollapsed = isSidebarCollapsed
        self.mainWindowFrame = mainWindowFrame
        self.windowLayoutVersion = windowLayoutVersion
    }
}

public struct LeafManifest: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var items: [LeafItem]
    public var settings: AppSettings
    public var workspaceState: WorkspaceState

    public init(
        schemaVersion: Int = LeafManifest.currentSchemaVersion,
        items: [LeafItem] = [],
        settings: AppSettings = AppSettings(),
        workspaceState: WorkspaceState = WorkspaceState()
    ) {
        self.schemaVersion = schemaVersion
        self.items = items
        self.settings = settings
        self.workspaceState = workspaceState
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case items
        case settings
        case workspaceState
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? LeafManifest.currentSchemaVersion
        if var itemsContainer = try? container.nestedUnkeyedContainer(forKey: .items) {
            var decoded: [LeafItem] = []
            while !itemsContainer.isAtEnd {
                if let item = try? itemsContainer.decode(LeafItem.self) {
                    decoded.append(item)
                } else {
                    _ = try? itemsContainer.decode(IgnoredDecodable.self)
                }
            }
            self.items = decoded
        } else {
            self.items = []
        }
        self.settings = try container.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
        self.workspaceState = try container.decodeIfPresent(WorkspaceState.self, forKey: .workspaceState) ?? WorkspaceState()
    }
}

private struct IgnoredDecodable: Decodable {}
