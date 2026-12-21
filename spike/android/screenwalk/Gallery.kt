// Spike: opens an Android app's launcher Activity under Robolectric, finds its
// screens, taps through them and saves a picture of each. Run with JUnitCore.
package screenwalk

import android.app.Activity
import android.view.View
import android.view.ViewGroup
import androidx.compose.runtime.tooling.CompositionData
import androidx.compose.runtime.tooling.CompositionGroup
import androidx.compose.ui.platform.isDebugInspectorInfoEnabled
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import com.github.takahirom.roborazzi.captureScreenRoboImage
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowToast
import java.io.File
import java.lang.management.ManagementFactory

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w412dp-h915dp-xhdpi")
class Gallery {
    @get:Rule val compose = createEmptyComposeRule()
    private val out = File(System.getenv("OUT") ?: "out").apply { mkdirs() }
    private val born = ManagementFactory.getRuntimeMXBean().startTime
    private lateinit var scenario: ActivityScenario<Activity>
    private val seen = mutableSetOf<List<String>>()

    private fun log(s: String) = println("[${System.currentTimeMillis() - born} ms] $s")

    private var shots = 0

    /** Waits until the screen's text stops changing, for data the app loads off the main thread. */
    private fun settle() {
        var last = emptyList<String>(); var same = 0
        val end = System.currentTimeMillis() + 5000
        while (same < 3 && System.currentTimeMillis() < end) {
            Thread.sleep(150); org.robolectric.shadows.ShadowLooper.idleMainLooper(); compose.waitForIdle()
            val now = texts(); if (now == last) same++ else { same = 0; last = now }
        }
    }

    private fun shot(name: String) {
        settle()
        val t = System.currentTimeMillis()
        captureScreenRoboImage(File(out, "${"%02d".format(++shots)}_$name.png").path)
        log("shot $name (${System.currentTimeMillis() - t} ms): ${texts().take(6)}")
    }

    private fun texts(): List<String> = compose
        .onAllNodes(SemanticsMatcher("has text") { SemanticsProperties.Text in it.config }, useUnmergedTree = true)
        .fetchSemanticsNodes()
        .flatMap { n -> n.config[SemanticsProperties.Text].map { it.text } }

    private fun views(v: View): List<View> = listOf(v) + ((v as? ViewGroup)?.let { g -> (0 until g.childCount).flatMap { views(g.getChildAt(it)) } } ?: emptyList())

    /** Everything the app's compositions remember, through the inspector's slot tables. */
    private fun remembered(): List<Any> {
        var tables: Set<CompositionData>? = null
        scenario.onActivity { a ->
            val id = androidx.compose.ui.R.id.inspection_slot_table_set
            @Suppress("UNCHECKED_CAST")
            tables = views(a.window.decorView).firstNotNullOfOrNull { it.getTag(id) as? Set<CompositionData> }
        }
        val found = mutableListOf<Any>()
        fun walk(g: CompositionGroup) {
            g.data.forEach { d -> if (d != null && found.none { it === d }) found += d }
            g.compositionGroups.forEach(::walk)
        }
        tables.orEmpty().forEach { t -> t.compositionGroups.forEach(::walk) }
        return found
    }

    @Suppress("UNCHECKED_CAST")
    private fun backStacks() = remembered().filter { it.javaClass.name == "androidx.navigation3.runtime.NavBackStack" }.map { it as MutableList<Any> }

    /** The app's own screen keys: Navigation 3 NavKey classes in its compiled code. */
    private fun navKeys(): List<Class<*>> {
        val loader = javaClass.classLoader!!
        val navKey = Class.forName("androidx.navigation3.runtime.NavKey", false, loader)
        // The project's own outputs, not the libraries in Gradle's cache.
        val own = System.getProperty("java.class.path").split(File.pathSeparator).map(::File).filter { "/.gradle/" !in it.path }
        val names = own.flatMap { f ->
            if (f.isDirectory) f.walk().filter { it.extension == "class" }.map { it.relativeTo(f).path }.toList()
            else if (f.extension == "jar") java.util.jar.JarFile(f).use { j -> j.entries().toList().map { it.name }.filter { it.endsWith(".class") } }
            else emptyList()
        }
        return names.map { it.removeSuffix(".class").replace('/', '.') }
            .mapNotNull { runCatching { Class.forName(it, false, loader) }.getOrNull() }
            .filter { navKey.isAssignableFrom(it) && !it.isInterface && !java.lang.reflect.Modifier.isAbstract(it.modifiers) }
            .distinct()
    }

