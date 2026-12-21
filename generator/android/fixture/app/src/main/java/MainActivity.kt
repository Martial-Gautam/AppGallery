package checks.routes

import android.app.Application
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.navigation.compose.*
import dagger.hilt.android.AndroidEntryPoint
import dagger.hilt.android.HiltAndroidApp
import javax.inject.Inject
import java.net.URL
import java.util.concurrent.FutureTask
import org.json.JSONArray

@HiltAndroidApp class RoutesApp : Application()
class Catalog @Inject constructor() {
    val item = "42"

    fun library(): String {
        val base = System.getenv("SCREENWALK_SUPABASE_URL") ?: return "Library"
        val request = FutureTask {
            val url = URL("$base/rest/v1/books?select=id,authors(name)")
            JSONArray(url.readText())
        }
        Thread(request).start()
        val books = request.get()
        if (books.length() == 0) return "No books"
        check(books.length() == 3 && books.getJSONObject(0).getJSONObject("authors").getString("name") == "Ada")
        return "3 books by Ada"
    }
}

@AndroidEntryPoint
class MainActivity : ComponentActivity() {
    @Inject lateinit var catalog: Catalog

    @OptIn(ExperimentalMaterial3Api::class)
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            val nav = rememberNavController()
            NavHost(nav, startDestination = "home") {
                composable("home") {
                    var sheet by remember { mutableStateOf(false) }
                    Column {
                        Button(onClick = { sheet = true }) { Text("Options") }
                        Button(onClick = { nav.navigate("item/${catalog.item}") }) { Text("Open") }
                    }
                    if (sheet) ModalBottomSheet(onDismissRequest = { sheet = false }) { Text("Filter options") }
                }
                composable("item/{itemId}") {
                    Text(if (it.arguments?.getString("itemId") == catalog.item) "Article" else "Not found")
                }
                composable("private") { LaunchedEffect(Unit) { nav.navigate("home") } }
                composable("book/{bookId}") {
                    Text(if (it.arguments?.getString("bookId") == catalog.item) "Book" else "Not found")
                }
                composable("absent") { Text("Item not found") }
                composable("library") { Text(remember { catalog.library() }) }
                composable("unknown/{id}") { Text("Not found") }
            }
        }
    }
}
