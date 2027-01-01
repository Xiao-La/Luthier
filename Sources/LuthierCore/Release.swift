import Foundation

/// The newest version of Luthier, as GitHub knows it.
public enum Release {
    public static let list = URL(string: "https://api.github.com/repos/Xiao-La/Luthier/releases/latest")!
    public static let page = URL(string: "https://github.com/Xiao-La/Luthier/releases/latest")!

    /// "0.5" out of GitHub's answer.
    public static func version(in answer: Data) -> String? {
        struct Answer: Decodable { var tag_name: String }
        guard let tag = try? JSONDecoder().decode(Answer.self, from: answer).tag_name else { return nil }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return parts(version) == nil ? nil : version
    }

    public static func isNewer(_ version: String, than other: String) -> Bool {
        guard let a = parts(version), let b = parts(other) else { return false }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    private static func parts(_ version: String) -> [Int]? {
        let all = version.split(separator: ".", omittingEmptySubsequences: false), numbers = all.compactMap { $0.allSatisfy { "0"..."9" ~= $0 } ? Int($0) : nil }
        return numbers.count == all.count ? numbers : nil
    }
}
