import Compression
import CryptoKit
import Foundation

/// A dictionary between two languages, fetched when someone starts to read in one of them, and offline from then on.
/// From the Lucerna Lexicon (https://github.com/LucernaRead/lexicon, CC BY-SA 4.0), which joins Wiktionary and other free dictionaries.
public struct DictionaryPack: Hashable, Sendable, Identifiable {
    /// "fr-zh-Hans"
    public let id: String
    /// Bytes to download.
    public let size: Int
    let hash: String
    private static let release = "https://github.com/LucernaRead/lexicon/releases/download/v2026.12.07/"
    public var url: URL { URL(string: "\(Self.release)lexicon-\(id).jsonl.gz")! }
    /// Where each part of it comes from, and under which licence.
    public var sources: URL { URL(string: "\(Self.release)lexicon-\(id).LICENSES.txt")! }
    public var from: Language { Language(String(id.prefix(2))) }
    public var to: Language { Language(String(id.dropFirst(3))) }

    /// The one that explains `language` in `reader`'s language. English in Chinese is what the built-in dictionary does better.
    public static func explaining(_ language: Language, in reader: Language) -> DictionaryPack? {
        if language == .english, reader.code == "zh" { return nil }
        return all.first { $0.from.code == language.code && ($0.to == reader || $0.to.code == reader.code && reader.code != "zh") }
    }
    /// Languages that words can be explained in.
    public static let readers: [Language] = Set(all.map(\.to)).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

    public struct Broken: LocalizedError { public var errorDescription: String? { String(localized: "The dictionary arrived damaged. Try again.") } }

    /// Turns the downloaded file into one that words can be looked up in.
    public func convert(_ file: URL, to target: URL) throws {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == hash else { throw Broken() }
        try Self.convert(data, to: target)
    }

    static func convert(_ data: Data, to target: URL) throws {
        let files = FileManager.default, part = target.appendingPathExtension("part")
        // Also what is left when the app was closed half way.
        func clear() { for end in ["", "-journal", "-wal", "-shm"] { try? files.removeItem(at: URL(fileURLWithPath: part.path + end)) } }
        clear()
        defer { clear() }
        do {
            let db = try Database(path: part.path)
            try db.run("PRAGMA journal_mode=OFF"); try db.run("PRAGMA synchronous=OFF")
            try db.run("CREATE TABLE entry(word TEXT NOT NULL, n INTEGER NOT NULL, shown TEXT NOT NULL, phonetic TEXT NOT NULL, senses TEXT NOT NULL, level REAL, PRIMARY KEY(word, n)) WITHOUT ROWID")
            try db.run("CREATE TABLE form(form TEXT, base TEXT, PRIMARY KEY(form, base)) WITHOUT ROWID")
            try db.transaction {
                var n = 0, entries: [[Any?]] = [], forms: [[Any?]] = []
                func flush() throws {
                    try db.runMany("INSERT INTO entry VALUES(?,?,?,?,?,?)", entries); try db.runMany("INSERT OR IGNORE INTO form VALUES(?,?)", forms)
                    entries = []; forms = []
                }
                try Gzip.lines(of: data) { line in
                    guard let e = Headword(line) else { return }
                    let key = e.word.lowercased()
                    n += 1
                    entries.append([key, n, e.word, e.phonetic, e.senses, e.level])
                    for f in e.forms where f.lowercased() != key && !f.contains(" ") { forms.append([f.lowercased(), key]) }
                    if entries.count >= 2000 { try flush() }
                }
                try flush()
                guard n > 0 else { throw Broken() }
            }
        }
        try? files.removeItem(at: target)
        try files.moveItem(at: part, to: target)
    }

    /// One line of the file, with only what helps a reader.
    struct Headword {
        var word = "", phonetic = "", senses = "", level: Double?, forms: [String] = []

        private static let parts = ["NOUN": "n.", "PROPN": "n.", "VERB": "v.", "ADJ": "adj.", "ADV": "adv.", "ADP": "prep.", "CCONJ": "conj.", "SCONJ": "conj.", "PRON": "pron.", "DET": "det.", "INTJ": "int.", "NUM": "num.", "PART": "part.", "AUX": "aux.", "PHRASE": "phr."]
        /// Lists of words that belong together by meaning; as translations many of them are wrong. They only fill gaps.
        private static func isWeak(_ source: String) -> Bool { source.hasPrefix("wn-") || source == "omegawiki" || source == "apertium" }

