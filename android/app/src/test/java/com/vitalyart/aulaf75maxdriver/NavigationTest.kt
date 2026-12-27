package com.vitalyart.aulaf75maxdriver

import org.junit.Assert.assertEquals
import org.junit.Test

class NavigationTest {
    @Test
    fun drawerAndSidebarFollowDesktopOrder() {
        val labels = listOf(
            R.string.tab_home, R.string.lighting, R.string.tab_keys, R.string.tab_display,
            R.string.tab_performance, R.string.nav_settings, R.string.nav_help,
            R.string.tab_diagnostics, R.string.activity_log
        )
        assertEquals(labels, AulaDestination.entries.map { it.label })
    }
}
