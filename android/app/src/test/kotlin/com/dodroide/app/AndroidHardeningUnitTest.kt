package com.dodroide.app

import com.dodroide.app.saf.SafPlugin
import com.dodroide.app.service.BackgroundPlugin
import com.dodroide.app.service.EngineWatchdogWorker
import com.dodroide.app.service.NotificationManagerHelper
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AndroidHardeningUnitTest {
    @Test
    fun notificationChannelsAreDistinctAndMatchSpec() {
        val ids = listOf(
            NotificationManagerHelper.CHANNEL_RUNNING,
            NotificationManagerHelper.CHANNEL_APPROVAL,
            NotificationManagerHelper.CHANNEL_COMPLETED,
            NotificationManagerHelper.CHANNEL_ALERTS,
            NotificationManagerHelper.CHANNEL_SCHEDULES
        )
        assertEquals(5, ids.toSet().size)
        assertTrue(ids.contains("dodroide_running"))
        assertTrue(ids.contains("dodroide_approval"))
        assertTrue(ids.contains("dodroide_completed"))
        assertTrue(ids.contains("dodroide_alerts"))
        assertTrue(ids.contains("dodroide_schedules"))
    }

    @Test
    fun platformChannelAndWorkerNamesRemainAlignedWithDart() {
        assertEquals("com.dodroide.app/saf", SafPlugin.CHANNEL_NAME)
        assertEquals("com.dodroide.app/background", BackgroundPlugin.CHANNEL_NAME)
        assertEquals("dodroide_engine_watchdog", EngineWatchdogWorker.UNIQUE_NAME)
    }
}
