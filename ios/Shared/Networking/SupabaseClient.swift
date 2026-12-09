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
    private var session: URLSession
    private let isInjectedSession: Bool
    private let configProvider: @Sendable () -> SupabaseConfig
    private let retryDelaysMs: [UInt64]
    private let decoder: JSONDecoder

    public init(
        session: URLSession? = nil,
        configProvider: @escaping @Sendable () -> SupabaseConfig = { SupabaseConfig.current() },
        retryDelaysMs: [UInt64] = [300, 800]
    ) {
        if let session {
            self.session = session
            self.isInjectedSession = true
        } else {
            self.session = Self.makeSession()
            self.isInjectedSession = false
        }
        self.configProvider = configProvider
        self.retryDelaysMs = retryDelaysMs
        self.decoder = JSONDecoder()
    }

    public func resetConnectionPool() {
        guard !isInjectedSession else { return }
        session.finishTasksAndInvalidate()
        session = Self.makeSession()
    }

    public static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
    }

    private static func makeSession() -> URLSession {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 35
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.waitsForConnectivity = true
        cfg.httpShouldUsePipelining = false
        return URLSession(configuration: cfg)
    }

    private static func isRetryableURLError(_ code: URLError.Code) -> Bool {
        switch code {
        case .networkConnectionLost,
             .timedOut,
             .cannotFindHost,
             .cannotConnectToHost,
             .dnsLookupFailed,
             .notConnectedToInternet,
             .secureConnectionFailed,
             .badServerResponse,
             .internationalRoamingOff,
             .callIsActive,
             .dataNotAllowed:
            return true
        default:
            return false
        }
    }

    private static func isRetryableStatusCode(_ statusCode: Int) -> Bool {
        switch statusCode {
        case 408, 429, 500, 502, 503, 504:
            return true
        default:
            return false
        }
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

    public func fetchCollectorRuns(limit: Int = 20, beforeId: Int? = nil) async throws -> [CollectorRun] {
        var query = [
            URLQueryItem(name: "select", value: "id,run_at,run_at_cn,mode,task_type,trigger_source,attempt_count,max_attempts,created_at,started_at,finished_at,status,trade_date,is_new_trading_day,num_nt_etfs,num_industries,report_rescan,duration_sec,warnings_json,errors_json,stats_json"),
            URLQueryItem(name: "order", value: "id.desc"),
            URLQueryItem(name: "limit", value: "\(limit)"),
        ]
        if let beforeId {
            query.append(URLQueryItem(name: "id", value: "lt.\(beforeId)"))
        }
        let (rows, _): ([CollectorRun], Int) = try await request(
            path: "/rest/v1/collector_runs",
            method: "GET",
            queryItems: query
        )
        return rows
    }

    // MARK: - v5 ETF Market (ETF 市场)

    public func fetchMarketSnapshot() async throws -> (snapshot: MarketSnapshot, latencyMs: Int) {
        try await request(
            path: "/rest/v1/rpc/get_market_snapshot",
            method: "POST",
            body: Data("{}".utf8)
        )
    }

    public func fetchMarketIndustryDailyTrends(industry: String? = nil, since: String? = nil) async throws -> [IndustryDailyPoint] {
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
        return try await fetchAllPages(path: "/rest/v1/market_industry_daily_trends", baseQuery: query)
    }

    public func fetchExcludedMarketETFs() async throws -> [MarketETFItem] {
        let query = [
            URLQueryItem(name: "select", value: "code,name,exchange,industry,auto_industry,industry_override,index_name,close,total_share,market_value,is_active,is_excluded,earliest_trade_date,backfill_start_date,sync_status,sync_error"),
            URLQueryItem(name: "is_excluded", value: "eq.true"),
            URLQueryItem(name: "order", value: "updated_at.desc"),
        ]
        return try await fetchAllPages(path: "/rest/v1/market_etfs", baseQuery: query)
    }

    public func verifyMarketAdminToken(_ token: String) async throws -> Bool {
        let resp: MarketMutationResponse = try await callMarketAdminFunction(
            token: token,
            payload: ["action": "verify_token"]
        )
        return resp.ok == true
    }

    public func upsertMarketIndustry(
        token: String,
        oldIndustry: String? = nil,
        industry: String,
        displayOrder: Int? = nil
    ) async throws -> MarketMutationResponse {
        var payload: [String: Any] = [
            "action": "upsert_industry",
            "industry": industry,
        ]
        if let oldIndustry, !oldIndustry.isEmpty {
            payload["old_industry"] = oldIndustry
        }
        if let displayOrder {
            payload["display_order"] = displayOrder
        }
        return try await callMarketAdminFunction(token: token, payload: payload)
    }

    public func deleteMarketIndustry(
        token: String,
        industry: String,
        migrateTo: String? = nil
    ) async throws -> MarketMutationResponse {
        var payload: [String: Any] = [
            "action": "delete_industry",
            "industry": industry,
        ]
        if let migrateTo, !migrateTo.isEmpty {
            payload["migrate_to"] = migrateTo
        }
        return try await callMarketAdminFunction(token: token, payload: payload)
    }

    public func reorderMarketIndustries(token: String, orderedIndustries: [String]) async throws -> MarketMutationResponse {
        try await callMarketAdminFunction(
            token: token,
            payload: [
                "action": "reorder_industries",
                "ordered_industries": orderedIndustries,
            ]
        )
    }

    public func overrideMarketETFIndustry(
        token: String,
        code: String,
        industry: String?,
        resetToAuto: Bool = false
    ) async throws -> MarketMutationResponse {
        var payload: [String: Any] = [
            "action": "override_etf_industry",
            "code": code,
            "reset_to_auto": resetToAuto,
        ]
        if let industry, !industry.isEmpty {
            payload["industry"] = industry
        }
        return try await callMarketAdminFunction(token: token, payload: payload)
    }

    public func setMarketETFExcluded(
        token: String,
        code: String,
        excluded: Bool
    ) async throws -> MarketMutationResponse {
        try await callMarketAdminFunction(
            token: token,
            payload: [
                "action": "set_etf_excluded",
                "code": code,
                "excluded": excluded,
            ]
        )
    }

    public func enqueueMarketBackfill(
        token: String,
        scope: String,
        code: String? = nil,
        industry: String? = nil,
        startDate: String
    ) async throws -> MarketMutationResponse {
        var payload: [String: Any] = [
            "action": "enqueue_backfill",
            "scope": scope,
            "start_date": startDate,
        ]
        if let code, !code.isEmpty {
            payload["code"] = code
        }
        if let industry, !industry.isEmpty {
            payload["industry"] = industry
        }
        return try await callMarketAdminFunction(token: token, payload: payload)
    }

    public func triggerMarketSync(
        token: String,
        mode: String = "daily_sync",
        codes: [String] = [],
        startDate: String? = nil,
        force: Bool = false
    ) async throws -> MarketMutationResponse {
        var payload: [String: Any] = [
            "action": "trigger_sync",
            "mode": mode,
        ]
        if !codes.isEmpty {
            payload["codes"] = codes
        }
        if let startDate, !startDate.isEmpty {
            payload["start"] = startDate
        }
        if force {
            payload["force"] = true
        }
        return try await callMarketAdminFunction(token: token, payload: payload)
    }

    private func callMarketAdminFunction<T: Decodable>(
        token: String,
        payload: [String: Any]
    ) async throws -> T {
        let bodyData = try JSONSerialization.data(withJSONObject: payload)
        let (decoded, _): (T, Int) = try await request(
            path: "/functions/v1/market-admin",
            method: "POST",
            extraHeaders: ["X-Admin-Token": token],
            body: bodyData
        )
        return decoded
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
        extraHeaders: [String: String] = [:],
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
        for (k, v) in extraHeaders {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let maxAttempts = 1 + retryDelaysMs.count
        for attempt in 0..<maxAttempts {
            try Task.checkCancellation()
            let start = Date()
            do {
                let (data, response) = try await session.data(for: req)
                let latencyMs = max(1, Int(Date().timeIntervalSince(start) * 1000.0))

                guard let http = response as? HTTPURLResponse else {
                    throw SupabaseClientError.emptyResponse
                }
                if (200..<300).contains(http.statusCode) {
                    let decoded = try decoder.decode(T.self, from: data)
                    return (decoded, latencyMs)
                }

                let msg = String(data: data.prefix(240), encoding: .utf8) ?? ""
                let httpErr = SupabaseClientError.httpError(statusCode: http.statusCode, message: msg)
                if Self.isRetryableStatusCode(http.statusCode), attempt < maxAttempts - 1 {
                    let delayMs = retryDelaysMs[attempt]
                    if delayMs > 0 {
                        try await Task.sleep(for: .milliseconds(delayMs))
                    }
                    continue
                }
                throw httpErr
            } catch {
                if Self.isCancellation(error) {
                    throw error
                }
                if let urlError = error as? URLError,
                   Self.isRetryableURLError(urlError.code),
                   attempt < maxAttempts - 1 {
                    resetConnectionPool()
                    let delayMs = retryDelaysMs[attempt]
                    if delayMs > 0 {
                        try await Task.sleep(for: .milliseconds(delayMs))
                    }
                    continue
                }
                throw error
            }
        }
        throw SupabaseClientError.emptyResponse
    }
}
