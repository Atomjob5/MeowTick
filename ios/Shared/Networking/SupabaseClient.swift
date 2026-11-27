import Foundation

public enum SupabaseClientError: Error, LocalizedError, Sendable {
    case notConfigured
    case invalidURL
    case httpError(statusCode: Int, message: String)
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "尚未配置 Supabase 地址或只读 Anon Key"
        case .invalidURL:
            return "Supabase URL 格式无效"
        case let .httpError(code, message):
            return "服务返回 HTTP \(code): \(message)"
        case .emptyResponse:
            return "服务返回为空"
        }
    }
}

public actor SupabaseClient {
    private let session: URLSession
    private let configProvider: @Sendable () -> SupabaseConfig
    private let decoder: JSONDecoder

    public init(
        session: URLSession? = nil,
        configProvider: @escaping @Sendable () -> SupabaseConfig = { SupabaseConfig.current() }
    ) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 15
            cfg.timeoutIntervalForResource = 30
            cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: cfg)
        }
        self.configProvider = configProvider
        self.decoder = JSONDecoder()
    }

    public func probeMeta() async throws -> (probe: RadarMetaProbe, latencyMs: Int) {
        let query = [
            URLQueryItem(name: "select", value: "trade_date,generated_at_iso"),
            URLQueryItem(name: "id", value: "eq.1"),
            URLQueryItem(name: "limit", value: "1"),
        ]
        let (rows, ms): ([RadarMetaProbe], Int) = try await request(
            path: "/rest/v1/radar_meta",
            method: "GET",
            queryItems: query
        )
        guard let first = rows.first else {
            throw SupabaseClientError.emptyResponse
        }
        return (first, ms)
    }

    public func fetchRadarSnapshot() async throws -> (snapshot: RadarSnapshot, latencyMs: Int) {
        try await request(
            path: "/rest/v1/rpc/get_radar_snapshot",
            method: "POST",
            body: Data("{}".utf8)
        )
    }

    public func fetchWidgetSignals() async throws -> WidgetSignals {
        let (signals, _): (WidgetSignals, Int) = try await request(
            path: "/rest/v1/rpc/get_widget_signals",
            method: "POST",
            body: Data("{}".utf8)
        )
        return signals
    }

    public func fetchETFHolders(code: String) async throws -> ETFHoldersDetail {
        let query = [
            URLQueryItem(name: "select", value: "code,nt_holders_json,all_holders_json"),
            URLQueryItem(name: "code", value: "eq.\(code)"),
            URLQueryItem(name: "limit", value: "1"),
        ]
        let (rows, _): ([ETFHoldersDetail], Int) = try await request(
            path: "/rest/v1/etfs",
            method: "GET",
            queryItems: query
        )
        guard let first = rows.first else {
            throw SupabaseClientError.emptyResponse
        }
        return first
    }

    public func fetchETFDailySeries(code: String, since: String? = nil) async throws -> [ETFDailyPoint] {
        var query = [
            URLQueryItem(name: "select", value: "code,trade_date,close_price,total_share"),
            URLQueryItem(name: "code", value: "eq.\(code)"),
            URLQueryItem(name: "order", value: "trade_date.asc"),
        ]
        if let since, !since.isEmpty {
            query.append(URLQueryItem(name: "trade_date", value: "gte.\(since)"))
        }
        return try await fetchAllPages(path: "/rest/v1/etf_daily_series", baseQuery: query)
    }

    public func fetchIndustryDailyTrends(industry: String? = nil, since: String? = nil) async throws -> [IndustryDailyPoint] {
        var query = [
            URLQueryItem(name: "select", value: "industry,trade_date,total_share,num_etfs,daily_members"),
            URLQueryItem(name: "order", value: "trade_date.asc"),
        ]
        if let industry, !industry.isEmpty {
            query.append(URLQueryItem(name: "industry", value: "eq.\(industry)"))
        }
        if let since, !since.isEmpty {
            query.append(URLQueryItem(name: "trade_date", value: "gte.\(since)"))
        }
        return try await fetchAllPages(path: "/rest/v1/industry_daily_trends", baseQuery: query)
    }

    public func fetchIndustryHolderPeriods(industry: String? = nil) async throws -> [IndustryHolderPeriod] {
        var query = [
            URLQueryItem(name: "select", value: "industry,report_date,nt_amount,report_share,nt_ratio,num_etfs"),
            URLQueryItem(name: "order", value: "report_date.asc"),
        ]
        if let industry, !industry.isEmpty {
            query.append(URLQueryItem(name: "industry", value: "eq.\(industry)"))
        }
        return try await fetchAllPages(path: "/rest/v1/v_industry_holder_periods", baseQuery: query)
    }

    public func fetchCollectorRuns(limit: Int = 50) async throws -> [CollectorRun] {
        let query = [
            URLQueryItem(name: "select", value: "id,run_at,run_at_cn,mode,status,trade_date,is_new_trading_day,num_nt_etfs,num_industries,report_rescan,duration_sec,warnings_json,errors_json"),
            URLQueryItem(name: "order", value: "run_at.desc,id.desc"),
            URLQueryItem(name: "limit", value: "\(limit)"),
        ]
        let (rows, _): ([CollectorRun], Int) = try await request(
            path: "/rest/v1/collector_runs",
            method: "GET",
            queryItems: query
        )
        return rows
    }

    // MARK: - Private Request Helpers

    private func fetchAllPages<T: Decodable>(
        path: String,
        baseQuery: [URLQueryItem],
        pageSize: Int = 1000
    ) async throws -> [T] {
        var all: [T] = []
        var offset = 0
        while true {
            var q = baseQuery
            q.append(URLQueryItem(name: "limit", value: "\(pageSize)"))
            q.append(URLQueryItem(name: "offset", value: "\(offset)"))
            let (batch, _): ([T], Int) = try await request(path: path, method: "GET", queryItems: q)
            all.append(contentsOf: batch)
            if batch.count < pageSize {
                break
            }
            offset += pageSize
        }
        return all
    }

    private func request<T: Decodable>(
        path: String,
        method: String,
        queryItems: [URLQueryItem] = [],
        body: Data? = nil
    ) async throws -> (T, Int) {
        let config = configProvider()
        guard config.isConfigured, let baseURL = config.baseURL else {
            throw SupabaseClientError.notConfigured
        }

        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !queryItems.isEmpty {
            components?.queryItems = queryItems
        }
        guard let url = components?.url else {
            throw SupabaseClientError.invalidURL
        }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(config.anonKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let start = Date()
        let (data, response) = try await session.data(for: req)
        let latencyMs = max(1, Int(Date().timeIntervalSince(start) * 1000.0))

        guard let http = response as? HTTPURLResponse else {
            throw SupabaseClientError.emptyResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = String(data: data.prefix(240), encoding: .utf8) ?? ""
            throw SupabaseClientError.httpError(statusCode: http.statusCode, message: msg)
        }

        let decoded = try decoder.decode(T.self, from: data)
        return (decoded, latencyMs)
    }
}
