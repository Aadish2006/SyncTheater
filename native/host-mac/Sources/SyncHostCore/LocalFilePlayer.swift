import AVFoundation
import Foundation

public struct MacMusicQueueState: Sendable, Equatable {
  public var isPlaying: Bool = false
  public var isPaused: Bool = false
  public var currentTitle: String = ""
  public var queueIndex: Int = 0
  public var queueCount: Int = 0
  public var positionSec: Double = 0
  public var durationSec: Double = 0
  public var error: String? = nil

  public init() {}
}

/// Decodes local audio files (MP3, WAV, M4A, FLAC, AIFF) on macOS using AVAudioFile +
/// AVAudioConverter to 48 kHz interleaved stereo Float32, pacing 10 ms Opus frames to
/// all connected speakers and the Mac Host-as-a-Node ring buffer.
public final class LocalFilePlayer: @unchecked Sendable {
  private let server: UdpHostServer
  private let hostOutput: HostTonePlayer
  private let encoder: OpusStreamEncoder
  private let onState: @Sendable (MacMusicQueueState) -> Void

  private let lock = NSLock()
  private var queue: [URL] = []
  private var currentIndex: Int = 0
  private var running = false
  private var paused = false
  private var seekTargetSec: Double? = nil
  private var jumpTargetIndex: Int? = nil
  private var workerThread: Thread?
  private var seq: UInt32 = 1
  private var leadTimeUs: Int64 = 150_000

  public init(
    server: UdpHostServer,
    hostOutput: HostTonePlayer,
    onState: @escaping @Sendable (MacMusicQueueState) -> Void
  ) throws {
    self.server = server
    self.hostOutput = hostOutput
    self.encoder = try OpusStreamEncoder(bitrateBps: 128_000)
    self.onState = onState
  }

  public var isActive: Bool {
    lock.lock()
    defer { lock.unlock() }
    return running
  }

  public func setLeadTimeMs(_ ms: Int64) {
    lock.lock()
    leadTimeUs = max(40, min(400, ms)) * 1_000
    lock.unlock()
  }

  public func startQueue(_ urls: [URL], startAt index: Int = 0) {
    guard !urls.isEmpty else { return }
    stop()

    lock.lock()
    queue = urls
    currentIndex = max(0, min(index, urls.count - 1))
    running = true
    paused = false
    seekTargetSec = nil
    jumpTargetIndex = nil
    encoder.reset()
    lock.unlock()

    hostOutput.clearLiveBuffer()
    server.setLiveStreaming(true)

    let thread = Thread { [weak self] in
      self?.runQueueLoop()
    }
    thread.name = "synctheater.mac.music.queue"
    thread.qualityOfService = .userInteractive
    lock.lock()
    workerThread = thread
    lock.unlock()
    thread.start()
  }

  public func togglePause() {
    lock.lock()
    guard running else { lock.unlock(); return }
    paused.toggle()
    let isP = paused
    let idx = currentIndex
    let cnt = queue.count
    let title = idx < cnt ? queue[idx].lastPathComponent : ""
    lock.unlock()
    var st = MacMusicQueueState()
    st.isPlaying = !isP
    st.isPaused = isP
    st.currentTitle = title
    st.queueIndex = idx
    st.queueCount = cnt
    onState(st)
  }

  public func nextTrack() {
    lock.lock()
    guard running, !queue.isEmpty else { lock.unlock(); return }
    jumpTargetIndex = (currentIndex + 1) % queue.count
    paused = false
    lock.unlock()
  }

  public func previousTrack() {
    lock.lock()
    guard running, !queue.isEmpty else { lock.unlock(); return }
    jumpTargetIndex = (currentIndex - 1 + queue.count) % queue.count
    paused = false
    lock.unlock()
  }

  public func playIndex(_ index: Int) {
    lock.lock()
    guard running, index >= 0, index < queue.count else { lock.unlock(); return }
    jumpTargetIndex = index
    paused = false
    lock.unlock()
  }

  public func seek(to sec: Double) {
    lock.lock()
    guard running else { lock.unlock(); return }
    seekTargetSec = max(0, sec)
    lock.unlock()
  }

  public func stop() {
    lock.lock()
    let wasRunning = running
    running = false
    let thread = workerThread
    workerThread = nil
    lock.unlock()

    if let thread {
      while !thread.isFinished {
        usleep(5_000)
      }
    }
    if wasRunning {
      server.setLiveStreaming(false)
      hostOutput.clearLiveBuffer()
      onState(MacMusicQueueState())
    }
  }

