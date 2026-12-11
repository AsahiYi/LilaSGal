import Foundation
import UIKit

struct OnlineCoverMatch: Sendable {
    let sourceName: String
    let matchedTitle: String
    let imageData: Data
}

/// Clean-room online visual novel cover resolver.
/// Queries Bangumi v0 (game subjects, strong Chinese alias support such as "天使纷扰")
/// first and falls back to VNDB Kana API v2, saving covers exclusively into
/// LilaSGal's sandboxed Application Support directory (never polluting game folders).
enum CoverMetadataService {
    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 20
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }()

    // [Muse 2026-12-11] 新增：UA 版本号取自 App 的 CFBundleShortVersionString（唯一来源 ios/project.yml），
    // 不再写死 "0.2.2"；原因：QK-REVIEW 服务层“UA 版本写死”（低）+ M6 版本号单一来源。Bundle 读不到时
    // 回落 "0.2.2"，UA 格式本身不变（Bangumi 带官网后缀，VNDB/图片下载用短格式）。
    private static var appVersionString: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.2.2"
    }

    static func sanitizeSearchQuery(_ rawTitle: String) -> String {
        var s = rawTitle
        // Remove common bracketed release tags and Chinese repack suffixes
        let patterns = [
            #"\[[^\]]*\]"#,
            #"【[^】]*】"#,
            #"\([^)]*\)"#,
            #"（[^）]*）"#,
            #"(?i)\b(v\d+(\.\d+)*|ver\.?\s*\d+(\.\d+)*|krkr2?|krkrz|chs|cht|jp|cn|eng|steam|gog|dlc|patch|full|repack)\b"#,
            #"(全CG版|全cg版|CG版|cg版|全回想版|全语音版|完整汉化版|精翻汉化版|机翻汉化版|硬盘版|免安装版|免安装|汉化版|简体中文版|繁体中文版|简体中文|繁体中文|中文版|完整版|重制版|典藏版|移植版|手机版|破解版|整合版|全CG|全cg|全回想|步兵|无修|生肉|熟肉)"#,
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(s.startIndex..<s.endIndex, in: s)
                s = regex.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: " ")
            }
        }
        s = s.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: "-", with: " ")
        let collapsed = s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return collapsed.isEmpty ? rawTitle.trimmingCharacters(in: .whitespacesAndNewlines) : collapsed
    }

    static func fetchBestCover(for rawTitle: String) async -> OnlineCoverMatch? {
        let query = sanitizeSearchQuery(rawTitle)
        guard query.count >= 2 else { return nil }

        // 1. Primary: VNDB Kana API v2 (dedicated visual novel DB; natively indexes
        //    Japanese, Romaji, English, and Chinese aliases such as "天使纷扰")
        if let vndbMatch = await searchVNDB(query: query) {
            return vndbMatch
        }

        // 2. Fallback: Bangumi v0 game search (useful for Chinese indie / Doujin titles not on VNDB)
        if let bgmMatch = await searchBangumi(query: query) {
            return bgmMatch
        }

        return nil
    }

    /// Downscales and normalizes any downloaded or photo-picked image into a crisp JPEG
    /// (max 1200px edge) to keep memory and disk footprint tiny.
    static func normalizeCoverJPEG(from rawData: Data, maxDimension: CGFloat = 1200) -> Data? {
        guard let image = UIImage(data: rawData) else { return nil }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }

        let longest = max(size.width, size.height)
        if longest <= maxDimension {
            return image.jpegData(compressionQuality: 0.88)
        }

        let ratio = maxDimension / longest
        let targetSize = CGSize(width: round(size.width * ratio), height: round(size.height * ratio))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        return resized.jpegData(compressionQuality: 0.88)
    }

    // MARK: - Bangumi v0 Game Search

    private struct BangumiSearchResponse: Decodable {
        struct Item: Decodable {
            struct Images: Decodable {
                let large: String?
                let common: String?
                let medium: String?
            }
            let name: String?
            let name_cn: String?
            let image: String?
            let images: Images?
        }
        let data: [Item]?
    }

    private static func searchBangumi(query: String) async -> OnlineCoverMatch? {
        guard let url = URL(string: "https://api.bgm.tv/v0/search/subjects?limit=5") else { return nil }
        let payload: [String: Any] = [
            "keyword": query,
            "sort": "match",
            "filter": ["type": [4]], // 4 = Game / Visual Novel
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return nil }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("LilaSGal/\(appVersionString) (https://github.com/AsahiYi/LilaSGal)", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(BangumiSearchResponse.self, from: data),
              let items = decoded.data,
              !items.isEmpty else {
            return nil
        }

        for item in items {
            let candidates = [item.images?.large, item.images?.common, item.image, item.images?.medium]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
            for rawURL in candidates {
                if let jpeg = await downloadCoverImage(urlString: rawURL) {
                    let display = (item.name_cn?.isEmpty == false ? item.name_cn : item.name) ?? query
                    return OnlineCoverMatch(sourceName: "Bangumi", matchedTitle: display, imageData: jpeg)
                }
            }
        }
        return nil
    }

    // MARK: - VNDB Kana API v2

    private struct VNDBSearchResponse: Decodable {
        struct Item: Decodable {
            struct CoverImage: Decodable {
                let url: String?
                let thumbnail: String?
                let sexual: Double?
                let violence: Double?
            }
            let title: String?
            let alttitle: String?
            let image: CoverImage?
        }
        let results: [Item]?
    }

    private static func searchVNDB(query: String) async -> OnlineCoverMatch? {
        guard let url = URL(string: "https://api.vndb.org/kana/vn") else { return nil }
        let payload: [String: Any] = [
            "filters": ["search", "=", query],
            "fields": "id,title,alttitle,image.url,image.thumbnail,image.sexual,image.violence,votecount",
            "sort": "searchrank",
            "results": 5,
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return nil }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("LilaSGal/\(appVersionString)", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(VNDBSearchResponse.self, from: data),
              let results = decoded.results,
              !results.isEmpty else {
            return nil
        }

        for item in results {
            let candidates = [item.image?.url, item.image?.thumbnail]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
            for rawURL in candidates {
                if let jpeg = await downloadCoverImage(urlString: rawURL) {
                    let display = (item.alttitle?.isEmpty == false ? item.alttitle : item.title) ?? query
                    return OnlineCoverMatch(sourceName: "VNDB", matchedTitle: display, imageData: jpeg)
                }
            }
        }
        return nil
    }

    private static func downloadCoverImage(urlString: String) async -> Data? {
        var normalized = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.hasPrefix("http://") {
            normalized = "https://" + String(normalized.dropFirst("http://".count))
        }
        guard let url = URL(string: normalized) else { return nil }

        var req = URLRequest(url: url)
        req.setValue("LilaSGal/\(appVersionString)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              data.count >= 512,
              data.count <= 15 * 1024 * 1024 else {
            return nil
        }
        return normalizeCoverJPEG(from: data)
    }
}
