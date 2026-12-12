package ai.luma.android.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/// 样本全部来自 2026-12-10 对十个源的实测返回，不要换成编造值。
class RegionMatcherTest {

    @Test
    fun `单值地区命中`() {
        assertTrue(RegionMatcher.matches("韩国", "韩国"))
        assertTrue(RegionMatcher.matches("中国香港", "香港"))
        assertTrue(RegionMatcher.matches("中国大陆", "大陆"))
        assertTrue(RegionMatcher.matches("大陆", "大陆"))
    }

    @Test
    fun `不同地区不命中`() {
        assertFalse(RegionMatcher.matches("中国香港", "韩国"))
        assertFalse(RegionMatcher.matches("韩国", "美国"))
        assertFalse(RegionMatcher.matches("中国大陆", "美国"))
    }

    @Test
    fun `复合值按斜杠与逗号拆分`() {
        assertTrue(RegionMatcher.matches("美国 / 日本", "美国"))
        assertTrue(RegionMatcher.matches("美国 / 日本", "日本"))
        assertFalse(RegionMatcher.matches("美国 / 日本", "韩国"))

        assertTrue(RegionMatcher.matches("法国,比利时", "法国"))
        assertTrue(RegionMatcher.matches("美国,英国", "英国"))

        assertTrue(RegionMatcher.matches("中国香港 / 中国大陆", "香港"))
        assertTrue(RegionMatcher.matches("中国香港 / 中国大陆", "大陆"))
    }

    @Test
    fun `转义斜杠先还原`() {
        // 无水印真实返回：`韩国 \/ 日本`（JSON 里的 \/）
        assertTrue(RegionMatcher.matches("韩国 \\/ 日本", "韩国"))
        assertTrue(RegionMatcher.matches("韩国 \\/ 日本", "日本"))
        assertFalse(RegionMatcher.matches("韩国 \\/ 日本", "美国"))
    }

    @Test
    fun `空地区严格丢弃`() {
        assertFalse(RegionMatcher.matches("", "韩国"))
        assertFalse(RegionMatcher.matches(null, "韩国"))
        assertFalse(RegionMatcher.matches("   ", "韩国"))
    }

    @Test
    fun `集合词按成员展开`() {
        // 源站把综艺 / 动漫做成粗标签：选「韩国」要能命中「日韩综艺」。
        assertTrue(RegionMatcher.matches("日韩", "韩国"))
        assertTrue(RegionMatcher.matches("日韩", "日本"))
        assertTrue(RegionMatcher.matches("港台", "香港"))
        assertTrue(RegionMatcher.matches("港台", "台湾"))
        // 欧美条目在选「美国」时应命中，选「大陆」时不命中。
        assertTrue(RegionMatcher.matches("欧美", "美国"))
        assertTrue(RegionMatcher.matches("欧美", "英国"))
        assertFalse(RegionMatcher.matches("欧美", "大陆"))
    }

    @Test
    fun `海外不做条目级匹配`() {
        // 「海外」在条目级没有确定含义，宁可不显示，也不要放进任何地区。
        assertFalse(RegionMatcher.matches("海外", "美国"))
        assertFalse(RegionMatcher.matches("海外", "韩国"))
    }

    @Test
    fun `欧美目标集合不含大陆`() {
        val target = RegionMatcher.target("欧美")
        assertTrue("美国" in target)
        assertTrue("英国" in target)
        assertFalse("大陆" in target)
        assertFalse("日本" in target)
    }

    @Test
    fun `繁简与英文值`() {
        assertTrue(RegionMatcher.matches("中國香港", "香港"))
        assertTrue(RegionMatcher.matches("韓國", "韩国"))
        // iKanPP 会混英文值
        assertTrue(RegionMatcher.matches("United States of America", "美国"))
        assertTrue(RegionMatcher.matches("Japan", "日本"))
    }

    @Test
    fun `片名不会被当成地区`() {
        // 不能因为含「美国」就命中。
        assertTrue(RegionMatcher.tags("美国队长").isEmpty())
        assertFalse(RegionMatcher.matches("美国队长", "美国"))
    }

    @Test
    fun `其他按无地区处理`() {
        // 「其他」不做兜底桶：它既不是选项，也不参与匹配。
        assertFalse(RegionMatcher.canonicalOrder.contains("其他"))
        assertFalse(RegionMatcher.matches("其它", "其他"))
        assertFalse(RegionMatcher.matches("其他", "韩国"))
        assertTrue(RegionMatcher.tags("其他").isEmpty())
    }

