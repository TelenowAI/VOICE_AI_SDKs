/**
 * The microphone and the loudspeaker of one call. It moves samples (16 bit, one channel, low byte first) and knows neither
 * the server nor who made it. The same file is in the Android SDK, the React Native SDK and the Flutter package.
 */
package ai.telenow.flutter

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.AudioEffect
import android.media.audiofx.AutomaticGainControl
import android.media.audiofx.NoiseSuppressor
import android.os.Build
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/** What the phone may do with the voice of the user before it is sent. */
internal data class Cleaning(val echo: Boolean = true, val noise: Boolean = true, val loudness: Boolean = true)

/** Why there is no sound from the user: said to the app, for its developer. */
internal class NoMicrophone(why: String) : Exception(why)

internal class Sound(private val context: Context) {
  @Volatile var muted = false

  @Volatile private var playing = false
  @Volatile private var listening = false

  /** Counts the times the agent was interrupted: what was to be said before is not said any more. */
  @Volatile private var hushes = 0
  private val toSay = LinkedBlockingQueue<ByteArray>()
  private var track: AudioTrack? = null
  private var record: AudioRecord? = null
  private var speaker: Thread? = null
  private var ear: Thread? = null

  /** Held with the microphone they belong to: a phone has only a few. */
  private val effects = mutableListOf<AudioEffect>()
  private val way = Way(context)

  /** From now on the agent can be heard. */
  fun play(rate: Int) {
    if (playing) return
    way.take()
    val least = AudioTrack.getMinBufferSize(rate, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT)
    val made = AudioTrack.Builder()
      .setAudioAttributes(VOICE)
      .setAudioFormat(
        AudioFormat.Builder()
          .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
          .setSampleRate(rate)
          .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
          .build(),
      )
      .setBufferSizeInBytes(least * 2)
      .setTransferMode(AudioTrack.MODE_STREAM)
      .build()
    track = made
    made.play()
    playing = true
    // On a thread of its own: `write` waits until there is room, and the app must not.
    speaker = thread(name = "telenow-speaker") {
      while (playing) {
        val pcm = toSay.poll(100, TimeUnit.MILLISECONDS) ?: continue
        val turn = hushes
        var at = 0
        while (playing && turn == hushes && at < pcm.size) {
          val written = made.write(pcm, at, minOf(SLICE, pcm.size - at))
          if (written <= 0) break
          at += written
        }
      }
    }
  }

  /** From now on the user is heard, 20 ms at a time, on a thread of its own. */
  fun listen(rate: Int, cleaning: Cleaning = Cleaning(), heard: (ByteArray) -> Unit) {
    if (listening) return
    if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
      throw NoMicrophone("The app may not use the microphone (RECORD_AUDIO). The user can allow it in the settings of the phone.")
    }
    val frame = rate / 50
    val least = AudioRecord.getMinBufferSize(rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
    val made = try {
      AudioRecord(MediaRecorder.AudioSource.VOICE_COMMUNICATION, rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(least, frame * 2) * 2)
    } catch (_: IllegalArgumentException) {
      throw NoMicrophone("The microphone does not work with $rate Hz.")
    }
    // Another app has it, or the phone will not: reading would give nothing for ever, and the call would seem to work.
    if (made.state != AudioRecord.STATE_INITIALIZED) {
      made.release()
      throw NoMicrophone("The microphone cannot be used now.")
    }
    clean(made.audioSessionId, cleaning)
    record = made
    made.startRecording()
    listening = true
    ear = thread(name = "telenow-ear") {
      val samples = ShortArray(frame)
      while (listening) {
        val count = made.read(samples, 0, frame)
        if (count < 0) break
        if (count == 0 || muted) continue
        val bytes = ByteArray(count * 2)
        for (i in 0 until count) {
          val sample = samples[i].toInt()
          bytes[i * 2] = sample.toByte()
          bytes[i * 2 + 1] = (sample shr 8).toByte()
        }
        heard(bytes)
      }
    }
  }

