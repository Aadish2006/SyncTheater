package com.synctheater.client

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.projection.MediaProjection
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.provider.OpenableColumns
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.abs

/**
 * Captures live Android system/app playback audio via AudioPlaybackCapture (Android 10+)
 * as 48 kHz interleaved stereo 16-bit PCM frames (480 frames = 10 ms per read).
 */
class PlaybackAudioCapturer(
  private val onPcm48k: (ShortArray, Int) -> Unit,
  private val onSilenceWarning: (Boolean) -> Unit,
  private val onStoppedUnexpectedly: () -> Unit,
) {
  private var projection: MediaProjection? = null
  private var projectionCallback: MediaProjection.Callback? = null
  private var audioRecord: AudioRecord? = null
  private var workerThread: Thread? = null
  private val running = AtomicBoolean(false)

  @SuppressLint("MissingPermission")
  fun start(mediaProjection: MediaProjection): Boolean {
    stop()
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false

    val cb = object : MediaProjection.Callback() {
      override fun onStop() {
        if (running.getAndSet(false)) {
          onStoppedUnexpectedly()
        }
      }
    }
    runCatching {
      mediaProjection.registerCallback(cb, Handler(Looper.getMainLooper()))
    }
    projectionCallback = cb

    val config = AudioPlaybackCaptureConfiguration.Builder(mediaProjection)
      .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
      .addMatchingUsage(AudioAttributes.USAGE_GAME)
      .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
      // Prevent re-capturing SyncTheater's own Host-as-a-Node AAudio playback
      .excludeUid(Process.myUid())
      .build()

    val format = AudioFormat.Builder()
      .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
      .setSampleRate(48_000)
      .setChannelMask(AudioFormat.CHANNEL_IN_STEREO)
      .build()

    val minBuf = AudioRecord.getMinBufferSize(
      48_000,
      AudioFormat.CHANNEL_IN_STEREO,
      AudioFormat.ENCODING_PCM_16BIT,
    )
    val frameShorts = 480 * 2
    val bufBytes = maxOf(minBuf, frameShorts * 2 * 2)

    val rec = runCatching {
      AudioRecord.Builder()
        .setAudioFormat(format)
        .setBufferSizeInBytes(bufBytes)
        .setAudioPlaybackCaptureConfig(config)
        .build()
    }.getOrNull() ?: return false

    if (rec.state != AudioRecord.STATE_INITIALIZED) {
      rec.release()
      return false
    }

    projection = mediaProjection
    audioRecord = rec
    running.set(true)
    rec.startRecording()

    val thread = Thread {
      Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
      val buf = ShortArray(frameShorts)
      var silentFrames = 0
      var warnedSilence = false

      while (running.get()) {
        val read = rec.read(buf, 0, frameShorts, AudioRecord.READ_BLOCKING)
        if (read <= 0) {
          if (running.get()) {
            running.set(false)
            onStoppedUnexpectedly()
          }
          break
        }
        val frames = read / 2
        if (frames > 0) {
          var peak = 0
          for (i in 0 until frames * 2) {
            val v = abs(buf[i].toInt())
            if (v > peak) peak = v
          }
          if (peak < 8) {
            silentFrames += 1
            if (silentFrames >= 300 && !warnedSilence) {
              warnedSilence = true
              onSilenceWarning(true)
            }
          } else {
            silentFrames = 0
            if (warnedSilence) {
              warnedSilence = false
              onSilenceWarning(false)
            }
          }
          onPcm48k(buf, frames)
        }
      }
    }
    thread.name = "synctheater.android.capture"
    workerThread = thread
    thread.start()
    return true
  }

  fun stop() {
    running.set(false)
    runCatching { audioRecord?.stop() }
    runCatching { audioRecord?.release() }
    audioRecord = null
    runCatching { workerThread?.join(500) }
    workerThread = null
    projectionCallback?.let { cb ->
      runCatching { projection?.unregisterCallback(cb) }
    }
    projectionCallback = null
    runCatching { projection?.stop() }
    projection = null
    onSilenceWarning(false)
  }
}

data class LocalTrackState(
  val title: String = "",
  val durationSec: Double = 0.0,
  val positionSec: Double = 0.0,
  val isPlaying: Boolean = false,
  val error: String? = null,
)