    @Test
    fun `全部视为不筛`() {
        assertTrue(RegionMatcher.matches("", RegionMatcher.ALL))
        assertTrue(RegionMatcher.matches(null, RegionMatcher.ALL))
        assertTrue(RegionMatcher.matches("韩国", RegionMatcher.ALL))
    }

    @Test
    fun `选项按固定顺序去重`() {
        val options = RegionMatcher.options(
            listOf("韩国", "美国 / 日本", "中国大陆", "其它", "中国香港", "韩国"),
        )
        assertEquals(listOf("大陆", "香港", "日本", "韩国", "美国"), options)
    }

    /// 爱看片片 / Kubb 的站内筛选值域（9 个）。
    private val siteRegions = listOf(
        "大陆", "香港", "台湾", "日本", "韩国", "欧美", "英国", "泰国", "其它",
    )

    @Test
    fun `站点粗粒度值向上归并`() {
        // 站点没有「美国」，归到「欧美」，回来后再用 area 字段剔掉英国 / 法国。
        assertEquals("欧美", RegionMatcher.siteValue("美国", siteRegions))
        assertEquals("欧美", RegionMatcher.siteValue("法国", siteRegions))
        assertEquals("欧美", RegionMatcher.siteValue("澳大利亚", siteRegions))
        // 站点自己有精确值的原样透传。
        assertEquals("韩国", RegionMatcher.siteValue("韩国", siteRegions))
        assertEquals("香港", RegionMatcher.siteValue("中国香港", siteRegions))
        assertEquals("日本", RegionMatcher.siteValue("日本", siteRegions))
    }

    @Test
    fun `站点没有的地区不发参数`() {
        assertNull(RegionMatcher.siteValue("印度", siteRegions))
        assertNull(RegionMatcher.siteValue("俄罗斯", siteRegions))
        assertNull(RegionMatcher.siteValue("新加坡", siteRegions))
    }

    @Test
    fun `其他不再映射成站内的其它`() {
        // 「其他」已经不是一个可选地区，这条路径不该再被走到。
        assertNull(RegionMatcher.siteValue("其他", siteRegions))
    }

    @Test
    fun `分类节点标题能认出地区`() {
        // 七个 maccms 源真实出现的节点标题。
        assertEquals(setOf("大陆"), RegionMatcher.tagsIn("国产剧"))
        assertEquals(setOf("香港"), RegionMatcher.tagsIn("香港剧"))
        assertEquals(setOf("韩国"), RegionMatcher.tagsIn("韩国剧"))
        assertEquals(setOf("韩国"), RegionMatcher.tagsIn("韩剧"))
        assertEquals(setOf("美国"), RegionMatcher.tagsIn("美国剧"))
        assertEquals(setOf("日本"), RegionMatcher.tagsIn("日本剧"))
        assertEquals(setOf("台湾"), RegionMatcher.tagsIn("台湾剧"))
        assertEquals(setOf("泰国"), RegionMatcher.tagsIn("泰国剧"))
        assertEquals(setOf("大陆"), RegionMatcher.tagsIn("大陆综艺"))
        assertEquals(setOf("香港", "台湾"), RegionMatcher.tagsIn("港台综艺"))
        assertEquals(setOf("日本", "韩国"), RegionMatcher.tagsIn("日韩综艺"))
        assertEquals(setOf("大陆"), RegionMatcher.tagsIn("国产动漫"))
        assertEquals(setOf("日本", "韩国"), RegionMatcher.tagsIn("日韩动漫"))
        assertEquals(setOf("香港", "台湾"), RegionMatcher.tagsIn("港台动漫"))
    }

    @Test
    fun `欧美节点展开成成员`() {
        val members = RegionMatcher.tagsIn("欧美综艺")
        assertTrue("美国" in members)
        assertTrue("英国" in members)
        assertFalse("大陆" in members)
        // 选「美国」时 `欧美综艺` 节点必须被选中。
        assertTrue(members.any { it in RegionMatcher.target("美国") })
    }

    @Test
    fun `海外节点不参与地区映射`() {
        // 「海外剧」无法确定具体地区，宁可不选这个节点，也不要放进任何地区。
        assertTrue(RegionMatcher.tagsIn("海外剧").isEmpty())
        assertTrue(RegionMatcher.tagsIn("海外动漫").isEmpty())
    }

    @Test
    fun `纯类型节点不会被误判`() {
        assertTrue(RegionMatcher.tagsIn("动作片").isEmpty())
        assertTrue(RegionMatcher.tagsIn("剧情").isEmpty())
        assertTrue(RegionMatcher.tagsIn("纪录片").isEmpty())
        assertTrue(RegionMatcher.tagsIn("爽文短剧").isEmpty())
    }
}