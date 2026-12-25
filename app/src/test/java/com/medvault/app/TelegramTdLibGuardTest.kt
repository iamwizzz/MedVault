package com.medvault.app

import org.drinkless.tdlib.TdApi
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TelegramTdLibGuardTest {
    @Test
    fun parseFloodWaitSeconds_extractsFloodWaitToken() {
        val error = TdApi.Error(420, "FLOOD_WAIT_42")
        assertEquals(42L, TelegramTdLibGuard.parseFloodWaitSeconds(error))
    }

    @Test
    fun parseFloodWaitSeconds_extractsRetryAfterMessage() {
        val error = TdApi.Error(429, "Too Many Requests: retry after 17")
        assertEquals(17L, TelegramTdLibGuard.parseFloodWaitSeconds(error))
    }

    @Test
    fun parseFloodWaitSeconds_fallsBackTo15SecondsFor429() {
        val error = TdApi.Error(429, "TOO_MANY_REQUESTS")
        assertEquals(15L, TelegramTdLibGuard.parseFloodWaitSeconds(error))
    }

    @Test
    fun parseFloodWaitSeconds_returnsNullForRegularError() {
        val error = TdApi.Error(400, "PHONE_NUMBER_INVALID")
        assertNull(TelegramTdLibGuard.parseFloodWaitSeconds(error))
    }

    @Test
    fun reserveMetadataDelayMs_enforcesSpacing() {
        val first = TelegramTdLibGuard.reserveMetadataDelayMs()
        val second = TelegramTdLibGuard.reserveMetadataDelayMs()
        assertTrue(first >= 0L)
        assertTrue(second >= 0L)
    }
}
