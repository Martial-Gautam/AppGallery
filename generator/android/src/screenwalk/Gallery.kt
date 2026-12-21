// JUnitCore runs this inside the offline capture namespace.
package screenwalk

import android.app.Activity
import android.view.View
import android.view.ViewGroup
import androidx.compose.runtime.tooling.CompositionData
import androidx.compose.runtime.tooling.CompositionGroup
import androidx.compose.ui.platform.isDebugInspectorInfoEnabled
import androidx.compose.ui.semantics.ProgressBarRangeInfo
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
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.lang.management.ManagementFactory
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import javax.imageio.ImageIO

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w412dp-h915dp-xhdpi")
class Gallery {
    @get:Rule val compose = createEmptyComposeRule()
    private val out = File(requireNotNull(System.getenv("OUT")))
    private val full = File(out, "full").apply { mkdirs() }
    private val pages = linkedMapOf<String, JSONObject>()
    private val sizes = requireNotNull(System.getenv("SIZES")).split(" ")
    private val born = ManagementFactory.getRuntimeMXBean().startTime
    private lateinit var scenario: ActivityScenario<Activity>
    private val seen = mutableSetOf<List<String>>()

    private fun log(s: String) = println("[${System.currentTimeMillis() - born} ms] $s")

    private var shots = 0

    private val loading = SemanticsMatcher.expectValue(
        SemanticsProperties.ProgressBarRangeInfo, ProgressBarRangeInfo.Indeterminate
    )

