import CoreLocation
import Foundation

/// Reads a location from text: typed coordinates ("35.8468, 127.1294") or a map link
/// (Google Maps share links like maps.app.goo.gl/…, or full google.com/maps URLs).
/// Handy where Apple Maps doesn't know campus buildings by name.
enum CoordinateParser {
    private static let patterns = [
        #"!3d(-?\d{1,2}\.\d+)!4d(-?\d{1,3}\.\d+)"#,                                    // exact place in a Google Maps URL
        #"@(-?\d{1,2}\.\d+),(-?\d{1,3}\.\d+)"#,                                         // map center in a Google Maps URL
        #"[?&](?:q|ll|query|center|destination|sll)=(-?\d{1,2}\.\d+),\s*(-?\d{1,3}\.\d+)"#, // query parameters
        #"^\s*\(?(-?\d{1,2}\.\d+)\s*,\s*(-?\d{1,3}\.\d+)\)?\s*$"#,                      // plain "lat, lon"
    ]

    static func coordinate(in text: String) -> CLLocationCoordinate2D? {
        let s = text.removingPercentEncoding ?? text
        let range = NSRange(s.startIndex..., in: s)
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: s, range: range),
                  let r1 = Range(match.range(at: 1), in: s), let r2 = Range(match.range(at: 2), in: s),
                  let lat = Double(s[r1]), let lon = Double(s[r2]),
                  abs(lat) <= 90, abs(lon) <= 180, !(lat == 0 && lon == 0) else { continue }
            return CLLocationCoordinate2D(latitude: lat, longitude: lon)
        }
        return nil
    }

    static func containsLink(_ text: String) -> Bool {
        text.range(of: "http") != nil
    }

    /// Coordinates in the text itself, or else where its link leads (short links are followed).
    static func resolve(_ text: String) async -> CLLocationCoordinate2D? {
        if let c = coordinate(in: text) { return c }
        guard let start = text.range(of: "http"),
              let link = String(text[start.lowerBound...]).split(whereSeparator: { $0.isWhitespace }).first,
              let url = URL(string: String(link)) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
                         forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { return nil }
        if let final = response.url?.absoluteString, let c = coordinate(in: final) { return c }
        return coordinate(in: String(decoding: data.prefix(3_000_000), as: UTF8.self))
    }
}
