package com.beyondlabo.aimano.friendship.domain

import java.text.Normalizer
import java.util.Locale

/**
 * Turns what a person typed, pasted or opened into the canonical invite code the Backend accepts.
 * Same rules as the iOS `InviteCodePolicy`: full-width letters, dash-like characters and missing
 * separators are accepted, and the result is always `HIMA-XXXX-XXXX-XXXX-XXXX`.
 */
object InviteCodePolicy {
    const val PREFIX = "HIMA"

    /** The Backend's code alphabet: no I, O, 0 or 1. */
    const val ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"

    private const val GROUP_COUNT = 4
    private const val GROUP_LENGTH = 4
    private val dashes = setOf('ー', '‐', '‑', '‒', '–', '—', '―', '−')
    private val pattern: Regex = run {
        val group = "([$ALPHABET]{$GROUP_LENGTH})"
        val separator = "[- ]*"
        Regex("$PREFIX$separator" + List(GROUP_COUNT) { group }.joinToString(separator))
    }

    /** The canonical code found in [input], or null when there is none. */
    fun normalized(input: String): String? {
        val text = unified(input)
        pattern.find(text)?.let { match -> return canonical(match.groupValues.drop(1)) }
        // The 16 characters alone, without the prefix and nothing else around them.
        val bare = text.filter { it != '-' && it != ' ' }
        if (bare.length == GROUP_COUNT * GROUP_LENGTH && bare.all { it in ALPHABET }) {
            return canonical(bare.chunked(GROUP_LENGTH))
        }
        return null
    }

    private fun unified(input: String): String =
        Normalizer.normalize(input, Normalizer.Form.NFKC)
            .uppercase(Locale.ROOT)
            .map { character ->
                when {
                    character in dashes -> '-'
                    character.isWhitespace() -> ' '
                    else -> character
                }
            }
            .joinToString("")

    private fun canonical(groups: List<String>): String = (listOf(PREFIX) + groups).joinToString("-")
}
