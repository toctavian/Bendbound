package com.octavian.bendbound.auto

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener

internal class CarVoice(context: Context) {
    private val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val handler = Handler(Looper.getMainLooper())
    private val attributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
    private val listener = AudioManager.OnAudioFocusChangeListener { change ->
        if (change < 0) handler.post { stop() }
    }
    private val focus = if (Build.VERSION.SDK_INT >= 26)
        AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
            .setAudioAttributes(attributes).setOnAudioFocusChangeListener(listener).build() else null
    private var ready = false
    private var sequence = 0
    private var speaking: String? = null
    private val tts = TextToSpeech(context) { ready = it == TextToSpeech.SUCCESS }

    init {
        tts.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(id: String?) {}
            override fun onDone(id: String?) = finished(id)
            override fun onError(id: String?) = finished(id)
        })
    }
    private fun finished(id: String?) {
        handler.post { if (id != null && id == speaking) release() }
    }
    fun say(text: String): Boolean {
        if (!ready) return false
        val granted = if (Build.VERSION.SDK_INT >= 26 && focus != null) audio.requestAudioFocus(focus)
        else audio.requestAudioFocus(listener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
        if (granted != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return false
        val id = (++sequence).toString()
        speaking = id
        tts.setAudioAttributes(attributes)
        if (tts.speak(text, TextToSpeech.QUEUE_FLUSH, null, id) == TextToSpeech.SUCCESS) return true
        release()
        return false
    }
    private fun release() {
        if (speaking == null) return
        speaking = null
        if (Build.VERSION.SDK_INT >= 26 && focus != null) audio.abandonAudioFocusRequest(focus)
        else audio.abandonAudioFocus(listener)
    }
    fun stop() {
        if (speaking != null) { tts.stop(); release() }
    }
    fun close() { stop(); ready = false; tts.shutdown() }
}
