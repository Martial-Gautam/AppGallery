package screenwalk

import android.os.Bundle
import android.net.Uri
import org.json.JSONObject

// This harness also compiles in Navigation 3 apps with no NavController dependency.
// Only the public Navigation Compose API is called, when present on the classpath.
internal class ComposeGraph private constructor(private val controller: Any) {
    private fun Any.get(name: String) = javaClass.getMethod("get$name").invoke(this)
    private fun Any.id() = get("Id") as Int
    val current get() = controller.get("CurrentDestination")?.id()

    data class Destination(val id: Int, val route: String, val required: Boolean) {
        fun sample(values: JSONObject?): String? {
            val pattern = Regex("\\{([^}]+)}")
            if (!pattern.containsMatchIn(route)) return null
            return pattern.replace(route) {
                Uri.encode(values?.optString(it.groupValues[1], "1") ?: "1")
            }
        }
        val path: String get() {
            val literal = route.substringBefore('?').split('/').filterNot { it.startsWith('{') }
                .joinToString("-") { it.substringAfterLast('.') }
                .replace(Regex("([a-z])([A-Z])"), "$1-$2").lowercase()
                .replace(Regex("[^a-z0-9_-]+"), "-").trim('-')
            return "/" + if (literal.isBlank() || literal == "root") "screen" else literal
        }
    }

    fun destinations(): List<Destination> = buildList {
        fun visit(node: Any) {
            if (node is Iterable<*>) {
                node.filterNotNull().forEach(::visit)
                return
            }
            val route = node.get("Route") as? String ?: return
            val args = node.get("Arguments") as Map<*, *>
            // String placeholders without an explicit navArgument are absent
            // from getArguments(), but navigating by ID still needs the value.
            val implicit = Regex("\\{([^}]+)}").findAll(route.substringBefore('?'))
                .any { it.groupValues[1] !in args }
            val required = implicit || args.values.filterNotNull().any { arg ->
                arg.javaClass.getMethod("isNullable").invoke(arg) == false &&
                    arg.javaClass.getMethod("isDefaultValuePresent").invoke(arg) == false
            }
            add(Destination(node.id(), route, required))
        }
        visit(requireNotNull(controller.get("Graph")))
    }

    fun arguments(): Bundle? = (controller.get("CurrentBackStackEntry")?.get("Arguments") as? Bundle)?.let { Bundle(it) }

    fun open(id: Int, arguments: Bundle?, sample: String?) {
        if (sample != null) {
            controller.javaClass.getMethod("navigate", String::class.java).invoke(controller, sample)
        } else {
            controller.javaClass.getMethod("navigate", Int::class.javaPrimitiveType, Bundle::class.java)
                .invoke(controller, id, arguments)
        }
    }

    companion object {
        fun find(values: List<Any>): List<ComposeGraph> {
            val type = runCatching { Class.forName("androidx.navigation.NavController") }.getOrNull()
                ?: return emptyList()
            return values.filter { type.isInstance(it) }.distinct().map(::ComposeGraph)
                .filter { it.current != null }
        }
    }
}
