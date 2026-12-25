import Foundation

/// Undoes iOS's smart punctuation on its way to an agent.
///
/// The keyboard rewrites what people type: `'unknown'` arrives as
/// `‘unknown’`, a straight `"` becomes `“` or `”`, and a space held down or
/// typed after certain words comes through as U+00A0. That is correct for
/// prose and wrong for us — an answer here is usually about to become a shell
/// argument, a filename, a branch name or a SQL literal, and a curly quote in
/// any of those is a syntax error or, worse, a silently different string.
///
/// This cannot be fixed at the keyboard. SwiftUI has no per-field switch for
/// smart quotes, `UITextField.appearance().smartQuotesType` is not an
/// appearance-proxy property and crashes when UIKit applies it, and the
/// lock-screen reply field belongs to iOS entirely — we never see it, let
/// alone configure it. So the answer is normalised at the one point every
/// path passes through, just before it is sent.
///
/// Only substitutions are reversed, never anything a person could have meant
/// literally: each mapping below turns a character the keyboard produced on
/// its own back into the ASCII that was actually typed. The dashes are the
/// one judgement call — somebody who really wanted an em dash gets `--`
/// instead — and it is the right way round for this app, because typing
/// `--force` and having it arrive as `—force` is a broken command, while a
/// `--` in a sentence is only slightly ugly.
enum PlainText {
    /// What the keyboard swaps in, and what it swapped out.
    private static let substitutions: [Character: String] = [
        "\u{2018}": "'",   // left single quotation mark
        "\u{2019}": "'",   // right single quotation mark, and the apostrophe
        "\u{201A}": "'",   // single low-9
        "\u{201B}": "'",   // single high-reversed-9
        "\u{201C}": "\"",  // left double quotation mark
        "\u{201D}": "\"",  // right double quotation mark
        "\u{201E}": "\"",  // double low-9
        "\u{201F}": "\"",  // double high-reversed-9
        "\u{2032}": "'",   // prime, which some keyboards give for feet
        "\u{2033}": "\"",  // double prime
        "\u{00A0}": " ",   // no-break space
        "\u{202F}": " ",   // narrow no-break space
        "\u{2026}": "...", // horizontal ellipsis
        "\u{2014}": "--",  // em dash, which the keyboard makes out of `--`
        "\u{2013}": "-",   // en dash
    ]

    /// The answer as the agent should receive it.
    ///
    /// Returns the string unchanged when there is nothing to undo, which is
    /// the common case — a tapped option, or an answer with no punctuation in
    /// it at all.
    static func forAgent(_ text: String) -> String {
        guard text.contains(where: { substitutions[$0] != nil }) else { return text }
        return String(text.flatMap { character -> String in
            substitutions[character] ?? String(character)
        })
    }
}