/**
 * Decodes local MP3/WAV/M4A/FLAC files on Android (API 28+) using MediaExtractor + MediaCodec,
 * resamples to 48 kHz stereo PCM, and paces frames in real time into the UDP Host Opus encoder.
 */
class LocalFileAudioStreamer(
  private val context: Context,
  private val onPcm48k: (ShortArray, Int) -> Unit,
  private val onStateChanged: (LocalTrackState) -> Unit,
  private val onEnded: () -> Unit = {},
) {
  private val running = AtomicBoolean(false)
  private val paused = AtomicBoolean(false)
  private val seekTargetUs = AtomicLong(-1L)
  private var workerThread: Thread? = null
  private var currentTitle: String = ""
  private var durationUs: Long = 0L

  fun start(uri: Uri) {
    stop(notify = false)
    currentTitle = resolveDisplayName(uri)
    running.set(true)
    paused.set(false)
    seekTargetUs.set(-1L)

    onStateChanged(
      LocalTrackState(
        title = currentTitle,
        durationSec = 0.0,
        positionSec = 0.0,
        isPlaying = true,
      )
    )

    val thread = Thread {
      runDecodeLoop(uri)
    }
    thread.name = "synctheater.local.file.streamer"
    workerThread = thread
    thread.start()
  }

  fun setPaused(pause: Boolean) {
    paused.set(pause)
    onStateChanged(
      LocalTrackState(
        title = currentTitle,
        durationSec = durationUs / 1_000_000.0,
        positionSec = 0.0,
        isPlaying = running.get() && !pause,
      )
    )
  }

  fun seekToSec(sec: Double) {
    seekTargetUs.set((sec * 1_000_000.0).toLong().coerceAtLeast(0L))
  }

  fun stop(notify: Boolean = true) {
    running.set(false)
    runCatching { workerThread?.join(700) }
    workerThread = null
    if (notify) {
      onStateChanged(LocalTrackState())
    }
  }

  private fun resolveDisplayName(uri: Uri): String {
    runCatching {
      context.contentResolver.query(uri, null, null, null, null)?.use { c ->
        val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
        if (idx >= 0 && c.moveToFirst()) {
          return c.getString(idx) ?: "Audio Track"
        }
      }
    }
    return uri.lastPathSegment?.substringAfterLast('/') ?: "Audio Track"
  }

  private fun runDecodeLoop(uri: Uri) {
    val extractor = MediaExtractor()
    var codec: MediaCodec? = null

    try {
      extractor.setDataSource(context, uri, null)
      var trackIdx = -1
      var trackFormat: MediaFormat? = null
      for (i in 0 until extractor.trackCount) {
        val fmt = extractor.getTrackFormat(i)
        val mime = fmt.getString(MediaFormat.KEY_MIME).orEmpty()
        if (mime.startsWith("audio/")) {
          trackIdx = i
          trackFormat = fmt
          break
        }
      }

      if (trackIdx < 0 || trackFormat == null) {
        onStateChanged(LocalTrackState(title = currentTitle, error = "Unsupported audio track"))
        running.set(false)
        return
      }

      extractor.selectTrack(trackIdx)
      durationUs = if (trackFormat.containsKey(MediaFormat.KEY_DURATION)) {
        trackFormat.getLong(MediaFormat.KEY_DURATION)
      } else {
        0L
      }

      val mime = trackFormat.getString(MediaFormat.KEY_MIME)!!
      val dec = MediaCodec.createDecoderByType(mime)
      codec = dec
      dec.configure(trackFormat, null, null, 0)
      dec.start()

      var srcSampleRate = if (trackFormat.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
        trackFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
      } else {
        48_000
      }
      var srcChannels = if (trackFormat.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
        trackFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
      } else {
        2
      }

      val info = MediaCodec.BufferInfo()
      var inputDone = false
      var outputDone = false
      var lastPositionUiMs = 0L
      var nextFrameClockNs = System.nanoTime()
      var resampledCursor = 0.0
      val out48kChunk = ShortArray(480 * 2)
      var outChunkFill = 0

      onStateChanged(
        LocalTrackState(
          title = currentTitle,
          durationSec = durationUs / 1_000_000.0,
          positionSec = 0.0,
          isPlaying = true,
        )
      )

      while (running.get() && !outputDone) {
        if (paused.get()) {
          Thread.sleep(25)
          nextFrameClockNs = System.nanoTime()
          continue
        }

        val reqSeek = seekTargetUs.getAndSet(-1L)
        if (reqSeek >= 0L) {
          extractor.seekTo(reqSeek, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
          dec.flush()
          inputDone = false
          outChunkFill = 0
          resampledCursor = 0.0
          nextFrameClockNs = System.nanoTime()
        }

        if (!inputDone) {
          val inIdx = dec.dequeueInputBuffer(5000)
          if (inIdx >= 0) {
            val inBuf = dec.getInputBuffer(inIdx)!!
            val sampleSize = extractor.readSampleData(inBuf, 0)
            if (sampleSize < 0) {
              dec.queueInputBuffer(inIdx, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
              inputDone = true
            } else {
              val pts = extractor.sampleTime
              dec.queueInputBuffer(inIdx, 0, sampleSize, pts, 0)
              extractor.advance()
            }
          }
        }

        val outIdx = dec.dequeueOutputBuffer(info, 5000)
        if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
          val outFmt = dec.outputFormat
          if (outFmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
            srcSampleRate = outFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
          }
          if (outFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
            srcChannels = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
          }
        } else if (outIdx >= 0) {
          if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
            outputDone = true
          }

          val outBuf = dec.getOutputBuffer(outIdx)
          if (outBuf != null && info.size > 0) {
            outBuf.position(info.offset)
            outBuf.limit(info.offset + info.size)
            val shortBuf = outBuf.order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
            val totalShorts = shortBuf.remaining()
            val pcm = ShortArray(totalShorts)
            shortBuf.get(pcm)

            val ch = maxOf(1, srcChannels)
            val inFrames = pcm.size / ch
            if (inFrames > 0) {
              val step = srcSampleRate.toDouble() / 48_000.0
              var pos = resampledCursor
              while (pos < (inFrames - 1).toDouble() && running.get()) {
                val i0 = pos.toInt()
                val i1 = minOf(inFrames - 1, i0 + 1)
                val frac = pos - i0

                val l0 = pcm[i0 * ch].toDouble()
                val l1 = pcm[i1 * ch].toDouble()
                val r0 = pcm[i0 * ch + (if (ch > 1) 1 else 0)].toDouble()
                val r1 = pcm[i1 * ch + (if (ch > 1) 1 else 0)].toDouble()

                out48kChunk[outChunkFill * 2] = (l0 + (l1 - l0) * frac).toInt().coerceIn(-32768, 32767).toShort()
                out48kChunk[outChunkFill * 2 + 1] = (r0 + (r1 - r0) * frac).toInt().coerceIn(-32768, 32767).toShort()
                outChunkFill += 1

                if (outChunkFill == 480) {
                  val nowNs = System.nanoTime()
                  val waitNs = nextFrameClockNs - nowNs
                  if (waitNs > 1_000_000L) {
                    Thread.sleep(waitNs / 1_000_000L)
                  } else if (waitNs < -60_000_000L) {
                    nextFrameClockNs = nowNs
                  }
                  nextFrameClockNs += 10_000_000L
                  onPcm48k(out48kChunk, 480)
                  outChunkFill = 0
                }
                pos += step
              }
              resampledCursor = pos - (inFrames - 1).coerceAtLeast(0).toDouble()
              if (resampledCursor < 0.0) resampledCursor = 0.0
            }

            val nowMs = System.currentTimeMillis()
            if (nowMs - lastPositionUiMs >= 350L) {
              lastPositionUiMs = nowMs
              onStateChanged(
                LocalTrackState(
                  title = currentTitle,
                  durationSec = durationUs / 1_000_000.0,
                  positionSec = info.presentationTimeUs / 1_000_000.0,
                  isPlaying = true,
                )
              )
            }
          }
          dec.releaseOutputBuffer(outIdx, false)
        }
      }
    } catch (t: Throwable) {
      onStateChanged(
        LocalTrackState(
          title = currentTitle,
          error = t.message ?: "Failed to decode audio file",
        )
      )
    } finally {
      runCatching { codec?.stop() }
      runCatching { codec?.release() }
      runCatching { extractor.release() }
      val naturalEnd = running.get()
      running.set(false)
      onStateChanged(
        LocalTrackState(
          title = currentTitle,
          durationSec = durationUs / 1_000_000.0,
          positionSec = 0.0,
          isPlaying = false,
        )
      )
      if (naturalEnd) {
        onEnded()
      }
    }
  }
}
