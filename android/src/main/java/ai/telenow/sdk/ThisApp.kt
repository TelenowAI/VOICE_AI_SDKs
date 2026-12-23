/** Which app this is, for the list of connected apps that the owner of the agent sees. The same in all our packages. */
package ai.telenow.sdk

import android.content.Context

/** As the server takes it (`app` of `init-web-call`). The name is the one under the icon, in the user's language. */
internal fun thisApp(context: Context): Map<String, String>? = runCatching {
    val packages = context.packageManager
    listOfNotNull(
        "platform" to "android",
        "id" to context.packageName,
        "name" to context.applicationInfo.loadLabel(packages).toString(),
        packages.getPackageInfo(context.packageName, 0).versionName?.let { "version" to it },
    ).toMap()
}.getOrNull()
