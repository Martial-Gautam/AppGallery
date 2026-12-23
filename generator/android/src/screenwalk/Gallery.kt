// JUnitCore runs this inside the offline capture namespace.
package screenwalk

import android.app.Activity
import android.graphics.BitmapFactory
import android.view.View
import android.view.ViewGroup
import androidx.compose.runtime.tooling.CompositionData
import androidx.compose.runtime.tooling.CompositionGroup
import androidx.compose.ui.platform.isDebugInspectorInfoEnabled
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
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
import java.nio.file.Files
import java.nio.file.StandardCopyOption

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w412dp-h915dp-xhdpi")
class Gallery {
    @get:Rule val compose = createEmptyComposeRule()
    private val out = File(requireNotNull(System.getenv("OUT")))
    private val empty = System.getenv("SCREENWALK_STATE") == "empty"
    private val records = File(out, if (empty) "empty" else "full").apply { mkdirs() }
    private val pages = linkedMapOf<String, JSONObject>()
    private val sizes = requireNotNull(System.getenv("SIZES")).split(" ")
    private val born = System.currentTimeMillis()
    private lateinit var scenario: ActivityScenario<Activity>
    private data class Visit(val key: Any, val content: List<String>)
    private val seen = mutableSetOf<Visit>()
    private val navigation = JSONObject()
    private val missed = JSONArray()
    private lateinit var intent: android.content.Intent
    private data class Replay(val taps: List<Int>, val detail: Visit, val dialog: Boolean)
    private var example: Replay? = null

    private fun log(s: String) = println("[${System.currentTimeMillis() - born} ms] $s")

    private var shots = 0
    private var reused = 0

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

    // Coil 2 decodes on worker threads outside Compose's idle tracking.
    // Wait only for active painters, then advance the virtual fade-in clock.
    private val painterState by lazy {
        runCatching { Class.forName("coil.compose.AsyncImagePainter").getMethod("getState") }.getOrNull()
    }

    private fun settleImages() {
        val getter = painterState ?: return
        val painters = remembered().filter { getter.declaringClass.isInstance(it) }
        if (painters.isEmpty()) return
        val end = System.nanoTime() + 3_000_000_000L
        fun pending() = painters.count {
            getter.invoke(it)?.javaClass?.simpleName == "Loading"
        }
        while (pending() > 0 && System.nanoTime() < end) {
            Thread.sleep(80)
            org.robolectric.shadows.ShadowLooper.idleMainLooper()
            compose.waitForIdle()
        }
        // Coil starts its crossfade on the first draw and measures Android
        // uptime. Advancing only Compose's frame clock leaves a blank image.
        scenario.onActivity { activity ->
            val root = activity.window.decorView
            val bitmap = android.graphics.Bitmap.createBitmap(root.width, root.height, android.graphics.Bitmap.Config.ARGB_8888)
            try {
                root.draw(android.graphics.Canvas(bitmap))
            } finally {
                bitmap.recycle()
            }
        }
        org.robolectric.shadows.ShadowLooper.idleMainLooper(400, java.util.concurrent.TimeUnit.MILLISECONDS)
        compose.waitForIdle()
    }

