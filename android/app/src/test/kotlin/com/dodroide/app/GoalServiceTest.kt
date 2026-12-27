package com.dodroide.app

import com.dodroide.app.service.GoalService
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.zip.ZipFile

class GoalServiceTest {
    @Test
    fun thermalGovernorThrottlesAbove40C() {
        assertFalse(GoalService.shouldThrottleForTemp(395))
        assertFalse(GoalService.shouldThrottleForTemp(400))
        assertTrue(GoalService.shouldThrottleForTemp(401))
    }

    @Test
    fun batteryGovernorPausesBelow15Percent() {
        assertTrue(GoalService.shouldPauseForBattery(14))
        assertTrue(GoalService.shouldPauseForBattery(5))
        assertFalse(GoalService.shouldPauseForBattery(15))
        assertFalse(GoalService.shouldPauseForBattery(80))
    }

    @Test
    fun zipDirectoryBundlesGoalLogs() {
        val src = createTempDir("goal_logs_src_")
        val destZip = File(createTempDir("goal_logs_zip_"), "goal.zip")
        try {
            File(src, "supervisor.jsonl").writeText("""{"action":"plan"}""")
            File(src, "audit.jsonl").writeText("""{"tier":"tier1"}""")

            val ok = GoalService.zipDirectory(src, destZip)
            assertTrue(ok)
            assertTrue(destZip.exists())
            ZipFile(destZip).use { zf ->
                assertEquals(2, zf.size())
            }
        } finally {
            src.deleteRecursively()
            destZip.parentFile?.deleteRecursively()
        }
    }
}