  private func runQueueLoop() {
    let targetFormat = AVAudioFormat(
      commonFormat: .pcmFormatFloat32,
      sampleRate: 48_000,
      channels: 2,
      interleaved: false
    )!

    while true {
      lock.lock()
      let active = running
      let idx = currentIndex
      let urls = queue
      jumpTargetIndex = nil
      lock.unlock()

      if !active || urls.isEmpty || idx >= urls.count { break }
      let url = urls[idx]

      do {
        let file = try AVAudioFile(forReading: url)
        let srcFormat = file.processingFormat
        let totalFrames = file.length
        let durationSec = Double(totalFrames) / max(1.0, srcFormat.sampleRate)

        guard let converter = AVAudioConverter(from: srcFormat, to: targetFormat) else {
          throw NSError(domain: "SyncTheater", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unsupported audio format"])
        }

        let inCap: AVAudioFrameCount = 2048
        let ratio = 48_000.0 / max(1.0, srcFormat.sampleRate)
        let outCap = AVAudioFrameCount(Double(inCap) * ratio) + 64
        guard let inBuf = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: inCap),
              let outBuf = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCap) else {
          break
        }

        var nextFrameClockUs = MonotonicClock.nowUs()
        var lastUiUs: Int64 = 0
        var nextStampUs: Int64? = nil
        var trackFinished = false

        var initState = MacMusicQueueState()
        initState.isPlaying = true
        initState.currentTitle = url.lastPathComponent
        initState.queueIndex = idx
        initState.queueCount = urls.count
        initState.durationSec = durationSec
        onState(initState)

        while !trackFinished {
          lock.lock()
          let stillRunning = running
          let isPaused = paused
          let reqSeek = seekTargetSec
          seekTargetSec = nil
          let reqJump = jumpTargetIndex
          let curLead = leadTimeUs
          lock.unlock()

          if !stillRunning { break }
          if let reqJump {
            lock.lock()
            currentIndex = reqJump
            lock.unlock()
            break
          }

          if isPaused {
            usleep(25_000)
            nextFrameClockUs = MonotonicClock.nowUs()
            nextStampUs = nil
            continue
          }

          if let reqSeek {
            let targetFrame = AVAudioFramePosition(reqSeek * srcFormat.sampleRate)
            file.framePosition = max(0, min(totalFrames, targetFrame))
            converter.reset()
            nextFrameClockUs = MonotonicClock.nowUs()
            nextStampUs = nil
          }

          inBuf.frameLength = 0
          do {
            try file.read(into: inBuf, frameCount: inCap)
          } catch {
            trackFinished = true
            break
          }

          if inBuf.frameLength == 0 {
            trackFinished = true
            break
          }

          outBuf.frameLength = 0
          var didProvide = false
          var convErr: NSError?
          converter.convert(to: outBuf, error: &convErr) { _, outStatus in
            if didProvide {
              outStatus.pointee = .noDataNow
              return nil
            }
            didProvide = true
            outStatus.pointee = .haveData
            return inBuf
          }

          let outFrames = Int(outBuf.frameLength)
          if outFrames > 0, let chData = outBuf.floatChannelData {
            var interleaved = [Float](repeating: 0, count: outFrames * 2)
            let lPtr = chData[0]
            let rPtr = outBuf.format.channelCount > 1 ? chData[1] : chData[0]
            for i in 0 ..< outFrames {
              interleaved[i * 2] = lPtr[i]
              interleaved[i * 2 + 1] = rPtr[i]
            }

            let chunks = interleaved.withUnsafeBufferPointer { ptr in
              encoder.pushAudio(interleavedStereo: ptr.baseAddress!, frameCount: outFrames, inputSampleRate: 48_000)
            }

            for chunk in chunks {
              let nowUs = MonotonicClock.nowUs()
              let waitUs = nextFrameClockUs - nowUs
              if waitUs > 1_500 {
                usleep(useconds_t(waitUs))
              } else if waitUs < -60_000 {
                nextFrameClockUs = nowUs
              }
              nextFrameClockUs += 10_000

              let stampNow = MonotonicClock.nowUs()
              if nextStampUs == nil || abs((stampNow + curLead) - nextStampUs!) > 80_000 {
                nextStampUs = stampNow + curLead
              }
              let stamp = nextStampUs!
              nextStampUs = stamp + 10_000

              lock.lock()
              let s = seq
              seq &+= 1
              lock.unlock()

              _ = server.broadcastOpusFrame(opusData: chunk.opus, targetPlayTimeUs: stamp, seq: s)
              hostOutput.enqueueLiveFrame(interleavedStereo48k: chunk.pcm48k, targetPlayTimeUs: stamp)
            }
          }

          let uiNow = MonotonicClock.nowUs()
          if uiNow - lastUiUs >= 350_000 {
            lastUiUs = uiNow
            let posSec = Double(file.framePosition) / max(1.0, srcFormat.sampleRate)
            var st = MacMusicQueueState()
            st.isPlaying = true
            st.currentTitle = url.lastPathComponent
            st.queueIndex = idx
            st.queueCount = urls.count
            st.positionSec = posSec
            st.durationSec = durationSec
            onState(st)
          }
        }

        if trackFinished {
          lock.lock()
          if jumpTargetIndex == nil {
            currentIndex = (idx + 1) % urls.count
          }
          lock.unlock()
        }
      } catch {
        var errState = MacMusicQueueState()
        errState.error = error.localizedDescription
        onState(errState)
        lock.lock()
        if urls.count > 1 {
          currentIndex = (idx + 1) % urls.count
        } else {
          running = false
        }
        lock.unlock()
      }
    }
  }
}