    @OptIn(com.github.takahirom.roborazzi.ExperimentalRoborazziApi::class)
    private fun shot(view: String = sizes.first(), destination: String? = null): JSONObject {
        settle()
        settleImages()
        check(compose.onAllNodes(loading, useUnmergedTree = true).fetchSemanticsNodes().isEmpty()) {
            "Screen still loading after five seconds"
        }
        val file = File(records, "shot-${++shots}.png")
        if (!empty && destination != null && destination != "/") {
            val old = File(out, "previous/${file.name}")
            if (old.isFile) {
                val cached = runCatching {
                    val record = JSONObject(File(old.path + ".json").readText())
                    val shot = record.getJSONObject("shot")
                    val mode = RuntimeEnvironment.getApplication().resources.configuration.uiMode
                    val night = mode and android.content.res.Configuration.UI_MODE_NIGHT_MASK ==
                        android.content.res.Configuration.UI_MODE_NIGHT_YES
                    check(record.getString("route") == destination && shot.getString("view") == view)
                    check(shot.getString("theme") == (if (night) "Dark" else "Light"))
                    check(record.getJSONArray("texts").toString() == JSONArray(texts()).toString())
                    old.copyTo(file, overwrite = true)
                    shot
                }.getOrNull()
                if (cached != null) {
                    reused++
                    return cached
                }
            }
        }
        captureScreenRoboImage(file.path)
        // Robolectric's decodeFile can require reflective access to JDK file
        // descriptors. Let Kotlin read the file and decode only the PNG bytes.
        val png = file.readBytes()
        val image = checkNotNull(BitmapFactory.decodeByteArray(png, 0, png.size)) { "Failed to decode capture" }
        val colors = mutableSetOf<Int>()
        var light = 0L
        var count = 0
        for (y in 0 until image.height step 23) for (x in 0 until image.width step 17) {
            val pixel = image.getPixel(x, y)
            colors.add(pixel)
            light += (pixel shr 16 and 255) + (pixel shr 8 and 255) + (pixel and 255)
            count++
        }
        image.recycle()
        val config = RuntimeEnvironment.getApplication().resources.configuration
        val dark = config.uiMode and android.content.res.Configuration.UI_MODE_NIGHT_MASK ==
            android.content.res.Configuration.UI_MODE_NIGHT_YES
        return JSONObject().put("file", file.name).put("view", view)
            .put("theme", if (dark) "Dark" else "Light")
            .put("colors", colors.size).put("bright", light / (765.0 * count))
            .put("errors", JSONArray()).put("errorWidgets", 0)
    }

    private var customPages = 0

    internal fun capture(route: String) {
        require(route.matches(Regex("/[A-Za-z0-9_-]{1,64}")) && route != "/root" && route !in pages) {
            "Expected a unique single-segment scenario route: $route"
        }
        require(customPages < 24) { "At most 24 scenario pages are supported" }
        page(route)
        customPages++
    }

    private fun page(base: String): String {
        var route = base
        var n = 1
        while (route in pages) route = "$base-${++n}"
        pages[route] = JSONObject().put("schemaVersion", 1).put("path", route)
            .put("target", route).put("landed", route).put("home", "/").put("reached", true)
            .put("shots", JSONArray().put(shot(destination = route))).put("texts", JSONArray(texts()))
            .put("popups", JSONArray()).put("done", false)
        savePage(route)
        if (!empty) File(out, "paths.txt").save(pages.keys.joinToString("\n"))
        return route
    }