        init?(_ line: Data) {
            guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let word = o["headword"] as? String, let entries = o["entries"] as? [[String: Any]] else { return nil }
            self.word = word
            forms = o["forms"] as? [String] ?? []
            level = entries.compactMap { ($0["difficulty"] as? [String: Any])?["score"] as? Double }.min()
            phonetic = entries.lazy.compactMap { ($0["pronunciation"] as? [String: Any]).flatMap(Self.sound) }.first ?? ""
            let all = entries.map { e in (e, e["senses"] as? [[String: Any]] ?? []) }
            func source(_ s: [String: Any]) -> String { s["source"] as? String ?? "" }
            let good = all.contains { $0.1.contains { !Self.isWeak(source($0)) && !($0["translations"] as? [String] ?? []).isEmpty } }
            var seen = Set<String>(), rows: [(label: String, words: [String], note: String)] = []
            for (e, senses) in all {
                var label = (e["pos"] as? String).flatMap { Self.parts[$0] } ?? ""
                if label == "n.", let g = e["gender"] as? String, !g.isEmpty { label += " " + g + "." }
                for s in senses where !good || !Self.isWeak(source(s)) {
                    // "to whisper" is there as "whisper" already.
                    let words = (s["translations"] as? [String] ?? []).map(Self.clean).filter { w in !w.isEmpty && w.count <= 60 && seen.insert(w.lowercased().replacing(#/^to /#, with: "")).inserted }
                    var note = Self.clean(s["definition"] as? String ?? "")
                    let repeated = (s["translations"] as? [String] ?? []).contains { note.lowercased().hasPrefix($0.lowercased()) && note.count < $0.count + 12 }
                    if repeated || !seen.insert(note.lowercased()).inserted || (s["translations"] as? [String] ?? []).isEmpty && good && note.count > 160 { note = "" }
                    if words.isEmpty, note.isEmpty || !(s["translations"] as? [String] ?? []).isEmpty { continue }
                    // Translations without an explanation share a line.
                    if note.isEmpty, let i = rows.firstIndex(where: { $0.label == label && $0.note.isEmpty }) { rows[i].words += words } else { rows.append((label, words, note)) }
                }
            }
            guard !rows.isEmpty else { return nil }
            // What can be noted with one tap first.
            rows = rows.filter { !$0.words.isEmpty } + rows.filter { $0.words.isEmpty }
            senses = rows.prefix(24).map { "\($0.label)\t\($0.words.prefix(14).joined(separator: "|"))\t\($0.note)" }.joined(separator: "\n")
        }

        private static func clean(_ s: String) -> String { s.split(whereSeparator: { $0.isWhitespace || $0 == "|" }).joined(separator: " ") }

        /// Several ways of saying a word come in no order, some of them from dialects or other words, so only a plain case is shown.
        private static func sound(_ p: [String: Any]) -> String? {
            let ways = (p["ipa"] ?? p["kana"] ?? p["pinyin"]).flatMap { $0 as? [String] ?? ($0 as? String).map { [$0] } } ?? []
            guard let way = ways.count == 1 ? ways[0] : ways.first(where: { $0.hasPrefix("\\") }) else { return nil }
            let s = way.trimmingCharacters(in: CharacterSet(charactersIn: "[]/\\ "))
            return s.isEmpty || s.hasPrefix("-") || s.hasSuffix("-") ? nil : s
        }
    }

    public static let all: [DictionaryPack] = """
        de-en 10326772 524f6ea306704e873d88a7a04bdbd276d0b00d4879e064921cb1f74c646e4298
        de-es 2169514 de2fa0d59eab88a18826258121cb3df3d28d49f4c10692094819897124a612cc
        de-fr 4806031 b195b96e2e192f01419910e3aafe1bdd9be383220ad77a64ea4e2c389a361c94
        de-it 2134643 facc734a27fa99177bdaecab5d4ab7ad7253c64615c283110d823f23a1715e4a
        de-ja 680923 5c7953bd2a3f0599cf688918057e78bb6b23bcfa51598ddcd15da55bf06d1a75
        de-ko 463380 e20adf411c860448f6398472a8fdd36da0288bfe8238a61ea49040f562f3a1c8
        de-nl 1451550 255cffca78beec36f84f9c2b2798ede6146949118bd5b7bc34c57d515c9b02e0
        de-pt 1287928 4ad461d37f2f8c792d5f73afcc1a422f6af4b2cbb95e3243ce92c4d493a76052
        de-ru 4442435 4009e928407f46d2d9a96c4b7d597561e803496be3a9b1c018de03278fee97d3
        de-zh-Hans 2580428 abbb94db57dab9aff9cbe958bf2de3e74f74c8b891e20763f618afe4e6f39da2
        de-zh-Hant 2566032 1c33958732899994f1e403d0809ec4c4bbb403ccd501731584e9285d48e7d7ed
        en-de 7177586 1d6dee6a23f518636356f322a5e89420477ac1d52872174dc0621c7c1b8387e2
        en-es 5580784 5fd094017f61d9ecc575366de46e715daffa49b3ac9c2b74d54dcb410ef64a3e
        en-fr 6389568 7742705c6e5963c41814216c6e8b5a0f1302d3245c18b4141d4887d4dd3d4f56
        en-it 4204294 d2d2ce3df58238d174518d34292fc9fc142f3c3ec1c1c592d44df6460c14e8e8
        en-ja 6873325 a600d4a0d962f1c18bf53365188a130c334640788e47d1fdedf7fc55d237ee55
        en-ko 1758867 03c31b67f8cff5d062f9c6f26700a2f24ca91bb76953098f6900d0d542ba662a
        en-nl 3148998 90c09bf62f5097913a43a2b79267e35c922220d4018aa8d1d569f8746e31793c
        en-pt 3607524 b91e642a6a24c1116b34e7944f76aeb2d25dfa6651514dca6c9fd0d4050f0234
        en-ru 4419596 a130aee3c863dcce0d182559098a13a250ae4f3d4498bba369327164321aadea
        en-zh-Hans 5098304 24998f66e935591cc57d6bbfb86172acb036ab070b59a8a79f7403fd038e05f4
        en-zh-Hant 5088855 c376dd055b3b91257d9f4838954299a383a218035537300fde09c44d9dab9451
        es-de 1050771 40c34b22a36a4b29ede3116528a8581b2c02e58cf1ab7f217d33c14167392c3b
        es-en 7186801 8c1e5183f1a9adef5586540bd0f80f1ac1582d0496a522df1da106df110aa2ff
        es-fr 1678625 dde18151f5b026e71451db0283665eda7f4efb8fd17f397036a9138004056711
        es-it 818711 9c59afe690a2e825f1169c6eab2df620c04ebe6d37a5777ef63bfe913e9900d3
        es-ja 536728 e4cacef552da79e84bd3d864bacf1c36f6183d1fce5c206385671730ecdba018
        es-ko 427034 8e4850e7599a2deec7b9b49da5278167c4417ef1ea0150ac06aa790bfd2076c0
        es-nl 937025 b7a848ed54b3a56cf2c88304ef410eec8c35ff608a47bf1262d544bb3f31201c
        es-pt 841572 ccd86e928d14384de9d3012ffab907d609f1287abdfe153f5c6606247c7af3b0
        es-ru 791417 8f7e034075de0cd66e2a6056dc5bab0c96b438eaca7039dc39fad1d649915c11
        es-zh-Hans 849726 9984cd8fdd64ad683428b5915543abb963aace57cabdded62143ce41fd60d2f5
        es-zh-Hant 839494 d3be558b7d6e60f6dadb32058a849a7f963c766a295d112f756b2e09e5759e96
        fr-de 2587382 10c90ec83e660787fac471f5c4578c588bb487da83e2f1f7927679e4749e1320
        fr-en 8343928 6198a71aaa76a40ba0fb60872d4464ce6f86684dbf932f5cfdb5c12623c48125
        fr-es 2461047 c881bc86f67fd49858fdfa55cf9b0d6b30e6a76af885b68b5757efae3fd8aa34
        fr-it 2909756 5b6419e5505c3c0b6a3f99f55a82d3172bd89bc2dbb3dbf50b200a6b6ca3f0fe
        fr-ja 1050373 d2c06aacb68432da3f66972714a8d45b128ddc58fdd26df3759546afad3bce8d
        fr-ko 612954 6b9de2fd17bb183b99d67ed2bebb849320a959d08197521432e6c3517cf52990
        fr-nl 2057556 c5e88ce19628215d8ff097e3f1deca2702c65a3d7f24c65c5ae532e3e1621c4e
        fr-pt 1418304 6f954593d8d1a804f5c6a2ab01682e59d50628520d046e645ae590c24a4464bd
        fr-ru 1856644 ba149aeb87febee69f136756473c5511c3ea3940819a3074aa77507c7cb6df57
        fr-zh-Hans 1334169 b57df6e10348611058d7cfe478830c49f6ec6e46ed2944ce1d335709d067215a
        fr-zh-Hant 1319849 b7bcd359ce28f8b376992b8a41604c3a277a58c95e5005ba004ddd5197300c5d
        it-de 887693 de983f67e8633a2b21c6619753d384a591ce138120c35d6e91578ff40a5f24d2
        it-en 6885940 d17ae6ccff743d785eb99d1545c71fc6b9c818891ae4a5dd69ec7df55f5a88f3
        it-es 549766 40fe7c5e6712952a13c2c854ac9e81e1c45c161ca61989079e3e00069e4debdc
        it-fr 2376683 af10336607a38b9e14317c0377d03c1d5232ef2f01a9a844f7734cfefd7d6b39
        it-ja 439845 6a18b338a2b55f00b713497338e75fd4265b78310f4d73768e60c95d678219b6
        it-ko 369659 ce7850afe24cf384ee7a750f8ea842e181aed97bda589999a4c967563d2ad3a0
        it-nl 450584 9dfe2d63acd4b5cf211a7052eac6807f43ca5436ce09c19ce95990c43853a53c
        it-pt 495760 2bdcb85147ee6f85a84d49fff8711d0f693b6520593b7aaa3a993ec575ad9ec2
        it-ru 639928 25bce37b3dadbb50ce43afac47a0015378eaee71ada4847d7236269e98913e5b
        it-zh-Hans 676310 2b76ce12acb2614b62e996140d9b118ce69020255e7c8a7b7c430f171d4c53ae
        it-zh-Hant 662736 98590db04e79278d9e83ba237d012eed348a1a52ef7e404827a31638cbba0694
        ja-de 4379947 6ab4354a5449c51a0ccadac6d5fddbd1d285c90441cfaf2816eb50d643016f8a
        ja-en 13728073 ef1e807703d0ccad9ae2e134d2342b2496d2bd1b5607f3d58cac3244c482cac1
        ja-es 998480 90c0fc4ee52926bda8f0ee017dd8469087cec45c58be8b34adfca635de3a9beb
        ja-fr 5946022 f46118484e75a9b30de9bd13bba4a995866b0ade2820c30aa348c37c1a45a7f2
        ja-it 776605 f62c5734583400e99f352f4ed28ae88b9f75994fb78d4a42985fb99866516ec7
        ja-ko 428587 b50a103a5dc672ff52596bc789dcd56091f522329e69682b1601cc6ac2442574
        ja-nl 2079384 37d560fdbcf55ec25f4a4c54b69af6bb9bf75fc6048bb78a8b06c4d278f19cd2
        ja-pt 346926 8a43219831bd33e7867749ec7a52d4b056edd1c9cc1221229f2ff67c56edf540
        ja-ru 2303305 26787b5bb66e9cd6f0fb63007222a6bb8eef33270804876d9c954ab6af94599b
        ja-zh-Hans 2877448 7153d40e8916b9aa75736a1259d497e0b675ee7fb54b238df18dec3b5aba3394
        ja-zh-Hant 2845168 f8f1f1272490d4671e668b73c8290a5554b847c319c199415fc1371b672009b6
        ko-de 896526 51cb875c05f0475c14c0d9160e48fecbfff62ba861815992d471cf10564a0b1d
        ko-en 5934104 8b8b79f141a5b73d5c8840f021e4d55e4fef7605673a4c8e5a26b1ae23d86540
        ko-es 4780637 f02d9459bd74c1b394a322d71d99999c4c9778bfd8279d441b38e009d50c87e8
        ko-fr 5012157 2aa316a59835755336e8ad450ffaabe83731f5d36b9388d8f3af36544ac59625
        ko-it 892318 d9b9c02ffc7a076fc160b2e08c1d0178161ba616c13f98d8cd877573aa816022
        ko-ja 4552280 a6008e4ad406a6042107e68a3082119f966ff468da1507885d32470f22f98ec9
        ko-nl 866501 02c2825aeea54f014c133df1a2c43da85b5d3a05d67a5412bace9388fc9681ce
        ko-pt 893427 9edc5067d24dedc115706a7d8191a76d979b877408c4b4620001ea205c3c534e
        ko-ru 5369954 c4aa62aa3d19959c0ccbc9b6906ddfcfa9a9cca9eb1d6dfcce184425bc846ad3
        ko-zh-Hans 4576337 f5ede07261a0b17b3a863af02161b0cf160588ae479577f8003477a597c7a166
        ko-zh-Hant 4565741 f2e57a91a67f57bb54a93cdde26bff2eba1521c4f308688b614bd9c5a0105de0
        nl-de 930996 f42f747937465b99ec5cf87a80d7595541f9f08875fb48dc32c0abd0938ae5c8
        nl-en 4317787 1427d5b1b2eb6b90a652925ea942e433950504e39c7b48fecc37f9396a14f226
        nl-es 1160799 7793676fdff4da5a881f4e982400408c35c1274eb49e74dc9a0eb24d9ceacfee
        nl-fr 1406631 586e00a7e0987464b3e1ded5ea31523bd07cb953f8c509310e1711878e19e106
        nl-it 407110 8dd8b4e06ca3534717853afab22ae009de3be29f0fac90294edc6bd9497e0bae
        nl-ja 316774 8a9a6ebf58197c0323af0c5880528ea983caef31891fb8e7421be5c586ab8e7a
        nl-ko 244273 a656e9ca44a6023170e3ffb353d5135010a65581d82beaf352c9f29d94103629
        nl-pt 326840 54197862001760fbc670ac50c8b26bc97992f225a343ea548da3a80a9d160fcc
        nl-ru 519424 b3dc9e3e994ef039cfc1557a64808cdfba46a66c6c68bea952ccdd98827fefa2
        nl-zh-Hans 396712 29a2c43339186ec6279c73d0804a9e64b40f98ad41c30d0ac41e472ba33ab687
        nl-zh-Hant 386359 2bc53d736309075412df9147e2111ff948707e9faa8708734c52bb0033f9e769
        pt-de 672710 bc3bf21ea7115f0a581e7b692597d936fc485b44f662d15055fdc8da50d97092
        pt-en 4376998 6ae3cc1163edda2d2f3ea45af5383cb84924cb8cc2b7927e9f3b9ae0ce25ff44
        pt-es 857538 6034d78af9b2cd9b60c56e57ed1ef827802b8ca71968225addf78ce1c41600ab
        pt-fr 1170854 a1c7077faf42144f4cc07a7363d9dc5f32d65d559f019def72d3cd0346f14892
        pt-it 616901 6f4f68ef48bcb5d73edef790e73ebeca2a0a2b73ad3650b0d992bf04d0f7f52e
        pt-ja 494569 193ee8341bfdce9d82640bdcdbf53e954a4101806dec68722ff419b15e8dab88
        pt-ko 358634 b8b4d7b158800683aca798fe28b3ed853bf2b2b5622fdbd2dd4b5db1fb2623a2
        pt-nl 487793 ea498d8e02d381db50e23b2fbede0a4e865af33dd41695fe1c5b7377e2ef0d87
        pt-ru 704073 bf17d28ca3878527edb026eaffe705010b3df70bcdaf08c98fab831685791f2f
        pt-zh-Hans 645549 ec49a70e61574a0b52b721cf9d4d4b885649e7e78f6553fdf30cb19a824b3304
        pt-zh-Hant 633881 a181a9b16c46c30a46dab64156c804c19a163096b05e328d3ba209d58ebc19ba
        ru-de 3865523 0c4d86b1eb6cff079777685e112c4179c922de02d8d1554fd1dad61809fa35ff
        ru-en 6951953 48c64144205a9aaad47ca8fe7cd73989f130210a7c64d463a492101f7ca0d33b
        ru-es 2167085 731ae7593bb971f4e9ed84bdba3bfac4111ee1a92ed757d6ba231855809985e4
        ru-fr 3520382 cdf89c9cfc3b3f02e215fb8eb4f4b6a35b5e4b06022587ab70bc7babeb08b66c
        ru-it 2012862 0578830b01ae2aac83389e8de79febafef6895e7275e8c385424d2632489a041
        ru-ja 1081222 7b8769aaadc3a955780fc35878ce0dffa06dbd2e4e4a907285c43a80c6dec291
        ru-ko 1079615 110b43fd6355aef9d1fa55d91d0b1b627694483b59314c5e3db0c49e1acb712a
        ru-nl 1344576 57efc42c2fcc66e6985baf37fb1dec6c73430a4c53fe67eeb1f6b0fd9de2de4b
        ru-pt 1500512 249addf3d8dc98f74e4732fbb8ee302a716cb1d0fc06953af0daddcfb5f6c223
        zh-de 5798258 9f41fbd468316f002969f50f424cdee7ba644f2a61f57ae2dece2f14f57afca4
        zh-en 10169069 8c41a20243a11f8931e7184e32eeff42cb22be34540694f1cae6e7e734df8290
        zh-es 574698 4ede65a4a88799c5f7c9c8abc8e35d9263327afc223d9b760bca79ce21b96cc6
        zh-fr 4800244 0c8fc86990980cb4d9efc1b67b2c732f55f7b253ebfd728b4a16b7027e515400
        zh-it 542187 86f406b19cfb09e09aa180234bee71b21a90c65cac69b37d0135921c46db4a81
        zh-ja 1273331 e7bba4390fcb1aa99a1ffc17c8fcdd930ea9f9154d4fce55e5089cad9dc86c3b
        zh-ko 721765 216f369992593a4200e3e5edd104560243920e53f7531cca05237b2110b94d37
        zh-nl 514733 5a68966226501ba848aea0a40e3f2b872c7488b99d72ceda5558d398e1b94635
        zh-pt 591615 457be3cde70a051db9d56cb4fae5b778f9f7f03188aa20085762cbf8c9c22327
        """.split(separator: "\n").map { let f = $0.split(separator: " "); return DictionaryPack(id: String(f[0]), size: Int(f[1])!, hash: String(f[2])) }
}

/// A dictionary that was fetched.
public final class PackDictionary: @unchecked Sendable {
    public struct Entry: Equatable, Sendable, Identifiable {
        public let id: Int, word: String, phonetic: String
        /// Whether it stands here for another form that was looked up.
        public let isBase: Bool
        let senses: String
        public var layout: EntryLayout { EntryLayout(senses: senses, explains: false) }
    }

    public let pack: DictionaryPack
    private let db: Database
    private let lock = NSLock()

    public init(_ url: URL, pack: DictionaryPack) throws { self.pack = pack; db = try Database(path: url.path, readOnly: true) }

    /// `base` is what the system thinks is the base form, for when the dictionary doesn't list the form.
    public func lookup(_ text: String, base: String? = nil) -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        var key = text.lowercased().replacingOccurrences(of: "’", with: "'")
        if pack.from.code == "zh", let simple = key.applyingTransform(StringTransform("Hant-Hans"), reverse: false), find(key, false).isEmpty { key = simple }
        var out = find(key, false)
        // "Weg" is not "weg".
        out = out.filter { $0.word == text } + out.filter { $0.word != text }
        // Written small, "wand" isn't the name Wand.
        func plain(_ found: [Entry]) -> [Entry] { let small = found.filter { $0.word == $0.word.lowercased() }; return small.isEmpty || pack.from.code == "de" && text != text.lowercased() ? found : small }
        if text == text.lowercased() { out = plain(out) }
        // Forms such as "go" for "graphene oxide" only confuse.
        for b in bases(key) where !out.contains(where: { $0.word.lowercased() == b }) && (out.isEmpty || b.first == key.first) { out += plain(find(b, true)) }
        if out.isEmpty, let base { out = plain(find(base.lowercased(), true)) }
        if out.isEmpty, pack.from.code == "ja" { out = Self.japaneseBases(key).lazy.map { self.find($0, true) }.first { !$0.isEmpty } ?? [] }
        if pack.from.code == "fr" { out += find("se " + key, true) + find("s'" + key, true) }
        return Array(out.prefix(6))
    }

    /// The text is split before the endings, so "食べ" and "読ん" are looked up for "食べる" and "読む".
    static func japaneseBases(_ word: String) -> [String] {
        guard let last = word.last else { return [] }
        let stem = String(word.dropLast())
        // Rows of the kana table: what an ending in a, i, e or o goes back to.
        let rows: [(Character, String)] = [("う", "わいえお"), ("く", "かきけこ"), ("ぐ", "がぎげご"), ("す", "さしせそ"), ("つ", "たちてと"), ("ぬ", "なにねの"), ("ぶ", "ばびべぼ"), ("む", "まみめも"), ("る", "らりれろ")]
        var out = rows.filter { $0.1.contains(last) }.map { stem + String($0.0) } + [word + "る"]
        switch last {
        case "っ": out = ["る", "う", "つ", "く"].map { stem + $0 }
        case "ん": out = ["む", "ぶ", "ぬ"].map { stem + $0 }
        case "い": out = [stem + "く", stem + "ぐ"] + out
        case "く": out = [stem + "い"] + out
        case "し": out = [stem + "す", stem + "しい", stem + "する", stem] + out
        default: break
        }
        if word.hasSuffix("かっ") { out.insert(word.dropLast(2) + "い", at: 0) }
        return out.filter { !$0.isEmpty }
    }

    private func bases(_ key: String) -> [String] {
        var out: [String] = []
        try? db.run("SELECT base FROM form WHERE form=? LIMIT 4", [key]) { out.append($0.string(0)) }
        // "n'" is "ne", and "qu'" is "que".
        if out.isEmpty, pack.from.code == "fr", let last = key.last, "'’".contains(last) { out = [key == "l'" || key == "l’" ? "le" : key.dropLast() + "e"] }
        return out
    }

    private func find(_ key: String, _ isBase: Bool) -> [Entry] {
        var out: [Entry] = []
        try? db.run("SELECT n,shown,phonetic,senses FROM entry WHERE word=? ORDER BY n", [key]) { out.append(Entry(id: $0.int(0), word: $0.string(1), phonetic: $0.string(2), isBase: isBase, senses: $0.string(3))) }
        return out
    }

    /// Of these words, the ones that are forms of just one other word and not words of their own, by key: "fr|chevaux" → "fr|cheval".
    public func forms(among keys: [String]) -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        var out: [String: String] = [:]
        let prefix = pack.from.prefix
        for key in keys {
            let word = Language.word(ofKey: key), found = bases(word)
            if found.count == 1, find(word, false).isEmpty { out[key] = prefix + found[0] }
        }
        return out
    }

