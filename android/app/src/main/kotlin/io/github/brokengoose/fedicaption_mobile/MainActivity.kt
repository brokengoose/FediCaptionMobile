package io.github.brokengoose.fedicaption_mobile

import android.content.res.Configuration
import android.os.Build
import android.util.TypedValue
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val SYSTEM_COLORS_CHANNEL =
            "io.github.brokengoose.fedicaption/system_colors"
    }

    private var systemColorsChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        systemColorsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SYSTEM_COLORS_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getSystemColors" -> result.success(readSystemColors())
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        systemColorsChannel?.invokeMethod("systemColorsChanged", readSystemColors())
    }

    override fun onDestroy() {
        systemColorsChannel?.setMethodCallHandler(null)
        systemColorsChannel = null
        super.onDestroy()
    }

    private fun readSystemColors(): Map<String, Any>? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            return mapOf(
                "accentColor" to getColor(android.R.color.system_accent1_500),
                "secondaryAccentColor" to getColor(android.R.color.system_accent2_500),
                "lightScheme" to mapOf(
                    "primary" to getColor(android.R.color.system_accent1_600),
                    "onPrimary" to getColor(android.R.color.system_accent1_0),
                    "primaryContainer" to getColor(android.R.color.system_accent1_100),
                    "onPrimaryContainer" to getColor(android.R.color.system_accent1_900),
                    "secondary" to getColor(android.R.color.system_accent2_600),
                    "onSecondary" to getColor(android.R.color.system_accent2_0),
                    "surface" to getColor(android.R.color.system_neutral1_10),
                    "onSurface" to getColor(android.R.color.system_neutral1_900),
                    "surfaceContainerHighest" to getColor(android.R.color.system_neutral1_100),
                    "outline" to getColor(android.R.color.system_neutral2_500),
                    "cardBorder" to getColor(android.R.color.system_neutral2_200),
                    "subtleText" to getColor(android.R.color.system_neutral2_700),
                ),
                "darkScheme" to mapOf(
                    "primary" to getColor(android.R.color.system_accent1_200),
                    "onPrimary" to getColor(android.R.color.system_accent1_800),
                    "primaryContainer" to getColor(android.R.color.system_accent1_700),
                    "onPrimaryContainer" to getColor(android.R.color.system_accent1_100),
                    "secondary" to getColor(android.R.color.system_accent2_200),
                    "onSecondary" to getColor(android.R.color.system_accent2_800),
                    "surface" to getColor(android.R.color.system_neutral1_900),
                    "onSurface" to getColor(android.R.color.system_neutral1_100),
                    "surfaceContainerHighest" to getColor(android.R.color.system_neutral1_800),
                    "outline" to getColor(android.R.color.system_neutral2_400),
                    "cardBorder" to getColor(android.R.color.system_neutral2_700),
                    "subtleText" to getColor(android.R.color.system_neutral2_200),
                ),
            )
        }

        val typedValue = TypedValue()
        if (theme.resolveAttribute(android.R.attr.colorAccent, typedValue, true) &&
            typedValue.type in TypedValue.TYPE_FIRST_COLOR_INT..TypedValue.TYPE_LAST_COLOR_INT
        ) {
            return mapOf("accentColor" to typedValue.data)
        }
        return null
    }
}
