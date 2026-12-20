# SyncTheater — Architectural Roadmap

## Active Track: Native SyncTheater (UDP Unicast + Opus + Native Low-Latency Audio)
Because browser audio pipelines (Android ~128 ms HAL + WebRTC NetEQ jitter buffering + `getDisplayMedia` tab limits) cannot achieve tight multi-room sync for system-wide audio, the primary track is **Native SyncTheater**:
- **Host:** macOS Core Audio Process Tap (Phase N2) → Windows WASAPI Loopback (Phase N4).
- **Clients:** Native Android app using **C++ NDK + Google Oboe (`AAudio` low-latency)** + **`libopus`**.
- **Transport:** **UDP Unicast** (one-to-one packets to each registered node's `IP:port`) + **10 ms Opus** frames.
  - *Why UDP Unicast over Multicast:* Consumer Wi-Fi routers and mobile hotspots frequently throttle, DTIM-delay, or drop multicast packets (`224.0.0.x`). Unicast uses normal 802.11 MCS rates and delivers predictable sub-10 ms local latency.

---

## Strict Operating Rules
1. **Plan First, Code Second:** Keep `ROADMAP.md` and `PROGRESS_LOG.md` updated before writing application code.
2. **Explain Every Decision:** Explain *what* is built, *why* (including rejected alternatives), and *how* to verify locally before/after each step.
3. **Mandatory Change Log:** Append a structured entry to `PROGRESS_LOG.md` after every completed step or fix.
4. **One Step at a Time:** Complete one phase/step, update `PROGRESS_LOG.md`, explain how to test, and wait for user confirmation before proceeding.

---

## Native Track Phased Plan

### Phase N0: Workspace, Protocol & Registration/Heartbeat *(Completed)*
- Define the native monorepo layout (`native/protocol/`, `native/host-mac/`, `native/client-android/`, `native/host-win/`).
- Design the canonical 28-byte little-endian binary UDP packet header (`sync_packet.h`) shared by Swift host and Android C++ NDK client.
- Implement UDP Unicast client registration (`REGISTER` / `REGISTER_ACK`), `HEARTBEAT` keep-alive (2s interval, 6s eviction timeout), and graceful `UNREGISTER`.

### Phase N1: UDP Clock Sync & Timed Pulse Test *(Completed)*
- Implement NTP-style `SYNC_PING` / `SYNC_PONG` burst over UDP (trimmed top-30% RTT outliers, median clock offset against Host monotonic microsecond clock).
- Implement a timed `TEST_TONE` UDP Unicast trigger (`targetPlayTimeUs = hostNowUs + 300_000`) played on both Host and Android client via native low-latency audio (`AAudio` on Android, `AVAudioEngine` on macOS).
- **Acceptance Gate:** Laptop and Android phone emit one clean, zero-echo pulse before moving to audio streaming.

### Phase N2: System Audio Capture + 10 ms Opus + Oboe/AAudio Low-Latency Playback *(Completed)*
- Capture macOS system/app audio cleanly via **Core Audio Process Tap** (`AudioHardwareCreateProcessTap`), muting/aligning local Host output (**Host-as-a-Node**).
- Encode 10 ms stereo Opus frames (`libopus`), stamp each packet with `targetPlayTimeUs`, and fan out via UDP Unicast to all registered nodes.
- Decode Opus in Android C++ NDK and render directly inside Oboe's high-priority audio callback ring buffer with continuous drift correction (`< 2 ms` ignore, micro-resampling/nudging for `2–15 ms`, hard resync for `> 15 ms`).

### Phase N3: Spatial Home Theater & Per-Device Calibration *(Implemented — Pending Acoustic Verification)*
- Add per-node spatial channel roles (`FULL`, `LEFT`, `RIGHT`, `REAR-LEFT`, `REAR-RIGHT`), per-device gain/volume, optional 220 Hz 2nd-order Butterworth high-pass EQ for phone speakers, and per-device hardware latency offset calibration (`SYNC_PKT_DEVICE_CONFIG` pushed from Host + on-device `-150..+150 ms` Android fine-tune slider).

### Phase N4: Windows WASAPI Loopback & Polish *(Next Up)*
- Add Windows Host capture via **WASAPI Loopback** (`native/host-win`) implementing the exact same `sync_packet.h` UDP Unicast + Opus protocol.
- Add automatic network/sleep recovery, clean node timeout/reconnection UX, and packaging polish.

---

## Historical Archive: Web MVP Track (Completed Phases 0–4)
Preserved in `shared/`, `server/`, and `client/` for reference:
- **Phase 0:** npm workspaces monorepo, LAN IP auto-detection, Host QR code, Guest reachability check.
- **Phase 1:** WebSocket `SYNC_PING`/`SYNC_PONG` clock sync + Web Audio Metronome Beep test.
- **Phase 2:** HTTP MP3/WAV upload/download + `AudioBuffer` scheduled playback + 5s `playbackRate` drift correction.
- **Phase 3:** `ChannelSplitterNode -> GainNode -> BiquadFilterNode` Spatial Home Theater console.
- **Phase 4:** Live browser tab streaming via P2P WebRTC (`RTCPeerConnection`, Opus SDP tuning, Host `DelayNode`, ICE diagnostics).
