/** What `src/index.ts` asks of an Android phone: its microphone and its loudspeaker (`Sound.kt`). */
package ai.telenow.rn

import android.util.Base64
import com.facebook.react.bridge.ReactApplicationContext
import com.facebook.react.bridge.ReactContextBaseJavaModule
import com.facebook.react.bridge.ReactMethod
import com.facebook.react.modules.core.DeviceEventManagerModule

class TelenowAudioModule(private val app: ReactApplicationContext) : ReactContextBaseJavaModule(app) {
  private val sound = Sound(app)

  override fun getName() = "TelenowAudio"

  /** `thisApp` of `src/index.ts`. */
  override fun getConstants(): Map<String, Any> = thisApp(app)?.let { mapOf("app" to it) } ?: emptyMap()

  /** The app is loaded anew. */
  override fun invalidate() {
    sound.stop()
    super.invalidate()
  }

  @ReactMethod
  fun startPlayback(rate: Int) {
    sound.stop()
    try {
      sound.play(rate)
    } catch (why: RuntimeException) {
      fails(why)
    }
  }

  @ReactMethod
  fun startCapture(rate: Int, echoCancellation: Boolean, noiseSuppression: Boolean, autoGainControl: Boolean) {
    sound.muted = false
    try {
      sound.listen(rate, Cleaning(echoCancellation, noiseSuppression, autoGainControl)) { bytes ->
        tell("TelenowMicFrame", Base64.encodeToString(bytes, Base64.NO_WRAP))
      }
    } catch (why: NoMicrophone) {
      fails(why)
    } catch (why: RuntimeException) {
      fails(why)
    }
  }

  private fun fails(why: Exception) {
    sound.stop()
    tell("TelenowAudioError", why.message ?: why.toString())
  }

  private fun tell(event: String, body: String) {
    if (app.hasActiveReactInstance()) app.getJSModule(DeviceEventManagerModule.RCTDeviceEventEmitter::class.java).emit(event, body)
  }

  /** `index.ts` has brought the voice to the rate of `startPlayback`. */
  @ReactMethod
  fun playPcm(b64: String, @Suppress("UNUSED_PARAMETER") rate: Int) = sound.say(Base64.decode(b64, Base64.DEFAULT))

  /** The user interrupts. */
  @ReactMethod fun clearPlayback() = sound.hush()

  @ReactMethod fun setMuted(muted: Boolean) {
    sound.muted = muted
  }

  @ReactMethod fun stop() = sound.stop()

  // React Native's `NativeEventEmitter` wants these two.
  @ReactMethod fun addListener(@Suppress("UNUSED_PARAMETER") eventName: String) = Unit

  @ReactMethod fun removeListeners(@Suppress("UNUSED_PARAMETER") count: Int) = Unit
}
