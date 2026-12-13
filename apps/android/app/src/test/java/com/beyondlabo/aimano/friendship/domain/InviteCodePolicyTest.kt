package com.beyondlabo.aimano.friendship.domain

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class InviteCodePolicyTest {
    private val code = "HIMA-4PGK-Z8KY-B7YL-GHLU"

    @Test
    fun acceptsWhatPeopleTypeOrPaste() {
        listOf(
            code,
            "hima-4pgk-z8ky-b7yl-ghlu",
            "HIMA 4PGK Z8KY B7YL GHLU",
            "ＨＩＭＡー４ＰＧＫー Ｚ８ＫＹーＢ７ＹＬーＧＨＬＵ",
            "4PGKZ8KYB7YLGHLU",
            "アイマノで友達になろう！\n招待コード：$code",
        ).forEach { assertEquals(it, code, InviteCodePolicy.normalized(it)) }
    }

    @Test
    fun rejectsSomethingElse() {
        listOf("", "HIMA-4PGK", "HIMA-0000-0000-0000-0000", "hello 4PGKZ8KYB7YLGHLU").forEach {
            assertNull(it, InviteCodePolicy.normalized(it))
        }
    }
}
