import Foundation

public actor DiskCacheStore {
    public static let shared = DiskCacheStore()

    private let baseDirectory: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(directoryName: String = "MeowTickCache", customRoot: URL? = nil) {
        let root: URL
        if let customRoot {
            root = customRoot
        } else {
            root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
        }
        self.baseDirectory = root.appendingPathComponent(directoryName, isDirectory: true)
    }

    public func save<T: Encodable>(_ value: T, key: String) throws {
        try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        let target = fileURL(for: key)
        let data = try encoder.encode(value)
        try data.write(to: target, options: .atomic)
    }

    public func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        let target = fileURL(for: key)
        guard let data = try? Data(contentsOf: target) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    public func exists(key: String) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(for: key).path)
    }

    public func totalCacheBytes() -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: baseDirectory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    public func clearAll() throws {
        if FileManager.default.fileExists(atPath: baseDirectory.path) {
            try FileManager.default.removeItem(at: baseDirectory)
        }
    }

    private func fileURL(for key: String) -> URL {
        let safe = key.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        return baseDirectory.appendingPathComponent("\(safe).json")
    }
}
