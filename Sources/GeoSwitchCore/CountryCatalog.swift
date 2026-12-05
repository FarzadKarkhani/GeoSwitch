import Foundation

/// ISO 3166-1 alpha-2 codes. The helper rejects anything that is not in this list.
public enum CountryCatalog {
    public static let codes: [String] = """
    AD AE AF AG AI AL AM AO AQ AR AS AT AU AW AX AZ BA BB BD BE BF BG BH BI BJ BL BM BN BO BQ BR BS BT BV BW BY BZ \
    CA CC CD CF CG CH CI CK CL CM CN CO CR CU CV CW CX CY CZ DE DJ DK DM DO DZ EC EE EG EH ER ES ET FI FJ FK FM FO FR \
    GA GB GD GE GF GG GH GI GL GM GN GP GQ GR GS GT GU GW GY HK HM HN HR HT HU ID IE IL IM IN IO IQ IR IS IT JE JM JO JP \
    KE KG KH KI KM KN KP KR KW KY KZ LA LB LC LI LK LR LS LT LU LV LY MA MC MD ME MF MG MH MK ML MM MN MO MP MQ MR MS MT MU MV MW MX MY MZ \
    NA NC NE NF NG NI NL NO NP NR NU NZ OM PA PE PF PG PH PK PL PM PN PR PS PT PW PY QA RE RO RS RU RW \
    SA SB SC SD SE SG SH SI SJ SK SL SM SN SO SR SS ST SV SX SY SZ TC TD TF TG TH TJ TK TL TM TN TO TR TT TV TW TZ \
    UA UG UM US UY UZ VA VC VE VG VI VN VU WF WS YE YT ZA ZM ZW
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)

    private static let set = Set(codes)

    public static func isValid(_ code: String) -> Bool { set.contains(code) }

    /// Uppercases, trims and verifies. Throws for anything that is not a known ISO code.
    public static func normalize(_ raw: String) throws -> String {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.utf8.count == 2, isValid(code) else {
            throw ValidationError.invalid("“\(raw)” is not a valid ISO 3166-1 country code.")
        }
        return code
    }

    /// Regional-indicator flag emoji, e.g. "US" -> 🇺🇸. Returns a globe for unknown input.
    public static func flag(for code: String?) -> String {
        guard let code = code?.uppercased(), code.unicodeScalars.count == 2,
              code.unicodeScalars.allSatisfy({ $0.value >= 65 && $0.value <= 90 }) else { return "🌐" }
        var s = ""
        for u in code.unicodeScalars {
            if let f = UnicodeScalar(0x1F1E6 + (u.value - 65)) { s.unicodeScalars.append(f) }
        }
        return s
    }
}
