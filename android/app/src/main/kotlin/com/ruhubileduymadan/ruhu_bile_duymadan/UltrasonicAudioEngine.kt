package com.ruhubileduymadan.ruhu_bile_duymadan

import android.annotation.SuppressLint
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.Looper
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max

/**
 * 48 kHz mono PCM16 ham mikrofon kaydı ve hoparlör oynatım motoru.
 *
 * Yüksek frekanslı (18000 Hz / 19500 Hz) sinyallerin işletim sistemi DSP
 * filtreleri tarafından bastırılmaması için öncelikle UNPROCESSED, desteklenmezse
 * VOICE_RECOGNITION, son çare olarak MIC kaynağını kullanır.
 */
class UltrasonicAudioEngine(
    private val onPcmChunk: (ByteArray) -> Unit,
    private val onError: (String) -> Unit
) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val isRecording = AtomicBoolean(false)
    private val isPlaying = AtomicBoolean(false)

    @Volatile
    private var audioRecord: AudioRecord? = null
    private var recordThread: Thread? = null

    @Volatile
    private var activeTrack: AudioTrack? = null

    @SuppressLint("MissingPermission")
    fun startListening(sampleRate: Int = DEFAULT_SAMPLE_RATE): Boolean {
        if (isRecording.get()) return true

        val channelConfig = AudioFormat.CHANNEL_IN_MONO
        val encoding = AudioFormat.ENCODING_PCM_16BIT
        val minBuf = AudioRecord.getMinBufferSize(sampleRate, channelConfig, encoding)
        if (minBuf <= 0) {
            onError("Mikrofon tampon boyutu alınamadı ($minBuf).")
            return false
        }
        val bufferSize = max(minBuf * 2, CHUNK_BYTES * 2)

        val candidates = buildList {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                add(MediaRecorder.AudioSource.UNPROCESSED)
            }
            add(MediaRecorder.AudioSource.VOICE_RECOGNITION)
            add(MediaRecorder.AudioSource.MIC)
        }

        var recorder: AudioRecord? = null
        for (source in candidates) {
            try {
                val candidate = AudioRecord(source, sampleRate, channelConfig, encoding, bufferSize)
                if (candidate.state == AudioRecord.STATE_INITIALIZED) {
                    recorder = candidate
                    break
                } else {
                    candidate.release()
                }
            } catch (_: Throwable) {
                // Bir sonraki mikrofon kaynağını dene.
            }
        }

        if (recorder == null) {
            onError("48 kHz mikrofon başlatılamadı.")
            return false
        }

        audioRecord = recorder
        isRecording.set(true)

        return try {
            recorder.startRecording()
            recordThread = Thread({
                val readBuffer = ByteArray(CHUNK_BYTES)
                while (isRecording.get()) {
                    val read = recorder.read(readBuffer, 0, readBuffer.size)
                    if (read > 0) {
                        val copy = readBuffer.copyOf(read)
                        mainHandler.post { onPcmChunk(copy) }
                    } else if (read == AudioRecord.ERROR_INVALID_OPERATION ||
                        read == AudioRecord.ERROR_BAD_VALUE
                    ) {
                        mainHandler.post { onError("Mikrofon okuma hatası ($read).") }
                        break
                    }
                }
            }, "UltrasonicRecordThread").apply {
                priority = Thread.MAX_PRIORITY
                start()
            }
            true
        } catch (t: Throwable) {
            stopListening()
            onError("Mikrofon başlatılırken hata oluştu: ${t.message}")
            false
        }
    }

    fun stopListening() {
        isRecording.set(false)
        val thread = recordThread
        recordThread = null
        val recorder = audioRecord
        audioRecord = null

        try {
            recorder?.stop()
        } catch (_: Throwable) {
        }

        if (thread != null && thread != Thread.currentThread()) {
            try {
                thread.join(300)
            } catch (_: InterruptedException) {
            }
        }

        try {
            recorder?.release()
        } catch (_: Throwable) {
        }
    }

    fun playPcm(
        pcmBytes: ByteArray,
        sampleRate: Int,
        onComplete: (Result<Unit>) -> Unit
    ) {
        if (pcmBytes.isEmpty()) {
            mainHandler.post { onComplete(Result.success(Unit)) }
            return
        }

        Thread({
            isPlaying.set(true)
            var track: AudioTrack? = null
            try {
                val channelConfig = AudioFormat.CHANNEL_OUT_MONO
                val encoding = AudioFormat.ENCODING_PCM_16BIT
                val minBuf = AudioTrack.getMinBufferSize(sampleRate, channelConfig, encoding)
                if (minBuf <= 0) {
                    throw IllegalStateException("Hoparlör tampon boyutu geçersiz ($minBuf).")
                }

                val attributes = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()

                val format = AudioFormat.Builder()
                    .setEncoding(encoding)
                    .setSampleRate(sampleRate)
                    .setChannelMask(channelConfig)
                    .build()

                val bufferSize = max(minBuf * 2, 8192)
                track = AudioTrack.Builder()
                    .setAudioAttributes(attributes)
                    .setAudioFormat(format)
                    .setBufferSizeInBytes(bufferSize)
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .build()

                activeTrack = track
                track.play()

                var offset = 0
                while (offset < pcmBytes.size && isPlaying.get()) {
                    val toWrite = minOf(4096, pcmBytes.size - offset)
                    val written = track.write(pcmBytes, offset, toWrite)
                    if (written < 0) {
                        throw IllegalStateException("Hoparlör yazma hatası ($written).")
                    }
                    offset += written
                }

                // Donanım tamponunun tamamen boşalmasını bekle.
                val totalSamples = pcmBytes.size / 2
                val waitStart = System.currentTimeMillis()
                val maxWaitMs = (totalSamples * 1000L / sampleRate) + 300L
                while (isPlaying.get() &&
                    track.playbackHeadPosition < totalSamples &&
                    (System.currentTimeMillis() - waitStart) < maxWaitMs
                ) {
                    Thread.sleep(15)
                }

                // Ekstra güvenlik payı: akustik kuyruğun hoparlörden çıkmasını sağla.
                Thread.sleep(40)
                mainHandler.post { onComplete(Result.success(Unit)) }
            } catch (t: Throwable) {
                mainHandler.post { onComplete(Result.failure(t)) }
            } finally {
                isPlaying.set(false)
                activeTrack = null
                try {
                    track?.stop()
                } catch (_: Throwable) {
                }
                try {
                    track?.release()
                } catch (_: Throwable) {
                }
            }
        }, "UltrasonicPlayThread").start()
    }

    fun release() {
        isPlaying.set(false)
        stopListening()
        try {
            activeTrack?.stop()
            activeTrack?.release()
        } catch (_: Throwable) {
        }
        activeTrack = null
    }

    companion object {
        const val DEFAULT_SAMPLE_RATE = 48000
        private const val CHUNK_BYTES = 4096 // ~42 ms @ 48 kHz mono PCM16
    }
}