  fun say(pcm: ByteArray) {
    if (playing) toSay.add(pcm)
  }

  /** The user interrupts: at once, and nothing more of it. */
  fun hush() {
    hushes++
    toSay.clear()
    track?.run {
      pause()
      flush()
      play()
    }
  }

  fun stop() {
    playing = false
    listening = false
    hushes++
    toSay.clear()
    // Both threads are out of the track and the record before those are given back.
    runCatching { track?.pause() }
    runCatching { record?.stop() }
    speaker?.join(500)
    ear?.join(500)
    effects.forEach { runCatching { it.release() } }
    effects.clear()
    record?.release()
    track?.release()
    speaker = null
    ear = null
    record = null
    track = null
    way.giveBack()
  }

  /**
   * `VOICE_COMMUNICATION` asks for these, but some phones do not do it, and then the agent hears itself and answers itself.
   * `create` gives nothing where a phone has none, as an emulator.
   */
  private fun clean(session: Int, cleaning: Cleaning) {
    fun add(one: AudioEffect?, on: Boolean) {
      if (one == null) return
      runCatching { one.enabled = on }
      effects.add(one)
    }
    if (AcousticEchoCanceler.isAvailable()) add(AcousticEchoCanceler.create(session), cleaning.echo)
    if (NoiseSuppressor.isAvailable()) add(NoiseSuppressor.create(session), cleaning.noise)
    if (AutomaticGainControl.isAvailable()) add(AutomaticGainControl.create(session), cleaning.loudness)
  }
}

/** 40 ms at 24 kHz: this long an interruption waits at most. */
private const val SLICE = 1920

private val VOICE: AudioAttributes = AudioAttributes.Builder()
  .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
  .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
  .build()

/**
 * Where the agent is heard: in what the user wears or has plugged in, else from the loudspeaker. A phone would take the
 * small one at the ear, but the user of an app looks at the screen. Other apps are asked to be quiet meanwhile.
 */
private class Way(context: Context) {
  private val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
  private var focus: AudioFocusRequest? = null
  private var mode = AudioManager.MODE_NORMAL
  private var wasLoud = false
  private var taken = false
  private var bluetooth = false

  @Suppress("DEPRECATION")
  fun take() {
    if (taken) return
    taken = true
    mode = audio.mode
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
      focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT).setAudioAttributes(VOICE).build().also { audio.requestAudioFocus(it) }
    }
    audio.mode = AudioManager.MODE_IN_COMMUNICATION
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
      val all = audio.availableCommunicationDevices
      (all.firstOrNull { it.type in WORN } ?: all.firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER })?.let { audio.setCommunicationDevice(it) }
      return
    }
    val all = audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
    wasLoud = audio.isSpeakerphoneOn
    if (all.any { it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO }) {
      bluetooth = true
      audio.startBluetoothSco()
      audio.isBluetoothScoOn = true
    } else if (all.none { it.type in WORN }) {
      audio.isSpeakerphoneOn = true
    }
  }

  @Suppress("DEPRECATION")
  fun giveBack() {
    if (!taken) return
    taken = false
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
      audio.clearCommunicationDevice()
    } else {
      if (bluetooth) {
        audio.isBluetoothScoOn = false
        audio.stopBluetoothSco()
        bluetooth = false
      }
      audio.isSpeakerphoneOn = wasLoud
    }
    audio.mode = mode
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) focus?.let { audio.abandonAudioFocusRequest(it) }
    focus = null
  }

  private companion object {
    val WORN = setOf(
      AudioDeviceInfo.TYPE_WIRED_HEADSET,
      AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
      AudioDeviceInfo.TYPE_USB_HEADSET,
      AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
      AudioDeviceInfo.TYPE_BLE_HEADSET,
      AudioDeviceInfo.TYPE_HEARING_AID,
    )
  }
}
