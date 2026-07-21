import Foundation

public struct UsageWindow: Codable, Equatable, Sendable {
    public var utilization: Double   // 0...100
    public var resetsAt: Date
    public init(utilization: Double, resetsAt: Date) {
        self.utilization = utilization
        self.resetsAt = resetsAt
    }
}

/// A model-scoped weekly limit (e.g. "Fable") from Anthropic's `limits` array.
/// Optional because most responses/providers don't have one (Codex, older
/// accounts). `label` is the model's display name.
public struct ScopedWindow: Codable, Equatable, Sendable {
    public var label: String
    public var utilization: Double   // 0...100 (used, same convention as UsageWindow)
    public var resetsAt: Date
    public init(label: String, utilization: Double, resetsAt: Date) {
        self.label = label
        self.utilization = utilization
        self.resetsAt = resetsAt
    }
    /// Adapt to a plain UsageWindow so it renders in the same bar/row views.
    public var asWindow: UsageWindow { UsageWindow(utilization: utilization, resetsAt: resetsAt) }
}

public struct UsageSnapshot: Codable, Equatable, Sendable {
    public var fiveHour: UsageWindow
    public var sevenDay: UsageWindow
    /// Most-constraining model-scoped weekly limit, if the account has one.
    public var scoped: ScopedWindow?
    public var fetchedAt: Date
    public init(fiveHour: UsageWindow, sevenDay: UsageWindow, scoped: ScopedWindow? = nil, fetchedAt: Date) {
        self.fiveHour = fiveHour
        self.sevenDay = sevenDay
        self.scoped = scoped
        self.fetchedAt = fetchedAt
    }
}