    private fun savePage(route: String) {
        val slug = if (route == "/") "root" else route.drop(1)
        File(records, "$slug.json").save(pages.getValue(route).toString())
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
        val identities = java.util.Collections.newSetFromMap(java.util.IdentityHashMap<Any, Boolean>())
        val found = mutableListOf<Any>()
        fun walk(g: CompositionGroup) {
            g.data.forEach { d -> if (d != null && identities.add(d)) found += d }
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

    private fun overlay(): String? {
        val dismiss = SemanticsMatcher.keyIsDefined(SemanticsActions.Dismiss)
        val pane = SemanticsMatcher.keyIsDefined(SemanticsProperties.PaneTitle)
        fun has(matcher: SemanticsMatcher) = compose.onAllNodes(matcher, useUnmergedTree = true)
            .fetchSemanticsNodes().isNotEmpty()
        return when {
            has(isDialog()) && has(dismiss) && has(pane) -> "BottomSheet"
            has(isDialog()) -> "Dialog"
            else -> null
        }
    }

    private fun popup(name: String, index: Int, kind: String) {
        val image = shot()
        pages.getValue(name).getJSONArray("popups").put(JSONObject()
            .put("id", "dialog$index").put("name", kind).put("page", false)
            .put("places", JSONArray()).put("texts", JSONArray(texts()))
            .put("shots", JSONArray().put(image)))
        savePage(name)
    }

    /** Parameterized destinations are reached with arguments from actual taps. */
    private fun explore(name: String, taps: List<Int>, parent: Visit? = null) {
        val n = compose.onAllNodes(hasClickAction()).fetchSemanticsNodes().size
        log("$name: $n controls")
        val stacks = backStacks()
        fun restore(before: List<List<Any>>) = stacks.forEachIndexed { s, st -> if (st.toList() != before[s]) { st.clear(); st.addAll(before[s]) } }
        for (i in 0 until minOf(n, 30)) {
            val before = stacks.map { it.toList() }
            if (!tap(i)) continue
            val dialog = overlay()
            val moved = stacks.map { it.toList() } != before
            when {
                dialog != null -> {
                    if (parent != null && example?.dialog != true) example = Replay(taps + i, parent, true)
                    popup(name, i, dialog)
                    back()
                    restore(before)
                    compose.waitForIdle()
                    // Do not keep tapping underneath a modal that refused Back.
                    if (overlay() != null) break
                }
                moved -> {
                    settle()
                    val key = stacks.withIndex().firstOrNull { (s, st) ->
                        st.size > before[s].size || (st.size == before[s].size && st.toList() != before[s])
                    }?.value?.lastOrNull()
                    val visit = key?.let { Visit(it, texts()) }
                    if (key != null && visit != null && !missingContent() &&
                        seen.none { it.key.javaClass == key.javaClass && it.content == visit.content } &&
                        seen.add(visit)) {
                        val where = page(route(key.javaClass))
                        if (example == null) example = Replay(taps + i, visit, false)
                        if (taps.isEmpty()) explore(where, taps + i, visit)
                    }
                    restore(before); settle()
                }
            }
            compose.waitForIdle()
        }
    }

    private fun restart() {
        scenario.close()
        setView(sizes.first(), false, fresh = true)
        settle()
    }

    private fun tap(index: Int): Boolean {
        val nodes = compose.onAllNodes(hasClickAction())
        if (index >= nodes.fetchSemanticsNodes().size) return false
        if (runCatching { nodes[index].performClick() }.isFailure) return false
        compose.waitForIdle()
        return true
    }

    private fun miss(path: String, reason: String) {
        missed.put(JSONObject().put("screen", path).put("reason", reason))
    }

    private fun missingContent() = texts().any {
        it.trim().matches(Regex("(?i)(?:[\\w -]+ )?not found[.!]?|404"))
    }

    private fun navigation3(stacks: List<MutableList<Any>>) {
        val keys = navKeys()
        navigation.put("adapter", "navigation3").put("destinations", keys.size)
        log("${keys.size} keys, ${stacks.size} back stacks")
        val initial = texts()
        stacks.mapNotNull { it.lastOrNull() }.forEach { seen.add(Visit(it, initial)) }
        for (k in keys) {
            val key = runCatching { k.getField("INSTANCE").get(null) }.getOrNull() ?: continue
            val home = texts()
            val stack = stacks.firstOrNull { st ->
                st.add(key)
                compose.waitForIdle()
                (texts() != home).also { if (!it) st.removeAt(st.lastIndex) }
            } ?: continue
            try {
                settle()
                if (texts() != home && seen.add(Visit(key, texts()))) page(route(k))
            } finally {
                stack.removeAt(stack.lastIndex)
                settle()
            }
        }
        explore("/", emptyList())
        val replay = example ?: return
        restart()
        val detail = if (replay.dialog) replay.taps.dropLast(1) else replay.taps
        val matched = detail.all { tap(it).also { settle() } } &&
            backStacks().any { it.lastOrNull() == replay.detail.key } &&
            texts() == replay.detail.content && !missingContent()
        navigation.put("detailReplayed", matched)
        if (replay.dialog) {
            val opened = matched && tap(replay.taps.last()) &&
                compose.onAllNodes(isDialog()).fetchSemanticsNodes().isNotEmpty()
            navigation.put("dialogReplayed", opened)
        }
    }

    private fun graphs() = ComposeGraph.find(remembered())

    private fun open(destination: ComposeGraph.Destination, args: android.os.Bundle?, sample: String? = null): String? {
        val graph = graphs().firstOrNull { g -> g.destinations().any { it.id == destination.id } }
            ?: return "Graph unavailable after restart"
        var accepted = false
        scenario.onActivity { accepted = runCatching { graph.open(destination.id, args, sample) }.isSuccess }
        if (!accepted) return "Navigation rejected"
        settle()
        return when {
            graph.current != destination.id -> "Redirected"
            missingContent() -> "Missing data"
            compose.onAllNodes(loading, useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() -> "Still loading"
            else -> null
        }
    }

    private fun composeRoutes() {
        val controllers = graphs()
        check(controllers.isNotEmpty()) { "No active Navigation 3 stack or Navigation Compose controller" }
        val start = controllers.mapNotNull { it.current }.toSet()
        val destinations = controllers.flatMap { it.destinations() }.distinctBy { it.id }
        navigation.put("adapter", "compose").put("destinations", destinations.size)
            .put("controllers", controllers.size)
        log("${controllers.size} controllers, ${destinations.size} destinations")

        // The app knows valid identifiers. Observe a successful tap, then verify
        // its arguments can reopen the same screen from a fresh launcher.
        val pending = destinations.filter { it.id !in start && it.required }.associateBy { it.id }.toMutableMap()
        val count = compose.onAllNodes(hasClickAction()).fetchSemanticsNodes().size
        for (i in 0 until minOf(24, count)) {
            if (pending.isEmpty() && i >= 3) break
            val before = graphs()
            if (!tap(i)) continue
            settle()
            overlay()?.let { popup("/", i, it) }
            val changed = before.firstOrNull { it.current in pending }
            val target = pending[changed?.current]
            if (changed != null && target != null && !missingContent()) {
                val args = changed.arguments()
                val content = texts()
                restart()
                val failure = open(target, args)
                if (failure == null && content == texts()) {
                    page(target.path)
                    navigation.put("detailReplayed", true)
                    pending.remove(target.id)
                }
            }
            restart()
        }
        val file = File(out, "arguments.json")
        val fixtures = if (file.isFile) JSONObject(file.readText()) else JSONObject()
        for (dest in pending.values) {
            val values = fixtures.optJSONObject(dest.route)
            val sample = dest.sample(values)
            restart()
            val failure = if (sample == null) "No verified arguments" else open(dest, null, sample)
            if (failure != null) miss(dest.path, failure)
            else {
                page(dest.path)
                val source = if (values == null) "synthetic" else "fixtures"
                navigation.put(source, navigation.optInt(source) + 1)
            }
        }
        for (dest in destinations.filter { !it.required && it.id !in start }) {
            restart()
            val failure = open(dest, null)
            if (failure != null) miss(dest.path, failure) else page(dest.path)
        }
    }

    // Apps with local tab state have no navigation graph. Select only labelled
    // tabs and resolve the node again after every recomposition.
    private fun tabs() {
        val tab = SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab) and hasClickAction()
        fun label(node: androidx.compose.ui.semantics.SemanticsNode): String =
            node.config.getOrElse(SemanticsProperties.Text) { emptyList() }.joinToString(" ") { it.text }
                .ifBlank { node.config.getOrElse(SemanticsProperties.ContentDescription) { emptyList() }.joinToString(" ") }
        val nodes = compose.onAllNodes(tab).fetchSemanticsNodes()
        val names = nodes.map(::label)
        val home = nodes.singleOrNull { it.config.getOrElse(SemanticsProperties.Selected) { false } }
        check(home != null && names.none { it.isBlank() } && names.distinct().size == names.size) {
            "Expected uniquely labelled Compose tabs with one selection"
        }
        fun select(name: String): Boolean {
            val match = tab and SemanticsMatcher("tab label") { label(it) == name }
            val selected = match and SemanticsMatcher.expectValue(SemanticsProperties.Selected, true)
            if (compose.onAllNodes(selected).fetchSemanticsNodes().size == 1) return true
            if (compose.onAllNodes(match).fetchSemanticsNodes().size != 1) return false
            compose.onNode(match).performClick()
            settle()
            return compose.onAllNodes(selected).fetchSemanticsNodes().size == 1
        }
        navigation.put("adapter", "tabs").put("destinations", names.size)
        for ((i, name) in names.withIndex()) {
            if (name == label(home)) continue
            val slug = name.lowercase().replace(Regex("[^a-z0-9]+"), "-").trim('-').take(60)
            val path = "/" + slug.takeUnless { it.isBlank() || it == "root" }.orEmpty().ifEmpty { "tab-${i+1}" }
            if (i >= 12 || System.currentTimeMillis() - born > 120000) {
                miss(path, "Tab exploration limit")
                continue
            }
            if (select(name)) page(path) else miss(path, "Tab did not become selected")
            if (!select(label(home))) restart()
            check(select(label(home))) { "Could not restore initial tab" }
        }
    }

    // Robolectric may skip the AndroidX Startup provider. Respect apps with a
    // custom Configuration.Provider and avoid a compile-time Work dependency.
    private fun ensureWorkManager(context: android.content.Context) {
        val manager = try {
            Class.forName("androidx.work.WorkManager")
        } catch (_: ClassNotFoundException) {
            return
        }
        val contextType = android.content.Context::class.java
        try {
            manager.getMethod("getInstance", contextType).invoke(null, context)
        } catch (error: java.lang.reflect.InvocationTargetException) {
            if (error.cause !is IllegalStateException ||
                error.cause?.message?.contains("WorkManager is not initialized") != true) throw error
            val initializer = Class.forName("androidx.work.WorkManagerInitializer")
            initializer.getMethod("create", contextType).invoke(initializer.getConstructor().newInstance(), context)
        }
    }

    @Test fun gallery() {
        log("test started")
        isDebugInspectorInfoEnabled = true
        val context = ApplicationProvider.getApplicationContext<android.content.Context>()
        if (System.getenv("NAVIGATION") == "Compose tabs") ensureWorkManager(context)
        intent = context.packageManager.getLaunchIntentForPackage(context.packageName)!!
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        val metadata = JSONObject()
            .put("name", context.applicationInfo.loadLabel(context.packageManager).toString())
            .put("version", info.versionName.orEmpty())
        setView(sizes.first(), false, fresh = true)
        page("/")
        val stacks = backStacks()
        when {
            stacks.isNotEmpty() -> navigation3(stacks)
            System.getenv("NAVIGATION") == "Compose tabs" && graphs().isEmpty() -> tabs()
            else -> composeRoutes()
        }
        if (!empty) File(out, "android.json").save(metadata.put("navigation", navigation).put("missed", missed).toString())
        if (empty || System.getenv("CAPTURE_MODE") == "preview") {
            for ((route, record) in pages) {
                record.put("done", true)
                savePage(route)
            }
            scenario.close()
            return
        }
        val home = pages.getValue("/").getJSONArray("shots")
        scenario.close()
        var fresh = true
        for (view in sizes.drop(1)) {
            setView(view, false, fresh)
            fresh = false
            home.put(shot(view))
        }
        setView(sizes.first(), true, fresh)
        home.put(shot())
        if (System.getenv("SCREENWALK_SCENARIOS") == "true") {
            val flow = checkNotNull(scenarios) { "Missing Android scenario function" }
            restart()
            flow(this)
            check(customPages > 0) { "Android scenarios must capture at least one page" }
        }
        for ((route, record) in pages) {
            record.put("done", true)
            savePage(route)
        }
        scenario.close()
        if (reused > 0) File(out, "selective.json").save(JSONObject().put("reusedPictures", reused).toString())
        log("${pages.size} pages, $shots pictures")
    }

    // Preserve activity state across size changes unless recreation would
    // interrupt Coil's background decoders. Configure those views before launch.
    private fun setView(view: String, dark: Boolean, fresh: Boolean) {
        val asyncImages = painterState != null
        if (fresh && !asyncImages) scenario = ActivityScenario.launch(intent)
        if (!fresh && asyncImages) scenario.close()
        val (w, h, scale) = view.split("x")
        val night = if (dark) "night" else "notnight"
        RuntimeEnvironment.setQualifiers("w${w}dp-h${h}dp-$night-xhdpi")
        RuntimeEnvironment.setFontScale(scale.toFloat())
        if (asyncImages) scenario = ActivityScenario.launch(intent) else scenario.recreate()
    }
}
