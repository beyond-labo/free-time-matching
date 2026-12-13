package com.beyondlabo.aimano.friendship.domain

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class InviteLinkTest {
    private val code = "HIMA-4PGK-Z8KY-B7YL-GHLU"

    @Test
    fun readsTheAppSchemeLink() {
        assertEquals(code, InviteLink.code("aimano://invite?code=$code"))
        assertEquals(code, InviteLink.code("AIMANO://INVITE?code=hima-4pgk-z8ky-b7yl-ghlu"))
        assertEquals(code, InviteLink.code("aimano://invite?from=share&code=HIMA%204PGK%20Z8KY%20B7YL%20GHLU"))
    }

    @Test
    fun readsTheShareLink() {
        assertEquals(code, InviteLink.code("https://api-staging.beyond-labo.com/i/$code"))
    }

    @Test
    fun rejectsOtherLinks() {
        listOf(
            "aimano://invite",
            "aimano://invite?code=HIMA-4PGK",
            "aimano://friends?code=$code",
            "https://api-staging.beyond-labo.com/i/$code/extra",
            "https://api-staging.beyond-labo.com/x/$code",
            "http://api-staging.beyond-labo.com/i/$code",
            "not a url",
        ).forEach { assertNull(it, InviteLink.code(it)) }
    }
}
