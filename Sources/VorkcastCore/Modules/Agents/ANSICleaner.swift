import Foundation

/// Strips ANSI CSI/OSC escape sequences from terminal/CLI output streams.
public enum ANSICleaner {
    private static let pattern = #"\x1B(?:\[[0-9;?]*[ -/]*[@-~]|\][^\x07\x1B]*(?:\x07|\x1B\\)|[@-Z\\-_])"#
    private static let regex = try? NSRegularExpression(pattern: pattern)

    public static func strip(_ input: String) -> String {
        guard let regex else { return input }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, range: range, withTemplate: "")
    }
}
