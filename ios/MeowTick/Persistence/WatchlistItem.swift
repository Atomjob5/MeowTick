import Foundation
import SwiftData

@Model
public final class WatchlistItem {
    @Attribute(.unique) public var code: String
    public var name: String
    public var industry: String
    public var addedAt: Date
    public var sortOrder: Int

    public init(
        code: String,
        name: String,
        industry: String,
        addedAt: Date = Date(),
        sortOrder: Int = 0
    ) {
        self.code = code
        self.name = name
        self.industry = industry
        self.addedAt = addedAt
        self.sortOrder = sortOrder
    }
}
