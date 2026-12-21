// Downloads the Android jar Robolectric will run the app on, while the network
// is still there: the pictures are made offline. Run from the module folder.
package screenwalk

import java.io.File
import java.nio.file.Files
import java.util.Properties
import kotlin.system.exitProcess
import org.robolectric.internal.dependency.MavenDependencyResolver
import org.robolectric.plugins.DefaultSdkProvider

fun main(args: Array<String>) {
    // The Maven resolver leaves non-daemon download workers running on a cache miss.
    try {
        fetch(File(args.single()))
    } catch (e: Exception) {
        e.printStackTrace()
        exitProcess(1)
    }
    exitProcess(0)
}

private fun fetch(directory: File) {
    val config = Properties().apply {
        load(ClassLoader.getSystemResourceAsStream("com/android/tools/test_config.properties"))
    }
    val manifest = File(config.getProperty("android_merged_manifest")).readText()
    val target = requireNotNull(Regex("targetSdkVersion=\"(\\d+)\"").find(manifest)) {
        "Missing numeric targetSdkVersion in the unit test manifest"
    }.groupValues[1].toInt()
    val sdk = DefaultSdkProvider(MavenDependencyResolver()).sdks
        .filter { it.isKnown && it.apiLevel <= target }.maxOrNull()
        ?: error("No compatible Robolectric SDK for API $target")
    val jar = sdk.jarPath.toAbsolutePath()
    // The isolated JVM uses a local dependency directory, without Maven settings.
    val dir = directory.toPath()
    Files.createSymbolicLink(dir.resolve(jar.fileName), jar)
    println("Android ${sdk.androidVersion} (API ${sdk.apiLevel}) for targetSdk $target")
}
