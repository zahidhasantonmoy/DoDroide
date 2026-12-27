package com.dodroide.app

import com.dodroide.app.service.PcModeService
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class PcModeServiceTest {
    @Test
    fun defaultServiceStateIsStoppedOnPort8718() {
        assertFalse(PcModeService.isRunning)
        assertEquals(8718, PcModeService.activePort)
    }
}
