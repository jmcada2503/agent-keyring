import Foundation

/// The only place that prints answers. It gets fixed texts, labels and what is in a `Reply`, and none of these holds a secret.
enum Output {
    static func answer(_ values: [String: Any], text: String, json: Bool) {
        if json {
            printJSON(values)
        } else if !text.isEmpty {
            print(text)
        }
    }

    static func failure(_ error: KeyringError, _ reply: Reply? = nil, json: Bool) {
        if json {
            let values: [String: Any] = ["ok": false, "result": error.rawValue, "message": error.message]
            return printJSON(values.merging(details(of: reply)) { $1 })
        }
        var text = error.message
        if let seconds = reply?.secondsToWait { text += " Wait \(seconds) seconds." }
        if let origin = reply?.origin { text += " Page: \(origin)\(reply?.path ?? "")" }
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }

    /// The parts of a reply that are there, with the names that agents see.
    static func details(of reply: Reply?) -> [String: Any] {
        let all: [String: Any?] = [
            "minutes_left": reply?.minutesLeft, "seconds_to_wait": reply?.secondsToWait, "origin": reply?.origin,
            "path": reply?.path, "seconds_to_paste": reply?.secondsToPaste,
        ]
        return all.compactMapValues { $0 }
    }

    private static func printJSON(_ values: [String: Any]) {
        let options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
        let data = (try? JSONSerialization.data(withJSONObject: values, options: options)) ?? Data()
        print(String(decoding: data, as: UTF8.self))
    }
}
