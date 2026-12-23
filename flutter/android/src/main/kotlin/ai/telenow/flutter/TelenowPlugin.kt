/** What `telenow.dart` asks of an Android phone: its microphone and its loudspeaker (`Sound.kt`). */
package ai.telenow.flutter

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry

class TelenowPlugin :
  FlutterPlugin,
  ActivityAware,
  MethodChannel.MethodCallHandler,
  EventChannel.StreamHandler,
  PluginRegistry.RequestPermissionsResultListener {
  private var audio: MethodChannel? = null
  private var mic: EventChannel? = null
  private var sound: Sound? = null
  private var app: Context? = null
  private var heard: EventChannel.EventSink? = null
  private var activity: ActivityPluginBinding? = null

  /** What goes on once the user has said whether the app may use the microphone. */
  private var asked: (() -> Unit)? = null

  /** Flutter is spoken to from here only. */
  private val main = Handler(Looper.getMainLooper())

  override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    sound = Sound(binding.applicationContext)
    app = binding.applicationContext
    audio = MethodChannel(binding.binaryMessenger, "ai.telenow.sdk/audio").also { it.setMethodCallHandler(this) }
    mic = EventChannel(binding.binaryMessenger, "ai.telenow.sdk/mic").also { it.setStreamHandler(this) }
  }

  override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    audio?.setMethodCallHandler(null)
    mic?.setStreamHandler(null)
    sound?.stop()
    sound = null
    heard = null
  }

  override fun onAttachedToActivity(binding: ActivityPluginBinding) {
    activity = binding
    binding.addRequestPermissionsResultListener(this)
  }

  override fun onDetachedFromActivity() {
    activity?.removeRequestPermissionsResultListener(this)
    activity = null
  }

  override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)

  override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

  override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray): Boolean {
    if (requestCode != ASKS) return false
    asked?.invoke()
    asked = null
    return true
  }

  override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
    heard = events
  }

  override fun onCancel(arguments: Any?) {
    heard = null
  }

  override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
    val front = activity?.activity
    if (call.method == "startCapture" && front != null && front.checkSelfPermission(MICROPHONE) != PackageManager.PERMISSION_GRANTED) {
      asked = { answer(call, result) }
      return front.requestPermissions(arrayOf(MICROPHONE), ASKS)
    }
    answer(call, result)
  }

  private fun answer(call: MethodCall, result: MethodChannel.Result) {
    val sound = sound ?: return result.success(null)
    try {
      when (call.method) {
        "startPlayback" -> sound.play(call.argument<Int>("rate") ?: 24000)
        "startCapture" -> {
          sound.muted = false
          sound.listen(call.argument<Int>("rate") ?: 8000) { bytes -> main.post { heard?.success(bytes) } }
        }
        "playPcm" -> call.argument<ByteArray>("data")?.let(sound::say)
        "clearPlayback" -> sound.hush()
        "setMuted" -> sound.muted = call.arguments == true
        "stop" -> sound.stop()
        "thisApp" -> return result.success(app?.let(::thisApp))
        else -> return result.notImplemented()
      }
      result.success(null)
    } catch (why: NoMicrophone) {
      result.error("microphone", why.message, null)
    } catch (why: RuntimeException) {
      result.error("sound", why.message, null)
    }
  }

  private companion object {
    const val MICROPHONE = Manifest.permission.RECORD_AUDIO
    const val ASKS = 7353
  }
}