    /** Text can remain stable while a spinner waits for background data. */
    private fun settle() {
        var last = emptyList<String>(); var same = 0
        val end = System.currentTimeMillis() + 5000
        while (same < 3 && System.currentTimeMillis() < end) {
            Thread.sleep(150); org.robolectric.shadows.ShadowLooper.idleMainLooper(); compose.waitForIdle()
            val now = texts()
            val busy = compose.onAllNodes(loading, useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty()
            if (!busy && now == last) same++ else same = 0
            last = now
        }
    }

    private fun File.save(value: String) {
        val tmp = File(parentFile, "$name.new")
        tmp.writeText(value)
        Files.move(tmp.toPath(), toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
    }

    @OptIn(com.github.takahirom.roborazzi.ExperimentalRoborazziApi::class)
    private fun shot(view: String = sizes.first()): JSONObject {
        settle()
        check(compose.onAllNodes(loading, useUnmergedTree = true).fetchSemanticsNodes().isEmpty()) {
            "Screen still loading after five seconds"
        }
        val file = File(full, "shot-${++shots}.png")
        captureScreenRoboImage(file.path)
        val image = ImageIO.read(file)
        val colors = mutableSetOf<Int>()
        var light = 0L
        var count = 0
        for (y in 0 until image.height step 23) for (x in 0 until image.width step 17) {
            val pixel = image.getRGB(x, y)
            colors.add(pixel)
            light += (pixel shr 16 and 255) + (pixel shr 8 and 255) + (pixel and 255)
            count++
        }
        val config = RuntimeEnvironment.getApplication().resources.configuration
        val dark = config.uiMode and android.content.res.Configuration.UI_MODE_NIGHT_MASK ==
            android.content.res.Configuration.UI_MODE_NIGHT_YES
        return JSONObject().put("file", file.name).put("view", view)
            .put("theme", if (dark) "Dark" else "Light")
            .put("colors", colors.size).put("bright", light / (765.0 * count))
            .put("errors", JSONArray()).put("errorWidgets", 0)
    }

    private fun page(base: String): String {
        var route = base
        var n = 1
        while (route in pages) route = "$base-${++n}"
        pages[route] = JSONObject().put("schemaVersion", 1).put("path", route)
            .put("target", route).put("landed", route).put("home", "/").put("reached", true)
            .put("shots", JSONArray().put(shot())).put("texts", JSONArray(texts()))
            .put("popups", JSONArray()).put("done", false)
        savePage(route)
        File(out, "paths.txt").save(pages.keys.joinToString("\n"))
        return route
    }

    private fun savePage(route: String) {
        val slug = if (route == "/") "root" else route.drop(1)
        File(full, "$slug.json").save(pages.getValue(route).toString())
    }

    private fun route(type: Class<*>): String {
        val name = type.simpleName.removeSuffix("Key").lowercase().replace(Regex("[^a-z0-9_-]"), "-")
        return "/" + if (name.isBlank() || name == "root") "screen" else name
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
        val own = System.getProperty("java.class.path").orEmpty().split(File.pathSeparator)
            .map(::File).filter { "/.gradle/" !in it.path }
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

    private fun back() = scenario.onActivity { (it as androidx.activity.ComponentActivity).onBackPressedDispatcher.onBackPressed() }

    /** Parameterized destinations are reached with arguments from actual taps. */
    private fun explore(name: String, depth: Int) {
        val n = compose.onAllNodes(hasClickAction()).fetchSemanticsNodes().size
        log("$name: $n controls")
        val stacks = backStacks()
        fun restore(before: List<List<Any>>) = stacks.forEachIndexed { s, st -> if (st.toList() != before[s]) { st.clear(); st.addAll(before[s]) } }
        for (i in 0 until minOf(n, 30)) {
            val before = stacks.map { it.toList() }
            val nodes = compose.onAllNodes(hasClickAction())
            if (i >= nodes.fetchSemanticsNodes().size) break
            if (runCatching { nodes[i].performClick() }.isFailure) continue
            compose.waitForIdle()
            val dialog = compose.onAllNodes(isDialog()).fetchSemanticsNodes().isNotEmpty()
            val moved = stacks.map { it.toList() } != before
            when {
                dialog -> {
                    val dialogShot = shot()
                    pages.getValue(name).getJSONArray("popups").put(JSONObject()
                        .put("id", "dialog$i").put("name", "Dialog").put("page", false)
                        .put("places", JSONArray()).put("texts", JSONArray(texts()))
                        .put("shots", JSONArray().put(dialogShot)))
                    savePage(name)
                    back()
                    restore(before)
                    compose.waitForIdle()
                    // Do not keep tapping underneath a modal that refused Back.
                    if (compose.onAllNodes(isDialog()).fetchSemanticsNodes().isNotEmpty()) break
                }
                moved -> {
                    val key = stacks.withIndex().first { (s, st) -> st.toList() != before[s] }.value.lastOrNull()
                    settle()
                    if (key != null && seen.add(texts().take(10))) {
                        val where = page(route(key.javaClass))
                        if (depth < 1) explore(where, depth + 1)
                    }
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
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        File(out, "android.json").save(JSONObject()
            .put("name", context.applicationInfo.loadLabel(context.packageManager).toString())
            .put("version", info.versionName.orEmpty()).toString())
        setView(sizes.first(), false)
        page("/")
        seen += texts().take(10)

        val keys = navKeys()
        val stacks = backStacks()
        check(stacks.isNotEmpty()) { "No active Navigation 3 back stack found" }
        log("${keys.size} keys, ${stacks.size} back stacks")

        // Open each key straight away: push it on the stack that is on screen.
        for (k in keys) {
            val key = runCatching { k.getField("INSTANCE").get(null) }.getOrNull() ?: continue
            val home = texts()
            val stack = stacks.firstOrNull { st -> st.add(key); compose.waitForIdle(); (texts() != home).also { if (!it) st.removeAt(st.lastIndex) } }
            if (stack == null) continue
            settle()
            if (seen.add(texts().take(10))) page(route(k))
            stack.removeAt(stack.lastIndex)
            settle()
        }

        explore("/", 0)
        scenario.close()
        scenario = ActivityScenario.launch(intent)
        val home = pages.getValue("/").getJSONArray("shots")
        for (view in sizes.drop(1)) {
            setView(view, false)
            home.put(shot(view))
        }
        setView(sizes.first(), true)
        home.put(shot())
        for ((route, record) in pages) {
            record.put("done", true)
            savePage(route)
        }
        scenario.close()
        log("${pages.size} pages, $shots pictures")
    }

    private fun setView(view: String, dark: Boolean) {
        val (w, h, scale) = view.split("x")
        val night = if (dark) "night" else "notnight"
        RuntimeEnvironment.setQualifiers("w${w}dp-h${h}dp-$night-xhdpi")
        RuntimeEnvironment.setFontScale(scale.toFloat())
        scenario.recreate()
    }
}
