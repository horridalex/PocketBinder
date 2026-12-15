import Foundation
import Security

/// GitHub 토큰을 키체인에 보관합니다.
enum Keychain {
    private static let service = "app.pocketbinder.sync"
    private static let account = "github-token"

    static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func save(_ token: String) -> Bool {
        delete()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            kSecValueData as String: Data(token.utf8),
        ]
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// 비공개 GitHub Gist 하나에 미션 기록 파일을 두고 읽고 씁니다.
struct GistClient {
    static let fileName = "pocketbinder-missions.json"

    let token: String

    enum Failure: LocalizedError {
        case unauthorized
        case notFound
        case rateLimited
        case http(Int, String)
        case offline(String)
        case invalid(String)

        var errorDescription: String? {
            switch self {
            case .unauthorized: return "토큰이 올바르지 않거나 만료되었습니다. 동기화 설정에서 토큰을 다시 넣어 주세요."
            case .notFound: return "동기화용 Gist를 찾지 못했습니다. 동기화 설정에서 다시 연결해 주세요."
            case .rateLimited: return "GitHub 요청 한도에 걸렸습니다. 잠시 뒤 자동으로 다시 시도합니다."
            case .http(let code, let message): return "GitHub 오류 \(code): \(message)"
            case .offline(let message): return "인터넷에 연결할 수 없습니다. (\(message))"
            case .invalid(let message): return message
            }
        }

        var isOffline: Bool {
            if case .offline = self { return true }
            return false
        }
    }

    /// 받아 온 Gist 내용. `notModified`면 지난번과 같습니다.
    enum Fetch {
        case notModified
        case content(String?, etag: String?)
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }()

    private func request(_ path: String, method: String = "GET", body: Any? = nil, etag: String? = nil) throws -> URLRequest {
        guard let url = URL(string: "https://api.github.com" + path) else { throw Failure.invalid("잘못된 주소") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await Self.session.data(for: request)
        } catch {
            throw Failure.offline((error as NSError).localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw Failure.invalid("GitHub 응답을 읽지 못했습니다.") }
        switch http.statusCode {
        case 200 ..< 300, 304: return (data, http)
        case 401: throw Failure.unauthorized
        case 403, 429:
            if http.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0" || http.statusCode == 429 { throw Failure.rateLimited }
            throw Failure.http(http.statusCode, Self.message(data) ?? "권한이 없습니다. 토큰에 Gist 권한이 있는지 확인하세요.")
        case 404: throw Failure.notFound
        default: throw Failure.http(http.statusCode, Self.message(data) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode))
        }
    }

    private static func message(_ data: Data) -> String? {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
    }

    private static func fileContent(_ data: Data) async throws -> String? {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = root["files"] as? [String: Any],
              let file = files[fileName] as? [String: Any]
        else { return nil }
        if file["truncated"] as? Bool == true, let raw = file["raw_url"] as? String, let url = URL(string: raw) {
            let (data, _) = try await session.data(from: url)
            return String(data: data, encoding: .utf8)
        }
        return file["content"] as? String
    }

    /// 토큰 주인의 Gist 중 동기화 파일이 든 것을 찾고, 없으면 새로 만듭니다. Gist id를 돌려줍니다.
    func findOrCreate(initial: String) async throws -> String {
        for page in 1 ... 10 {
            let (data, _) = try await send(try request("/gists?per_page=100&page=\(page)"))
            guard let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { break }
            if let gist = list.first(where: { ($0["files"] as? [String: Any])?[Self.fileName] != nil }),
               let id = gist["id"] as? String {
                return id
            }
            if list.count < 100 { break }
        }
        let body: [String: Any] = [
            "description": "PocketBinder mission sync",
            "public": false,
            "files": [Self.fileName: ["content": initial]],
        ]
        let (data, _) = try await send(try request("/gists", method: "POST", body: body))
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], let id = root["id"] as? String else {
            throw Failure.invalid("Gist를 만들지 못했습니다.")
        }
        return id
    }

    func fetch(_ id: String, etag: String?) async throws -> Fetch {
        let (data, response) = try await send(try request("/gists/\(id)", etag: etag))
        if response.statusCode == 304 { return .notModified }
        return .content(try await Self.fileContent(data), etag: response.value(forHTTPHeaderField: "ETag"))
    }

    func write(_ id: String, content: String) async throws {
        let body: [String: Any] = ["files": [Self.fileName: ["content": content]]]
        _ = try await send(try request("/gists/\(id)", method: "PATCH", body: body))
    }
}
