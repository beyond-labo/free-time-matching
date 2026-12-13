package com.beyondlabo.aimano.friendship.domain

import java.net.URI
import java.net.URLDecoder

/**
 * Invite links shared from either app.
 * `https://<invite host>/i/<code>` opens a Worker page whose "アプリで開く" hands the code over as
 * `aimano://invite?code=<code>` (Android Chrome receives it through an intent URL with the same scheme).
 * The https form is accepted too, for when the app becomes a verified App Link handler.
 */
object InviteLink {
    const val SCHEME = "aimano"
    private const val HOST = "invite"
    private const val PATH_PREFIX = "i"

    /** The invite code carried by an opened link, or null when the link is not an invite. */
    fun code(from link: String): String? {
        val uri = runCatching { URI(link) }.getOrNull() ?: return null
        return when (uri.scheme?.lowercase()) {
            SCHEME -> {
                if (uri.host?.lowercase() != HOST) return null
                val value = uri.rawQuery
                    ?.split('&')
                    ?.map { it.split('=', limit = 2) }
                    ?.firstOrNull { it.size == 2 && it[0] == "code" }
                    ?.get(1)
                    ?.let { runCatching { URLDecoder.decode(it, Charsets.UTF_8.name()) }.getOrNull() }
                    ?: return null
                InviteCodePolicy.normalized(value)
            }
            "https" -> {
                val parts = uri.path.orEmpty().split('/').filter { it.isNotEmpty() }
                if (parts.size != 2 || parts[0] != PATH_PREFIX) return null
                InviteCodePolicy.normalized(parts[1])
            }
            else -> null
        }
    }
}
