import Foundation
import ImageIO
import UIKit

struct OnlineCoverMatch: Sendable {
    let sourceName: String
    let matchedTitle: String
    let imageData: Data
}

struct OnlineCoverCandidate: Identifiable, Hashable, Sendable {
    let id: String
    let sourceName: String
    let title: String
    let subtitle: String?
    let thumbnailURL: String
    let fullImageURL: String
    let voteCount: Int
    let relevanceScore: Double
}

/// Clean-room online visual novel cover resolver.
/// Queries VNDB Kana API v2 and Bangumi v0 concurrently, ranks candidates by
/// title boundary accuracy + community vote popularity (preventing obscure low-vote
/// fuzzy hits like "a(t)rium" from beating "ATRI -My Dear Moments-"), and saves
/// covers exclusively into AriaS's sandboxed Application Support directory.
enum CoverMetadataService {
    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 20
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }()

    // [Muse 2026-12-11] UA 版本号取自 App 的 CFBundleShortVersionString（唯一来源 ios/project.yml）。
    private static var appVersionString: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.3.4"
    }

    private static let jsonDecoder = JSONDecoder()
    private static let cleanupRegexes: [NSRegularExpression] = [
        #"\[[^\]]*\]"#,
        #"【[^】]*】"#,
        #"\([^)]*\)"#,
        #"（[^）]*）"#,
        #"(?i)\b(v\d+(\.\d+)*|ver\.?\s*\d+(\.\d+)*|krkr2?|krkrz|chs|cht|jp|cn|eng|steam|gog|dlc|patch|full|repack|ar|ons|pc|hd)\b"#,
        #"(官方中文版|官方中文|官中版|官中|全CG版|全cg版|CG版|cg版|全回想版|全语音版|完整汉化版|精翻汉化版|机翻汉化版|硬盘版|硬碟版|免安装版|免安装|汉化版|汉化|简体中文版|繁体中文版|简体中文|繁体中文|中文版|完整版|重制版|典藏版|移植版|手机版|破解版|整合版|全CG|全cg|全回想|步兵|无修|生肉|熟肉)"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    static func sanitizeSearchQuery(_ rawTitle: String) -> String {
        var s = rawTitle
        for regex in cleanupRegexes {
            let range = NSRange(s.startIndex..<s.endIndex, in: s)
            s = regex.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: " ")
        }
        s = s.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: "-", with: " ")
        let collapsed = s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return collapsed.isEmpty ? rawTitle.trimmingCharacters(in: .whitespacesAndNewlines) : collapsed
    }

    /// Concurrently queries VNDB and Bangumi and returns ranked cover candidates
    /// suitable both for silent auto-matching (first item) and manual visual picking.
    static func searchCandidates(for rawTitle: String, limit: Int = 12) async -> [OnlineCoverCandidate] {
        let query = sanitizeSearchQuery(rawTitle)
        guard query.count >= 2 else { return [] }

        async let vndbTask = fetchVNDBCandidates(query: query)
        async let bgmTask = fetchBangumiCandidates(query: query)
        let (vndbItems, bgmItems) = await (vndbTask, bgmTask)

        var merged = vndbItems + bgmItems
        merged.sort { lhs, rhs in
            if abs(lhs.relevanceScore - rhs.relevanceScore) > 0.01 {
                return lhs.relevanceScore > rhs.relevanceScore
            }
            return lhs.voteCount > rhs.voteCount
        }

        var seenURLs = Set<String>()
        var unique: [OnlineCoverCandidate] = []
        unique.reserveCapacity(min(limit, merged.count))
        for item in merged {
            if seenURLs.insert(item.fullImageURL).inserted {
                unique.append(item)
                if unique.count >= limit { break }
            }
        }
        return unique
    }

    static func fetchBestCover(for rawTitle: String) async -> OnlineCoverMatch? {
        let candidates = await searchCandidates(for: rawTitle, limit: 8)
        for candidate in candidates {
            if let match = await downloadCover(for: candidate) {
                return match
            }
        }
        return nil
    }

    static func downloadCover(for candidate: OnlineCoverCandidate) async -> OnlineCoverMatch? {
        let urls = candidate.fullImageURL == candidate.thumbnailURL
            ? [candidate.fullImageURL]
            : [candidate.fullImageURL, candidate.thumbnailURL]
        for rawURL in urls {
            if let jpeg = await downloadCoverImage(urlString: rawURL) {
                return OnlineCoverMatch(
                    sourceName: candidate.sourceName,
                    matchedTitle: candidate.title,
                    imageData: jpeg
                )
            }
        }
        return nil
    }

    /// Downscales and normalizes any downloaded or photo-picked image into a crisp JPEG
    /// (max 1200px edge) via ImageIO thumbnailing so multi-megapixel photos never decode full-size bitmaps.
    static func normalizeCoverJPEG(from rawData: Data, maxDimension: CGFloat = 1200) -> Data? {
        let srcOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        if let src = CGImageSourceCreateWithData(rawData as CFData, srcOpts as CFDictionary) {
            let thumbOpts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(maxDimension),
            ]
            if let cgThumb = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) {
                return UIImage(cgImage: cgThumb).jpegData(compressionQuality: 0.88)
            }
        }
        guard let image = UIImage(data: rawData),
              image.size.width > 0, image.size.height > 0 else { return nil }
        return image.jpegData(compressionQuality: 0.88)
    }

    // MARK: - Relevance & Popularity Ranking

    private static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
                || (0x3040...0x30FF).contains(scalar.value)
                || (0x3400...0x4DBF).contains(scalar.value)
        }
    }

    private static func normalizeForMatch(_ raw: String) -> String {
        let folded = raw.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
        var out = ""
        out.reserveCapacity(folded.count)
        var prevSpace = true
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar)
                || (0x4E00...0x9FFF).contains(scalar.value)
                || (0x3040...0x30FF).contains(scalar.value) {
                out.unicodeScalars.append(scalar)
                prevSpace = false
            } else if !prevSpace {
                out.append(" ")
                prevSpace = true
            }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    private static func titleMatchScore(queryNorm: String, candidateTitles: [String], queryHasCJK: Bool) -> Double {
        guard !queryNorm.isEmpty else { return 0 }
        let queryTokens = queryNorm.split(separator: " ").map(String.init)
        var best: Double = 0

        for rawTitle in candidateTitles where !rawTitle.isEmpty {
            let norm = normalizeForMatch(rawTitle)
            guard !norm.isEmpty else { continue }
            var s: Double = 0
            if norm == queryNorm {
                s = 120
            } else if !queryHasCJK {
                let tokens = norm.split(separator: " ").map(String.init)
                if !queryTokens.isEmpty && tokens.count >= queryTokens.count && Array(tokens.prefix(queryTokens.count)) == queryTokens {
                    // Whole-word prefix match: "atri" matches "atri my dear moments", NOT "a t rium" or "atrix"
                    s = 98
                } else if !queryTokens.isEmpty && containsTokenSequence(tokens, queryTokens) {
                    s = 82
                } else if norm.hasPrefix(queryNorm) {
                    s = 56
                } else if norm.contains(queryNorm) {
                    s = 32
                }
            } else {
                let compactQ = queryNorm.replacingOccurrences(of: " ", with: "")
                let compactT = norm.replacingOccurrences(of: " ", with: "")
                if compactT == compactQ {
                    s = 120
                } else if compactT.hasPrefix(compactQ) {
                    s = 94
                } else if compactT.contains(compactQ) {
                    s = 74
                }
            }
            if s > best { best = s }
        }
        return best
    }

    private static func containsTokenSequence(_ haystack: [String], _ needle: [String]) -> Bool {
        guard !needle.isEmpty, haystack.count >= needle.count else { return false }
        for start in 0...(haystack.count - needle.count) {
            if Array(haystack[start..<(start + needle.count)]) == needle {
                return true
            }
        }
        return false
    }

    private static func computeRelevanceScore(
        query: String,
        titles: [String],
        source: String,
        voteCount: Int,
        sourceRank: Int,
        isChineseTitleHit: Bool
    ) -> Double {
        let queryHasCJK = containsCJK(query)
        let queryNorm = normalizeForMatch(query)
        var score = titleMatchScore(queryNorm: queryNorm, candidateTitles: titles, queryHasCJK: queryHasCJK)

        // Popularity tie-breaker & anti-obscure-hit boost (3776 votes -> +55, 4 votes -> +11, 1 vote -> +4.8)
        if voteCount > 0 {
            score += min(55.0, log10(Double(voteCount) + 1.0) * 16.0)
        } else if source == "Bangumi" {
            // Bangumi search API does not always return votes; give modest baseline so exact Bangumi matches stay competitive
            score += 18.0
        }

        // Preserve mild original engine ranking order when scores are close
        score += max(0.0, Double(8 - sourceRank)) * 1.4

        // CJK titles often resolve best on Bangumi Chinese aliases; non-CJK VN titles excel on VNDB
        if queryHasCJK && source == "Bangumi" && isChineseTitleHit {
            score += 14.0
        } else if !queryHasCJK && source == "VNDB" && voteCount >= 50 {
            score += 8.0
        }

        return score
    }

    // MARK: - Bangumi v0 Game Search

    private struct BangumiSearchResponse: Decodable {
        struct Item: Decodable {
            struct Images: Decodable {
                let large: String?
                let common: String?
                let medium: String?
            }
            struct Rating: Decodable {
                let total: Int?
            }
            let id: Int?
            let name: String?
            let name_cn: String?
            let image: String?
            let images: Images?
            let rating: Rating?
        }
        let data: [Item]?
    }

    private static func fetchBangumiCandidates(query: String) async -> [OnlineCoverCandidate] {
        guard let url = URL(string: "https://api.bgm.tv/v0/search/subjects?limit=8") else { return [] }
        let payload: [String: Any] = [
            "keyword": query,
            "sort": "match",
            "filter": ["type": [4]], // 4 = Game / Visual Novel
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return [] }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("AriaS/\(appVersionString) (https://github.com/AsahiYi/AriaS)", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let decoded = try? jsonDecoder.decode(BangumiSearchResponse.self, from: data),
              let items = decoded.data,
              !items.isEmpty else {
            return []
        }

        var out: [OnlineCoverCandidate] = []
        for (idx, item) in items.enumerated() {
            let fullURL = normalizeImageURL(
                [item.images?.large, item.images?.common, item.image, item.images?.medium]
                    .compactMap { $0 }
                    .first { !$0.isEmpty }
            )
            let thumbURL = normalizeImageURL(
                [item.images?.common, item.images?.medium, item.images?.large, item.image]
                    .compactMap { $0 }
                    .first { !$0.isEmpty }
            ) ?? fullURL
            guard let fullURL, let thumbURL else { continue }

            let cn = item.name_cn?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let orig = item.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let display = !cn.isEmpty ? cn : (!orig.isEmpty ? orig : query)
            let sub = (!cn.isEmpty && !orig.isEmpty && cn != orig) ? orig : nil
            let votes = item.rating?.total ?? 0
            let score = computeRelevanceScore(
                query: query,
                titles: [cn, orig],
                source: "Bangumi",
                voteCount: votes,
                sourceRank: idx,
                isChineseTitleHit: !cn.isEmpty
            )
            out.append(OnlineCoverCandidate(
                id: "bgm-\(item.id ?? idx)-\(idx)",
                sourceName: "Bangumi",
                title: display,
                subtitle: sub,
                thumbnailURL: thumbURL,
                fullImageURL: fullURL,
                voteCount: votes,
                relevanceScore: score
            ))
        }
        return out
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
            struct AltTitleEntry: Decodable {
                let lang: String?
                let title: String?
                let latin: String?
            }
            let id: String?
            let title: String?
            let alttitle: String?
            let titles: [AltTitleEntry]?
            let image: CoverImage?
            let votecount: Int?
        }
        let results: [Item]?
    }

    private static func fetchVNDBCandidates(query: String) async -> [OnlineCoverCandidate] {
        guard let url = URL(string: "https://api.vndb.org/kana/vn") else { return [] }
        let payload: [String: Any] = [
            "filters": ["search", "=", query],
            "fields": "id,title,alttitle,titles.lang,titles.title,titles.latin,image.url,image.thumbnail,image.sexual,image.violence,votecount",
            "sort": "searchrank",
            "results": 8,
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return [] }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("AriaS/\(appVersionString)", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let decoded = try? jsonDecoder.decode(VNDBSearchResponse.self, from: data),
              let results = decoded.results,
              !results.isEmpty else {
            return []
        }

        var out: [OnlineCoverCandidate] = []
        for (idx, item) in results.enumerated() {
            let fullURL = normalizeImageURL(
                [item.image?.url, item.image?.thumbnail]
                    .compactMap { $0 }
                    .first { !$0.isEmpty }
            )
            let thumbURL = normalizeImageURL(
                [item.image?.thumbnail, item.image?.url]
                    .compactMap { $0 }
                    .first { !$0.isEmpty }
            ) ?? fullURL
            guard let fullURL, let thumbURL else { continue }

            var allTitles: [String] = []
            if let t = item.title, !t.isEmpty { allTitles.append(t) }
            if let a = item.alttitle, !a.isEmpty { allTitles.append(a) }
            if let extras = item.titles {
                for entry in extras {
                    if let t = entry.title, !t.isEmpty { allTitles.append(t) }
                    if let l = entry.latin, !l.isEmpty { allTitles.append(l) }
                }
            }

            let zhTitle = item.titles?.first(where: {
                let l = $0.lang ?? ""
                return l == "zh-Hans" || l == "zh-Hant" || l == "zh"
            })?.title
            let primary = [zhTitle, item.alttitle, item.title]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty } ?? query
            let secondary = [item.title, item.alttitle]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty && $0 != primary }
            let votes = item.votecount ?? 0

            let score = computeRelevanceScore(
                query: query,
                titles: allTitles,
                source: "VNDB",
                voteCount: votes,
                sourceRank: idx,
                isChineseTitleHit: zhTitle != nil
            )
            out.append(OnlineCoverCandidate(
                id: "vndb-\(item.id ?? "\(idx)")-\(idx)",
                sourceName: "VNDB",
                title: primary,
                subtitle: secondary,
                thumbnailURL: thumbURL,
                fullImageURL: fullURL,
                voteCount: votes,
                relevanceScore: score
            ))
        }
        return out
    }

    private static func normalizeImageURL(_ raw: String?) -> String? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
            return nil
        }
        if s.hasPrefix("http://") {
            s = "https://" + String(s.dropFirst("http://".count))
        }
        return URL(string: s) != nil ? s : nil
    }

    private static func downloadCoverImage(urlString: String) async -> Data? {
        guard let normalized = normalizeImageURL(urlString),
              let url = URL(string: normalized) else { return nil }

        var req = URLRequest(url: url)
        req.setValue("AriaS/\(appVersionString)", forHTTPHeaderField: "User-Agent")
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
