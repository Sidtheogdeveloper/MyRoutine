package com.example.myroutine

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

class SetDictation(private val activity: MainActivity) : RecognitionListener {
    private var pending: MethodChannel.Result? = null
    private var recognizer: SpeechRecognizer? = null
    private val handler = Handler(Looper.getMainLooper())
    private val timeout = Runnable { fail() }

    fun start(result: MethodChannel.Result) {
        if (pending != null || Build.VERSION.SDK_INT < 31 ||
            !SpeechRecognizer.isOnDeviceRecognitionAvailable(activity)) {
            result.error("speech_unavailable", "On-device speech is unavailable.", null)
            return
        }
        pending = result
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 44)
        } else listen()
    }

    fun permission(granted: Boolean) {
        if (pending == null) return
        if (granted) listen() else fail()
    }

    private fun listen() {
        if (Build.VERSION.SDK_INT < 31) { fail(); return }
        try {
            recognizer = SpeechRecognizer.createOnDeviceSpeechRecognizer(activity).also {
                it.setRecognitionListener(this)
                it.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                    .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    .putExtra(RecognizerIntent.EXTRA_LANGUAGE, Locale.getDefault().toLanguageTag())
                    .putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                    .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1))
            }
            handler.postDelayed(timeout, 15000)
        } catch (_: Exception) { fail() }
    }

    private fun detach(): MethodChannel.Result? {
        handler.removeCallbacks(timeout)
        val reply = pending
        pending = null
        recognizer?.cancel()
        recognizer?.destroy()
        recognizer = null
        return reply
    }

    fun cancel() { detach()?.success(null) }
    private fun fail() { detach()?.error("speech_unavailable", "On-device speech could not finish.", null) }
    override fun onResults(results: Bundle?) {
        val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
        if (text.isNullOrBlank()) fail() else detach()?.success(text)
    }
    override fun onError(error: Int) = fail()
    override fun onReadyForSpeech(params: Bundle?) {}
    override fun onBeginningOfSpeech() {}
    override fun onRmsChanged(rmsdB: Float) {}
    override fun onBufferReceived(buffer: ByteArray?) {}
    override fun onEndOfSpeech() {}
    override fun onPartialResults(partialResults: Bundle?) {}
    override fun onEvent(eventType: Int, params: Bundle?) {}
}
