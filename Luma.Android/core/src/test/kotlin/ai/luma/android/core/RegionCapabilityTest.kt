package ai.luma.android.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RegionCapabilityTest {

    @Test
    fun `量子是唯一认 area 的 maccms 源`() {
        val quantum = RegionCapabilities.of("maccms", "www.lzzy.tv")
        assertEquals("area", quantum.parameter)
        assertTrue(quantum.regionNodes)
        assertTrue(quantum.itemField)
        assertTrue(quantum.serverSide && quantum.verifiable)
    }

    @Test
    fun `其它 maccms 源不发 area 但能按节点和字段筛`() {
        val source = RegionCapabilities.of("maccms", "360zy.com")
        assertNull(source.parameter)
        assertTrue(source.regionNodes)
        assertTrue(source.itemField)
        assertTrue(source.serverSide)
    }

    @Test
    fun `爱看片片认 area 没有地区节点`() {
        val cap = RegionCapabilities.of("ikanpp", "www.ikanpp.com")
        assertEquals("area", cap.parameter)
        assertFalse(cap.regionNodes)
        assertTrue(cap.itemField)
    }

    @Test
    fun `Kubb 能服务端筛但无法校验`() {
        val cap = RegionCapabilities.of("iyf", "www.kubb.tv")
        assertEquals("region", cap.parameter)
        assertTrue(cap.regionNodes)
        assertFalse(cap.itemField)
        assertTrue(cap.serverSide)
        assertFalse(cap.verifiable)
    }

    @Test
    fun `FoFo 三样都没有`() {
        val cap = RegionCapabilities.of("fofo", "www.fofo33.com")
        assertNull(cap.parameter)
        assertFalse(cap.regionNodes)
        assertFalse(cap.itemField)
        assertFalse(cap.serverSide)
    }

    @Test
    fun `未知类型不假装支持`() {
        val cap = RegionCapabilities.of("unknown", "example.com")
        assertNull(cap.parameter)
        assertFalse(cap.serverSide)
    }

    /// 实测细节见文档 §11：这四个站认 `pagesize`，100 条也能给，但延迟翻倍，取 40。
    @Test
    fun `认 pagesize 的四个 maccms 站一次要 40 条`() {
        listOf("www.lzzy.tv", "www.hongniuzy2.com", "caiji.moduapi.cc", "360zy.com").forEach { host ->
            val cap = RegionCapabilities.of("maccms", host)
            assertEquals("pagesize", cap.pageParam)
            assertEquals(40, cap.pageSize)
        }
    }

    @Test
    fun `忽略 pagesize 的三个站不硬发参数`() {
        listOf("api.wujinapi.com", "api.wsyzy.net", "cj.yayazy.net").forEach { host ->
            val cap = RegionCapabilities.of("maccms", host)
            assertEquals(0, cap.pageSize)
            assertNull(cap.pageParam)
        }
    }
}