    /// Of these words, the ones someone at a level is likely to know. Difficulty goes from 0 to 5.
    public func known(among keys: [String], upTo level: Double) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return keys.filter { key in
            let word = Language.word(ofKey: key)
            var least: Double?
            for w in [word] + bases(word) { try? db.run("SELECT min(level) FROM entry WHERE word=?", [w]) { if !$0.isNull(0) { least = min(least ?? 9, $0.double(0)) } } }
            return least.map { $0 < level } ?? false
        }
    }
}

enum Gzip {
    /// Expands a file bit by bit, so that a large one doesn't fill the memory, and hands it over by lines.
    static func lines(of data: Data, each: (Data) throws -> Void) throws {
        let broken = DictionaryPack.Broken()
        guard data.count > 18, data[data.startIndex] == 0x1F, data[data.startIndex + 1] == 0x8B, data[data.startIndex + 2] == 8 else { throw broken }
        let flags = data[data.startIndex + 3]
        var start = data.startIndex + 10
        if flags & 4 != 0 { start += 2 + Int(data[start]) + Int(data[start + 1]) << 8 }
        for flag: UInt8 in [8, 16] where flags & flag != 0 { while start < data.endIndex, data[start] != 0 { start += 1 }; start += 1 }
        if flags & 2 != 0 { start += 2 }
        guard start < data.endIndex else { throw broken }

        let filter = try InputFilter(.decompress, using: .zlib) { (n: Int) -> Data? in
            guard start < data.endIndex else { return nil }
            let end = min(start + n, data.endIndex)
            defer { start = end }
            return data.subdata(in: start..<end)
        }
        var rest = Data()
        while let chunk = try filter.readData(ofLength: 1 << 18), !chunk.isEmpty {
            rest.append(chunk)
            var from = rest.startIndex
            while let end = rest[from...].firstIndex(of: 10) {
                try autoreleasepool { try each(rest.subdata(in: from..<end)) }
                from = end + 1
            }
            rest = rest.subdata(in: from..<rest.endIndex)
        }
        if !rest.isEmpty { try each(rest) }
    }
}
