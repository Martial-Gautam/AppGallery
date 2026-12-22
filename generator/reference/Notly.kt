package screenwalk

import android.content.Context
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ApplicationProvider
import app.notly.App
import app.notly.SavedItem
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking

// Compiled only for the pinned Notly checkout. Bypass the share pipeline so
// neither extraction nor remote classification is required to display a card.
internal val scenarios: (Gallery.() -> Unit)? = {
    val context = ApplicationProvider.getApplicationContext<Context>()
    val titles = listOf("Weekend train guide", "Balcony herbs", "Sketching with ink")
    runBlocking(Dispatchers.IO) {
        val dao = App.of(context).db.items()
        val now = System.currentTimeMillis()
        titles.forEachIndexed { index, title ->
            val url = "https://example.invalid/article/$index"
            val saved = now - (index + 1) * 86400000L
            dao.saveOrBump(SavedItem(
                id = "sample-$index", canonicalKey = url, originalUrl = url, originalText = url,
                platform = "web", contentType = "article", title = title, sourceChannel = "share",
                status = "ready", createdAt = saved, updatedAt = saved
            ), saved)
        }
    }
    val card = hasContentDescription(titles.first(), substring = true) and hasClickAction()
    val back = hasContentDescription("Back") and hasClickAction()
    fun awaitLibrary() {
        compose.waitUntil(timeoutMillis = 10000) {
            compose.onAllNodes(card).fetchSemanticsNodes().size == 1 &&
                compose.onAllNodes(hasText("3 saves")).fetchSemanticsNodes().isNotEmpty()
        }
    }
    awaitLibrary()
    capture("/library")
    compose.onNode(card).performClick()
    compose.waitUntil(timeoutMillis = 10000) {
        compose.onAllNodes(hasText(titles.first())).fetchSemanticsNodes().isNotEmpty() &&
            compose.onAllNodes(back).fetchSemanticsNodes().size == 1
    }
    capture("/detail")
    compose.onNode(back).performClick()
    awaitLibrary()
    compose.onNode(hasContentDescription("Settings") and hasClickAction()).performClick()
    compose.waitUntil(timeoutMillis = 10000) {
        compose.onAllNodes(hasText("Settings")).fetchSemanticsNodes().isNotEmpty()
    }
    capture("/settings")
    compose.onNode(back).performClick()
    awaitLibrary()
}