    private fun sample(c: Class<*>): Any? {
        runCatching { return c.getField("INSTANCE").get(null) }
        val k = c.constructors.filter { !it.isSynthetic }.maxByOrNull { it.parameterCount } ?: return null
        return k.newInstance(*k.parameterTypes.map<Class<*>, Any?> { t ->
            when (t) { String::class.java -> "1"; Int::class.java -> 1; Long::class.java -> 1L; Boolean::class.java -> false; else -> null }
        }.toTypedArray())
    }

    private fun back() = scenario.onActivity { (it as androidx.activity.ComponentActivity).onBackPressedDispatcher.onBackPressed() }

    /** Taps each control once; saves each dialog, toast or screen it opens. */
    private fun explore(name: String, depth: Int) {
        val n = compose.onAllNodes(hasClickAction()).fetchSemanticsNodes().size
        log("$name: $n controls")
        val stacks = backStacks()
        fun restore(before: List<List<Any>>) = stacks.forEachIndexed { s, st -> if (st.toList() != before[s]) { st.clear(); st.addAll(before[s]) } }
        for (i in 0 until minOf(n, 30)) {
            val before = stacks.map { it.toList() }
            val nodes = compose.onAllNodes(hasClickAction())
            if (i >= nodes.fetchSemanticsNodes().size) break
            ShadowToast.reset()
            runCatching { nodes[i].performClick() }.onFailure { log("tap $i failed: ${it.message}"); return@onFailure }
            compose.waitForIdle()
            val dialog = compose.onAllNodes(isDialog()).fetchSemanticsNodes().isNotEmpty()
            val moved = stacks.map { it.toList() } != before
            val toast = ShadowToast.getTextOfLatestToast()
            when {
                dialog -> { shot("${name}__dialog$i"); back() }
                toast != null -> log("$name tap $i: toast \"$toast\"")
                moved -> {
                    val key = stacks.withIndex().first { (s, st) -> st.toList() != before[s] }.value.lastOrNull()
                    val where = "${name}__to_${key?.javaClass?.simpleName}"
                    settle()
                    if (seen.add(texts().take(10))) { shot(where); if (depth < 1) explore(where, depth + 1) }
                    restore(before); settle()
                }
            }
            compose.waitForIdle()
        }
    }

    @Test fun gallery() {
        log("test started")
        isDebugInspectorInfoEnabled = true
        val context = ApplicationProvider.getApplicationContext<android.content.Context>()
        val intent = context.packageManager.getLaunchIntentForPackage(context.packageName)!!
        scenario = ActivityScenario.launch(intent)
        shot("start")
        seen += texts().take(10)

        val keys = navKeys()
        log("screen keys: ${keys.map { it.name }}")
        val stacks = backStacks()
        log("back stacks found: ${stacks.size} ${stacks.map { it.toList() }}")
        File(out, "paths.txt").writeText(keys.joinToString("\n") { it.name })

        // Open each key straight away: push it on the stack that is on screen.
        for (k in keys) {
            val key = runCatching { sample(k) }.getOrNull() ?: run { log("no sample for ${k.name}"); null } ?: continue
            val home = texts()
            val stack = stacks.firstOrNull { st -> st.add(key); compose.waitForIdle(); (texts() != home).also { if (!it) st.removeAt(st.lastIndex) } }
            if (stack == null) { log("pushing $key changed nothing"); continue }
            shot("key_${k.simpleName}")
            stack.removeAt(stack.lastIndex)
        }

        explore("start", 0)

        RuntimeEnvironment.setQualifiers("w800dp-h1280dp-xhdpi")
        scenario.recreate(); shot("start_tablet")
        RuntimeEnvironment.setQualifiers("w412dp-h915dp-night-xhdpi")
        scenario.recreate(); shot("start_dark")
        RuntimeEnvironment.setQualifiers("w412dp-h915dp-notnight-xhdpi"); scenario.recreate()
        RuntimeEnvironment.setFontScale(2f)
        scenario.recreate(); shot("start_text2")
        log("done")
    }
}
