package com.dodroide.app.voice

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/**
 * Native offline TTS (`android.speech.tts.TextToSpeech`) and offline STT fallback
 * (`android.speech.SpeechRecognizer`) bridge with AudioFocus guard (Features C & D).
 */
class VoicePlugin(private val activity: Activity) :
    MethodChannel.MethodCallHandler, TextToSpeech.OnInitListener {
    companion object {
        const val CHANNEL_NAME = "com.dodroide.app/voice"
    }

    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var speechRecognizer: SpeechRecognizer? = null
    private var focusRequest: AudioFocusRequest? = null
    private val audioManager by lazy {
        activity.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    }

    @Volatile
    var pausedForCall: Boolean = false
        private set

    private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        when (change) {
            AudioManager.AUDIOFOCUS_LOSS,
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                pausedForCall = true
                tts?.stop()
                speechRecognizer?.cancel()
            }
            AudioManager.AUDIOFOCUS_GAIN -> {
                pausedForCall = false
            }
        }
    }

    private fun isInCallMode(): Boolean {
        val mode = audioManager.mode
        return mode == AudioManager.MODE_IN_CALL ||
            mode == AudioManager.MODE_IN_COMMUNICATION ||
            mode == AudioManager.MODE_RINGTONE
    }

    private fun requestFocus(): Boolean {
        if (isInCallMode()) {
            pausedForCall = true
            return false
        }
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ASSISTANT)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                )
                .setOnAudioFocusChangeListener(focusListener)
                .build()
            focusRequest = req
            audioManager.requestAudioFocus(req) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        } else {
            @Suppress("DEPRECATION")
            audioManager.requestAudioFocus(
                focusListener,
                AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE
            ) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        }
    }

    private fun abandonFocus() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            focusRequest?.let { audioManager.abandonAudioFocusRequest(it) }
            focusRequest = null
        } else {
            @Suppress("DEPRECATION")
            audioManager.abandonAudioFocus(focusListener)
        }
    }

    override fun onInit(status: Int) {
        ttsReady = status == TextToSpeech.SUCCESS
        if (ttsReady) {
            val bn = Locale("bn", "BD")
            val res = tts?.isLanguageAvailable(bn) ?: TextToSpeech.LANG_NOT_SUPPORTED
            if (res >= TextToSpeech.LANG_AVAILABLE) {
                tts?.language = bn
            } else {
                tts?.language = Locale.US
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "speak" -> {
                val text = call.argument<String>("text") ?: ""
                if (tts == null) {
                    tts = TextToSpeech(activity.applicationContext, this)
                }
                if (ttsReady && text.isNotBlank()) {
                    tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "dd_voice_reply")
                }
                result.success(ttsReady)
            }
            "stopSpeaking" -> {
                tts?.stop()
                result.success(true)
            }
            "isPausedForCall" -> {
                result.success(pausedForCall || isInCallMode())
            }
            "listenOffline" -> {
                activity.runOnUiThread {
                    if (!requestFocus()) {
                        result.success("")
                        return@runOnUiThread
                    }
                    if (!SpeechRecognizer.isRecognitionAvailable(activity)) {
                        abandonFocus()
                        result.success("")
                        return@runOnUiThread
                    }
                    var replied = false
                    fun replyOnce(value: String) {
                        if (replied) return
                        replied = true
                        abandonFocus()
                        result.success(value)
                    }
                    try {
                        speechRecognizer?.destroy()
                        val sr = SpeechRecognizer.createSpeechRecognizer(activity)
                        speechRecognizer = sr
                        sr.setRecognitionListener(object : RecognitionListener {
                            override fun onReadyForSpeech(params: Bundle?) {}
                            override fun onBeginningOfSpeech() {}
                            override fun onRmsChanged(rmsdB: Float) {}
                            override fun onBufferReceived(buffer: ByteArray?) {}
                            override fun onEndOfSpeech() {}
                            override fun onPartialResults(partialResults: Bundle?) {}
                            override fun onEvent(eventType: Int, params: Bundle?) {}
                            override fun onError(error: Int) {
                                replyOnce("")
                            }
                            override fun onResults(results: Bundle?) {
                                val list = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                                replyOnce(list?.firstOrNull() ?: "")
                            }
                        })
                        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                            putExtra(
                                RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                                RecognizerIntent.LANGUAGE_MODEL_FREE_FORM
                            )
                            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, false)
                        }
                        sr.startListening(intent)
                    } catch (_: Exception) {
                        replyOnce("")
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    fun dispose() {
        tts?.stop()
        tts?.shutdown()
        tts = null
        speechRecognizer?.destroy()
        speechRecognizer = null
    }
}
