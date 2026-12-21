# SyncTheater — Progress Log

Every completed step or milestone is recorded here immediately after completion.

---

### [Step 0] - Project Brief, Roadmap & Phase 0 Plan (2026-12-16 14:00)
- **Goal:** Establish project tracking infrastructure (`ROADMAP.md` and `PROGRESS_LOG.md`) and define the Phase 0 monorepo architecture and implementation plan before scaffolding any code.
- **Files Created/Modified:**
  - `ROADMAP.md`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Adopted a strict plan-first workflow so architectural context (separated control/audio planes, NTP-style median clock sync, Web Audio scheduling, and modular post-MVP extension points) stays intact across every phase.
  - Proposed an npm workspaces monorepo (`shared/`, `server/`, `client/`) so WebSocket message schemas and timing constants are shared cleanly with zero runtime overhead.
- **How to Verify:** Inspect `ROADMAP.md` and `PROGRESS_LOG.md` in the project root to confirm the phased plan and tracking format match requirements.
- **Next Up:** Await user approval of the Phase 0 folder structure and implementation plan, then scaffold Phase 0 (`shared/`, `server/`, `client/`, LAN IP detection, and Host QR view).

### [Step 1] - Roadmap & Architecture Update (Laptop Host-as-a-Server + Android Host Future Track) (2026-12-16 14:14)
- **Goal:** Incorporate the "Host-as-a-Server" Laptop Host vision (including Phase 5 native OS capture + Opus encoding), transport-agnostic modularity rules, and the post-laptop Android Host expansion track (Phase 6+) into `ROADMAP.md` without skipping ahead of Phase 0.
- **Files Created/Modified:**
  - `ROADMAP.md`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Formalized the **Host-as-a-Node Rule** so the host laptop mutes direct OS playback during live streaming and plays through the exact same delayed sync buffer as guests to eliminate room echo.
  - Promoted native OS audio capture (macOS Core Audio Process Tap / Windows WASAPI Loopback) + Opus (~128kbps) compression to **Phase 5** as the final milestone of the Laptop Host track.
  - Added **Phase 6+: Android Host Expansion** (Path A: Pure Web via cloud signaling + WebRTC DataChannels; Path B: Hybrid Native Kotlin/Ktor host with `AudioPlaybackCapture`) and locked in the rule to keep `Engine.ts` and `Sync.ts` decoupled from WebSocket/HTTP transport so 100% of guest playback/sync logic is reusable later.
- **How to Verify:** Read `ROADMAP.md` (Sections 1, 2, 4, 5, and 6) and `PROGRESS_LOG.md` to confirm all rules, phases, and future tracks are accurately captured.
- **Next Up:** Resume **Phase 0** — awaiting user approval of the proposed Phase 0 folder structure (`shared/`, `server/`, `client/`) and implementation plan before scaffolding any files.

### [Step 2] - Phase 0 Implementation: Monorepo, LAN IP Auto-Detection & Host QR Console (2026-12-16 14:28)
- **Goal:** Scaffold the npm workspaces monorepo (`shared/`, `server/`, `client/`), auto-detect the host's LAN IPv4 address via Node `os`, expose it to the Host UI for QR code generation, and verify end-to-end HTTP + WebSocket reachability from a Guest page.
- **Files Created/Modified:**
  - `.gitignore`
  - `package.json`
  - `tsconfig.base.json`
  - `shared/package.json`
  - `shared/tsconfig.json`
  - `shared/src/index.ts`
  - `server/package.json`
  - `server/tsconfig.json`
  - `server/src/network.ts`
  - `server/src/index.ts`
  - `client/package.json`
  - `client/tsconfig.json`
  - `client/vite.config.ts`
  - `client/index.html`
  - `client/src/index.css`
  - `client/src/main.tsx`
  - `client/src/App.tsx`
  - `client/src/pages/HostPage.tsx`
  - `client/src/pages/GuestPage.tsx`
  - `ROADMAP.md`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Configured Vite (`--host 0.0.0.0 --port 5173`) to proxy `/api` and `/ws` to Express (`localhost:3001`) so mobile guests connect to a single host/port with zero CORS issues during development, while production Express serves `client/dist` directly on a single port.
  - Built interface scoring in `server/src/network.ts` to prefer physical Wi-Fi/Ethernet interfaces (`en0`, `en1`, `wlan*`, `eth*`) and RFC1918 private IPs while deprioritizing virtual/VPN interfaces (`utun*`, `bridge*`, `awdl*`, etc.), with a `HOST_IP` override and UI selector.
  - Mounted raw `ws` directly onto the Node `http.Server` at `/ws` so Phase 1 clock-sync pings inherit minimal framing overhead.
- **How to Verify:**
  - Run `npm run typecheck && npm run build` (must exit 0).
  - Run `npm run dev`, open `http://localhost:5173` on the laptop, and scan the QR code from a phone on the same Wi-Fi/hotspot to confirm `/guest` shows both `HTTP API (/api/health): OK` and `WebSocket (/ws): OK`.
- **Next Up:** Wait for user confirmation after testing Phase 0 on laptop + phone, then plan and implement **Phase 1: The Metronome Sync Test**.

### [Step 3] - Phase 1 Implementation: NTP Clock Sync Engine & Metronome Beep Test (2026-12-16 14:36)
- **Goal:** Build the WebSocket `SYNC_PING`/`SYNC_PONG` clock offset engine (15-ping burst, top 30% RTT outlier trim, median offset), a transport-agnostic Web Audio scheduler (`Engine.ts`), and the Host/Guest UI for the +600ms 1-second OscillatorNode beep test.
- **Files Created/Modified:**
  - `shared/src/index.ts`
  - `server/src/index.ts`
  - `client/src/core/Transport.ts`
  - `client/src/core/WebSocketTransport.ts`
  - `client/src/core/Sync.ts`
  - `client/src/core/Engine.ts`
  - `client/src/core/useSyncNode.ts`
  - `client/src/pages/HostPage.tsx`
  - `client/src/pages/GuestPage.tsx`
  - `ROADMAP.md`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Enforced the **Future-Proofing Rule**: `Sync.ts` (`ClockSyncEngine`) and `Engine.ts` (`AudioEngine`) have zero direct WebSocket or HTTP dependencies; all network I/O goes through `SyncTransport` (`Transport.ts`), allowing full reuse when WebRTC DataChannels are added in Phase 6+.
  - Used `performance.now()` on both server and clients for monotonic, sub-millisecond timing immune to OS wall-clock jumps, and had the server stamp `targetServerTime = performance.now() + 600` on `TRIGGER_BEEP` before broadcasting `PLAY_BEEP` to both Host and Guests (Host-as-a-Node).
  - Included a 1-sample silent buffer in `AudioEngine.unlock()` inside the user tap gesture so mobile Safari/Chrome reliably unlock `AudioContext`, and wrapped `navigator.wakeLock.request('screen')` safely so HTTP LAN sessions degrade gracefully without breaking audio.
- **How to Verify:**
  - Automated: `npm run typecheck && npm run build` passes; `computeMedianOffset` outlier test and WS `SYNC_PING`/`SYNC_PONG` + `PLAY_BEEP` broadcast check pass.
  - Physical Acoustic Test: Run `npm run dev`, open `http://localhost:5173` on laptop, scan QR code on phone, tap **Tap to Join & Unlock Audio** on phone, then click **Trigger 1s Sync Beep** on laptop. Laptop and phone should emit a single clean 1-second 880 Hz beep with zero echo.
- **Next Up:** Wait for user confirmation of the acoustic laptop + phone Metronome Beep test before planning and starting **Phase 2: Synchronized File Playback**.

### [Step 4] - Phase 1 Latency Fix: Hardware Latency Compensation, Keep-Alive HAL & Manual Fine-Tune (2026-12-16 15:48)
- **Goal:** Eliminate the audible echo/delay observed between laptop and phone during Phase 1 testing.
- **Files Created/Modified:**
  - `client/src/core/Sync.ts`
  - `client/src/core/Engine.ts`
  - `client/src/core/useSyncNode.ts`
  - `client/src/pages/GuestPage.tsx`
  - `client/src/pages/HostPage.tsx`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Subtracted browser-reported `outputLatency` (or `baseLatency` fallback) inside `AudioEngine.scheduleBeep()` so OS audio mixer/DAC buffering on Android/macOS does not push playback late relative to `audioCtx.currentTime`.
  - Added a silent `ConstantSourceNode` keep-alive loop on `AudioEngine.unlock()` so mobile OS audio hardware stays warm instead of cold-starting with 50–150 ms delay on every beep.
  - Added 2 uncounted Wi-Fi warmup pings in `ClockSyncEngine.startBurst()` before the 15 measured pings to wake mobile Wi-Fi radios out of power-save mode before sampling RTT.
  - Added a `-150 ms` to `+150 ms` persistent fine-tune slider on the Guest UI and a **Start 1 Hz Pulse Loop** button on the Host UI so any remaining unmeasured speaker/Bluetooth hardware delay can be dialed to zero echo by ear.
- **How to Verify:**
  - Run `npm run typecheck && npm run build` (must exit 0).
  - Run `npm run dev` (or reload pages), tap **Tap to Join & Unlock Audio** on the phone (check that Host table shows `Ready` for Guest), click **Start 1 Hz Pulse Loop** on the laptop, and slide the phone's **Speaker Delay Fine-Tune** slider until laptop and phone click as one crisp sound, then verify **Trigger 1s Sync Beep** plays with zero echo.
- **Next Up:** Wait for user confirmation of zero-echo sync on laptop + phone before starting **Phase 2: Synchronized File Playback**.

### [Step 5] - Phase 2 Implementation: Synchronized File Playback, HTTP Audio Plane & Continuous Drift Correction (2026-12-16 18:43)
- **Goal:** Enable MP3/WAV upload on the Host, local HTTP track distribution, full-buffer `decodeAudioData` decoding, synchronized `PLAY`/`PAUSE`/`SEEK`/`STOP` commands, and 5-second background drift correction via `playbackRate` nudging.
- **Files Created/Modified:**
  - `shared/src/index.ts`
  - `server/src/tracks.ts`
  - `server/src/index.ts`
  - `client/src/core/Sync.ts`
  - `client/src/core/Engine.ts`
  - `client/src/core/useSyncNode.ts`
  - `client/src/pages/HostPage.tsx`
  - `client/src/pages/GuestPage.tsx`
  - `ROADMAP.md`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Separated the Audio Plane (`POST /api/tracks` + `GET /api/tracks/:id` via `express.raw` + temp disk `TrackStore` + `res.sendFile` Range support) from the WebSocket Control Plane (`TRACK_READY`, `CLIENT_LOADED`, `PLAYBACK_COMMAND`) so large audio transfers never block timing-critical `SYNC_PING`/`SYNC_PONG` frames.
  - Kept `Engine.ts` decoupled from `fetch`/HTTP by accepting raw `ArrayBuffer` bytes in `loadTrackBuffer()` while `useSyncNode.ts` handles the HTTP download.
  - Integrated exact track playback position over `AudioContext.currentTime` and implemented `computeDriftDecision()` (`< 5 ms` ignore, `5–30 ms` smooth `playbackRate` nudge in `[0.995, 1.005]`, `> 30 ms` hard reschedule) triggered every 5 seconds alongside a background `ClockSyncEngine` burst (with EMA smoothing for small jitter).
  - Kept `leadTimeMs = 600` on `HOST_PLAY` and `HOST_SEEK` so devices with high hardware latency + manual offset (`e.g. 128 ms + 128 ms`) still schedule cleanly in the future, and added late-join/late-unlock catch-up.
- **How to Verify:**
  - Automated: `npm run typecheck && npm run build` passes; `computeDriftDecision` unit checks and end-to-end upload/download/`PLAY`/`SEEK`/`PAUSE`/`STOP` integration test pass.
  - Local Device Test: Run `npm run dev`, join from your phone, upload an MP3/WAV on the Host Console, wait for both devices to show `Decoded`, then test **Play Synced**, **Pause All**, **Stop**, and dragging the seek bar across laptop + phone.
- **Next Up:** Wait for user confirmation after testing Phase 2 on laptop + phone before planning and starting **Phase 3: Spatial Home Theater Mode (Channel Splitting & EQ)**.

### [Step 6] - Phase 3 Implementation: Spatial Home Theater Mode (Channel Splitting, Per-Device Volume & HPF EQ) (2026-12-16 19:12)
- **Goal:** Add Web Audio spatial channel routing (`ChannelSplitterNode -> GainNode -> ChannelMergerNode -> Master GainNode -> BiquadFilterNode -> Destination`) and a Host room-control dashboard for assigning speaker roles, volumes, and phone bass-cut filters in real time.
- **Files Created/Modified:**
  - `shared/src/index.ts`
  - `server/src/index.ts`
  - `client/src/core/Engine.ts`
  - `client/src/core/useSyncNode.ts`
  - `client/src/pages/HostPage.tsx`
  - `client/src/pages/GuestPage.tsx`
  - `ROADMAP.md`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Built a persistent click-free stereo routing graph inside `AudioEngine.ensureSpatialGraph()` with an explicit 2-channel input `GainNode` (so mono tracks cleanly up-mix to L+R), `ChannelSplitterNode(2)`, 4 cross-routing `GainNode`s (`setTargetAtTime` for smooth real-time switching across `FULL`, `LEFT`, `RIGHT`, `REAR-LEFT`, `REAR-RIGHT`), `ChannelMergerNode(2)` (preserving true stereo in `FULL` mode), `masterGain`, and a `BiquadFilterNode` switching between unity `lowshelf` (0 dB flat bypass) and `highpass` (`220 Hz`, `Q = 0.707`) for phone speakers.
  - Added `HOST_SET_DEVICE_CONFIG` and `DEVICE_CONFIG` messages in `shared/` and `server/` so Host dashboard adjustments apply immediately to any connected device without restarting playback.
- **How to Verify:**
  - Automated: `npm run typecheck && npm run build` passes; `getChannelMixGains` matrix checks and WebSocket `HOST_SET_DEVICE_CONFIG` -> `DEVICE_CONFIG` integration check pass.
  - Local Device Test: Run `npm run dev`, play a stereo MP3/WAV across laptop + phone, change the phone's Speaker Role between `LEFT`, `RIGHT`, `REAR-LEFT`, `REAR-RIGHT`, and `FULL`, adjust its Volume slider, and toggle `HPF 220Hz On` vs `Full Bass` to hear bass distortion drop cleanly on the phone speaker.
- **Next Up:** Wait for user confirmation after testing Phase 3 on laptop + phone before planning and starting **Phase 4: Live Audio Streaming (YouTube / Netflix / Spotify Web)**.

### [Step 7] - Phase 4 Implementation: Live Tab/System Audio Streaming (AudioWorklet + Binary WS Ring Buffer) (2026-12-16 21:13)
- **Goal:** Capture live browser tab/system audio via `getDisplayMedia()`, slice into 30 ms Int16 PCM binary frames stamped with future `targetServerTimeMs`, relay over raw WebSockets to all nodes (Host-as-a-Node included), and play through a synchronized ring buffer routed into the Phase 3 spatial graph.
- **Files Created/Modified:**
  - `shared/package.json`
  - `shared/src/liveFrame.ts`
  - `shared/src/index.ts`
  - `server/src/index.ts`
  - `client/public/worklets/live-capture-processor.js`
  - `client/public/worklets/live-player-processor.js`
  - `client/src/core/Transport.ts`
  - `client/src/core/WebSocketTransport.ts`
  - `client/src/core/LiveCapture.ts`
  - `client/src/core/Engine.ts`
  - `client/src/core/useSyncNode.ts`
  - `client/src/pages/HostPage.tsx`
  - `client/src/pages/GuestPage.tsx`
  - `ROADMAP.md`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Used a compact 24-byte binary header (`STL1` magic, `sampleRate`, `channels`, `frameCount`, `Float64 targetServerTimeMs`, `seq`) + interleaved `Int16` PCM (halving Wi-Fi bandwidth vs `Float32` until Phase 5 adds Opus compression).
  - Enforced the **Host-as-a-Node Rule**: `getDisplayMedia` requests `suppressLocalAudioPlayback: true` to mute direct tab output while the Host's own `AudioEngine` receives and plays the exact same delayed binary stream as Guests.
  - Made live lead time configurable (`150–550 ms`, default `350 ms`) so devices with high hardware + manual offset (`e.g. 128 ms + 128 ms = 256 ms`) still have positive future ring-buffer headroom.
  - Implemented `AudioWorklet` ring-buffer playback (`live-player-processor.js`) with sample-rate interpolation and `±12 ms` gapless stitching when `audioWorklet` is available (`localhost`/HTTPS), plus a transparent sample-scheduled `AudioBufferSourceNode` fallback for mobile browsers visiting over plain `http://` LAN IPs.
- **How to Verify:**
  - Automated: `npm run typecheck && npm run build` passes; `encodeLiveAudioFrame`/`decodeLiveAudioFrame` codec roundtrip and WebSocket binary relay (`HOST_LIVE_START` -> binary relay to Host & Guest -> `HOST_LIVE_STOP`) pass.
  - Local Device Test: Open a YouTube/Spotify Web tab in Chrome/Edge on the laptop, open `http://localhost:5173` (Host) and `/guest` on your phone, click **Share Tab / System Audio**, select that tab and check **Share tab audio**, and verify laptop + phone play the live stream in sync (including Spatial Role & EQ controls).
- **Next Up:** Wait for user confirmation after testing Phase 4 on laptop + phone before planning **Phase 5: Native System Audio Capture & Opus Encoding**.

### [Step 8] - Phase 4 Echo & Mobile Jitter Fix: Continuous Mobile Ring Buffer, 500 ms Lead Time & Host Echo Auto-Mute (2026-12-16 21:33)
- **Goal:** Eliminate both the laptop self-echo and the jittery/unclear mobile playback reported during Phase 4 live streaming tests.
- **Files Created/Modified:**
  - `client/public/worklets/live-capture-processor.js`
  - `client/public/worklets/live-player-processor.js`
  - `client/src/core/PcmRingBuffer.ts`
  - `client/src/core/LiveCapture.ts`
  - `client/src/core/Engine.ts`
  - `client/src/core/useSyncNode.ts`
  - `client/src/pages/HostPage.tsx`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Replaced the per-chunk `AudioBufferSourceNode` mobile fallback (which spawned 33 nodes/s and overlapped/stuttered on Wi-Fi arrival jitter) with a single continuous `ScriptProcessorNode(1024, 0, 2)` backed by `PcmRingBuffer` (4-second stereo ring buffer, `±25 ms` gapless stitching, 48-sample discontinuity fade, and `event.playbackTime` sample alignment).
  - Increased slice size to 40 ms (`25 pkt/s`), raised Host timestamp re-anchor tolerance from `30 ms` to `120 ms` (preventing laptop tab UI jitter from breaking chunk cadence), slowed background sync during live mode to every 10s, and raised default live lead time to `500 ms` so phones with ~250 ms latency compensation retain ~240 ms of Wi-Fi jitter headroom.
  - Added `displaySurface` and `suppressLocalAudioPlayback` inspection in `LiveAudioCapturer` plus a **Host Playback: Active / Muted** toggle (`setLiveMuted`); if the browser did not suppress direct audio (e.g. Screen/Window share), Host SyncTheater playback auto-mutes to prevent 0 ms + 500 ms double-audio echo or feedback loops.
- **How to Verify:**
  - Automated: `npm run typecheck && npm run build` passes; `PcmRingBuffer` continuity, read-once zeroing, and past-chunk drop tests pass (`PCM_RING_BUFFER_OK`).
  - Local Device Test: Refresh laptop + phone, click **Share Tab / System Audio** on Chrome, pick a **Chrome Tab** (not Entire Screen) with **Share tab audio** checked, and listen on laptop + phone (and toggle **Host Playback: Muted** if your browser still leaks direct tab sound).
- **Next Up:** Wait for user confirmation of clear, echo-free Phase 4 live audio before planning **Phase 5: Native System Audio Capture & Opus Encoding**.

### [Step 9] - Phase 4 Pivot: P2P WebRTC MediaStream (UDP + Native 128 kbps Stereo Opus) & ICE Diagnostics (2026-12-16 22:05)
- **Goal:** Replace raw TCP WebSocket PCM live streaming with P2P WebRTC (`RTCPeerConnection`, `iceServers: []`) for crystal-clear UDP + Opus live audio, add Host `DelayNode` (`0–350 ms`) alignment, Guest `Direct Audio Mode` fallback, and `iceConnectionState` visibility on both Host and Guest UIs while keeping Phases 0–3 intact.
- **Files Created/Modified/Removed:**
  - Removed: `shared/src/liveFrame.ts`, `client/src/core/PcmRingBuffer.ts`, `client/public/worklets/live-capture-processor.js`, `client/public/worklets/live-player-processor.js`
  - Modified: `ROADMAP.md`, `PROGRESS_LOG.md`, `shared/src/index.ts`, `server/src/index.ts`, `client/src/core/Transport.ts`, `client/src/core/WebSocketTransport.ts`, `client/src/core/LiveCapture.ts`, `client/src/core/Engine.ts`, `client/src/core/useSyncNode.ts`, `client/src/pages/HostPage.tsx`, `client/src/pages/GuestPage.tsx`
  - Created: `client/src/core/WebRtcHost.ts`, `client/src/core/WebRtcGuest.ts`
- **Key Technical Decisions:**
  - Replaced binary PCM relay in `server/src/index.ts` with targeted JSON WebRTC signaling (`RTC_OFFER`, `RTC_ANSWER`, `RTC_ICE_CANDIDATE`, `LIVE_STATUS`) using server-stamped `fromId` and `iceServers: []` for zero-STUN LAN P2P connections.
  - Added `mungeOpusStereoSdp()` in `WebRtcHost.ts` and `WebRtcGuest.ts` to negotiate `stereo=1;sprop-stereo=1;maxaveragebitrate=128000;useinbandfec=1`, and automatically connect newly joined Guests mid-stream.
  - Added `startHostLiveMonitor()` in `Engine.ts` routing the Host's own captured stream through a `DelayNode` (`0–350 ms`, default `45 ms`) + Active/Muted toggle (auto-muting if the browser failed to suppress direct playback).
  - On Guests, attached `remoteStream` to a hidden muted `<audio playsInline autoplay>` element to wake Chromium's WebRTC decoder while routing `createMediaStreamSource(remoteStream)` through the Phase 3 Spatial Graph, plus a **Direct Audio Mode** toggle that unmutes `<audio>` directly if a mobile browser has `createMediaStreamSource` quirks.
  - Surfaced live `iceConnectionState` (`connecting` / `connected` / `failed` + raw state) in both Host's **Connected Nodes** table and Guest UI.
- **How to Verify:**
  - Automated: `npm run typecheck && npm run build` passes; `mungeOpusStereoSdp`, Phase 2/3 unit checks (`computeDriftDecision`, `getChannelMixGains`), and WebRTC WS signaling relay checks pass.
  - Local Device Test: Run `npm run dev`, open Host Console (`http://localhost:5173`) and Guest (`/guest` on phone), tap **Tap to Join & Unlock Audio** on phone, click **Share Tab / System Audio** on Chrome (picking a YouTube/Spotify Web tab with **Share tab audio** checked), verify `ICE: connected` on both Host and Guest, and dial **Host Monitor Delay (DelayNode)** (`0–350 ms`) until laptop + phone align cleanly.
- **Next Up:** Wait for user confirmation of Phase 4 WebRTC P2P live audio across laptop + phone before planning **Phase 5: Native System Audio Capture**.

### [Step 10] - Strategic Pivot to Native SyncTheater (UDP Unicast + Opus + Native Audio) & Phase N0 Plan (2026-12-17 00:41)
- **Goal:** Update `ROADMAP.md` and `PROGRESS_LOG.md` for the Native SyncTheater roadmap (Phases N0–N4) and define the Phase N0 folder structure, language/library stack, and binary UDP Unicast packet header before writing any native code.
- **Files Created/Modified:**
  - `ROADMAP.md`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Selected **UDP Unicast** (one-to-one packets to each registered node's `IP:port`) over Multicast so consumer Wi-Fi routers and mobile hotspots do not throttle or drop packets.
  - Proposed **Swift (macOS 14.2+ Core Audio Process Tap)** for `native/host-mac`, **Kotlin UI + C++20 NDK + Google Oboe (`AAudio`) + `libopus`** for `native/client-android`, and a shared C header (`native/protocol/sync_packet.h`) for the 28-byte wire header (`STN1` magic, `packetType`, `flags`, `nodeId`, `seq`, `int64 timestampUs`, `payloadLen`).
  - Preserved the completed Web MVP (`shared/`, `server/`, `client/`) untouched for reference.
- **How to Verify:** Inspect `ROADMAP.md` and `PROGRESS_LOG.md` to confirm Phases N0–N4 and all operating rules are captured accurately.
- **Next Up:** Await user approval of the **Phase N0** folder structure, languages/libraries, and 28-byte UDP packet header before scaffolding `native/` files.

### [Step 11] - Phase N0 Implementation: Native Protocol, macOS Swift UDP Host & Android NDK Client Skeleton (2026-12-18 12:03)
- **Goal:** Scaffold `native/protocol/`, `native/host-mac/`, `native/client-android/`, and `native/host-win/`, implement the canonical 28-byte UDP Unicast packet header (`sync_packet.h`), and build/verify the macOS Host registration, 2s heartbeat, and 6s timeout eviction engine alongside the Android C++ NDK client skeleton.
- **Files Created/Modified:**
  - `.gitignore`
  - `ROADMAP.md`
  - `PROGRESS_LOG.md`
  - `native/protocol/sync_packet.h`
  - `native/host-mac/Package.swift`
  - `native/host-mac/Sources/CSyncProtocol/include/csync_protocol.h`
  - `native/host-mac/Sources/CSyncProtocol/csync_protocol.c`
  - `native/host-mac/Sources/SyncHostCore/MonotonicClock.swift`
  - `native/host-mac/Sources/SyncHostCore/PacketCodec.swift`
  - `native/host-mac/Sources/SyncHostCore/NetworkDiscovery.swift`
  - `native/host-mac/Sources/SyncHostCore/NodeRegistry.swift`
  - `native/host-mac/Sources/SyncHostCore/UdpHostServer.swift`
  - `native/host-mac/Sources/SyncHostCLI/main.swift`
  - `native/host-mac/Tests/SyncHostCoreTests/SyncHostCoreTests.swift`
  - `native/client-android/settings.gradle.kts`
  - `native/client-android/build.gradle.kts`
  - `native/client-android/gradle.properties`
  - `native/client-android/app/build.gradle.kts`
  - `native/client-android/app/src/main/AndroidManifest.xml`
  - `native/client-android/app/src/main/cpp/CMakeLists.txt`
  - `native/client-android/app/src/main/cpp/sync_client.cpp`
  - `native/client-android/app/src/main/java/com/synctheater/client/NativeSyncClient.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/MainActivity.kt`
  - `native/host-win/README.md`
- **Key Technical Decisions:**
  - Shared `native/protocol/sync_packet.h` across Swift (`CSyncProtocol` C target) and Android C++20 NDK (`CMakeLists.txt`) with compile-time `static_assert`/`_Static_assert` checks locking `SyncPacketHeader` to 28 bytes and `SyncRegisterAckPayload` to 8 bytes.
  - Built non-blocking POSIX `SOCK_DGRAM` + `DispatchSourceRead` UDP Unicast server (`UdpHostServer`) + `NSLock`-protected `NodeRegistry` handling idempotent endpoint registration, `HEARTBEAT` / `HEARTBEAT_ACK` (2000 ms interval), `UNREGISTER`, and 6000 ms timeout eviction.
  - Built `native/client-android` with a native C++ POSIX UDP worker thread (`sync_client.cpp`) and minimal Kotlin UI (`MainActivity.kt`) targeting `compileSdk 36` / `minSdk 26` (ready for Oboe/AAudio in Phase N1/N2 once Android NDK + CMake are installed via SDK Manager).
- **How to Verify:**
  - `clang -std=c11 -fsyntax-only native/protocol/sync_packet.h && clang++ -std=c++20 -x c++-header -fsyntax-only native/protocol/sync_packet.h`
  - `swift build --package-path native/host-mac --product SyncHostCLI && swift test --package-path native/host-mac` (4/4 tests in `SyncHostCoreTests` pass).
  - Run `swift run --package-path native/host-mac SyncHostCLI` to display the detected LAN IP:9000 and observe live `JOINED` / `HEARTBEAT` / `LEFT` / `TIMEOUT` logs.
- **Next Up:** Wait for user confirmation after verifying `SyncHostCLI` (and optionally opening `native/client-android` in Android Studio once NDK + CMake are installed) before starting **Phase N1: UDP Clock Sync & Timed Pulse Test**.

### [Step 12] - Phase N1 Implementation: UDP Clock Sync (15-Ping NTP) & Timed Pulse (AVAudioEngine + AAudio) (2026-12-20 15:27)
- **Goal:** Implement microsecond NTP-style clock synchronization over UDP Unicast and a synchronized 880 Hz, 250 ms timed pulse test across the macOS Host (`AVAudioEngine`) and Android Client (`AAudio` low-latency).
- **Files Created/Modified:**
  - `native/protocol/sync_packet.h`
  - `native/host-mac/Sources/SyncHostCore/PacketCodec.swift`
  - `native/host-mac/Sources/SyncHostCore/UdpHostServer.swift`
  - `native/host-mac/Sources/SyncHostCore/HostTonePlayer.swift`
  - `native/host-mac/Sources/SyncHostCLI/main.swift`
  - `native/client-android/app/src/main/cpp/CMakeLists.txt`
  - `native/client-android/app/src/main/cpp/sync_client.cpp`
  - `native/client-android/app/src/main/java/com/synctheater/client/NativeSyncClient.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/MainActivity.kt`
  - `ROADMAP.md`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Added `SyncPongPayload` (16 bytes) and `SyncTestTonePayload` (8 bytes) to `sync_packet.h`, with `SyncPacketHeader.timestampUs` carrying `clientSendUs` / `targetPlayTimeUs`.
  - Built `HostTonePlayer` on macOS using `AVAudioEngine` + `AVAudioSourceNode` (48 kHz stereo, 5 ms fade-in/out) and `AAudioTonePlayer` on Android using NDK `<aaudio/AAudio.h>` (`AAUDIO_PERFORMANCE_MODE_LOW_LATENCY`, 48 kHz stereo) so both devices schedule pulses directly in their native audio render callbacks.
  - Implemented 15-ping `SYNC_PING` bursts (30 ms spacing, top 30% RTT outliers trimmed, median offset, plus 5s background refresh) inside `sync_client.cpp`, surfacing live `Median RTT` and `Clock Offset` on `MainActivity.kt`.
- **How to Verify:**
  - Run `swift run --package-path native/host-mac SyncHostCLI` on your Mac.
  - Rebuild and run `native/client-android` on your Motorola phone in Android Studio, connect to your Mac's IP:9000, wait ~0.5s for `Status: synced`, then press **`p` + Enter** in `SyncHostCLI` to hear Mac + phone play one clean 880 Hz pulse with zero echo.
- **Next Up:** Wait for user confirmation of the Phase N1 acoustic pulse test before planning **Phase N2: Core Audio Process Tap + 10 ms Opus + Oboe/AAudio Streaming**.

### [Step 13] - Phase N2 Implementation: macOS Core Audio Process Tap + 10 ms Opus + Android Opus/AAudio Drift Ring Buffer (2026-12-20 15:52)
- **Goal:** Stream live macOS system audio (any app) using `AudioHardwareCreateProcessTap`, encode 10 ms stereo Opus frames (`libopus`), broadcast via UDP Unicast, play on Mac through the same delayed ring buffer (Host-as-a-Node), and decode/render on Android `AAudio` with `< 2 ms` / `2–15 ms` / `> 15 ms` drift correction.
- **Files Created/Modified:**
  - `native/host-mac/Package.swift`
  - `native/host-mac/Sources/CSyncOpus/include/csync_opus.h`
  - `native/host-mac/Sources/CSyncOpus/csync_opus.c`
  - `native/host-mac/Sources/CTapBridge/include/tap_bridge.h`
  - `native/host-mac/Sources/CTapBridge/tap_bridge.m`
  - `native/host-mac/Sources/SyncHostCore/OpusEncoder.swift`
  - `native/host-mac/Sources/SyncHostCore/SystemAudioTap.swift`
  - `native/host-mac/Sources/SyncHostCore/HostTonePlayer.swift`
  - `native/host-mac/Sources/SyncHostCore/UdpHostServer.swift`
  - `native/host-mac/Sources/SyncHostCLI/main.swift`
  - `native/host-mac/Tests/SyncHostCoreTests/SyncHostCoreTests.swift`
  - `native/client-android/app/src/main/cpp/CMakeLists.txt`
  - `native/client-android/app/src/main/cpp/sync_client.cpp`
  - `native/client-android/app/src/main/java/com/synctheater/client/MainActivity.kt`
  - `ROADMAP.md`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Installed `opus` (`1.6.1`) via Homebrew on macOS and pulled `opus v1.5.2` via CMake `FetchContent` on Android NDK so both sides use native C `libopus` (`48 kHz` stereo, 10 ms / 480-sample frames @ 128 kbps).
  - Built `CTapBridge` (`tap_bridge.m`) using `CATapDescription(stereoGlobalTapButExcludeProcesses: [self])` with `CATapMutedWhenTapped` so macOS automatically mutes direct output from Spotify/YouTube/VLC while excluding `SyncHostCLI`'s own Host-as-a-Node `AVAudioEngine` playback (preventing feedback loops).
  - Added a sample-indexed circular stereo ring buffer inside `AAudioLivePlayer` (`sync_client.cpp`) measuring hardware latency via `AAudioStream_getTimestamp` and applying continuous drift correction (`< 2 ms` contiguous write, `2–15 ms` single-sample micro-nudge per 10 ms packet, `> 15 ms` hard resync).
- **How to Verify:**
  - `swift package --package-path native/host-mac clean && swift test --package-path native/host-mac && swift build --package-path native/host-mac --product SyncHostCLI`
  - Rebuild & launch `native/client-android` in Android Studio (CMake fetches `opus v1.5.2` on first sync), connect to Mac IP:9000, play music on your Mac, and press **`s` + Enter** in `SyncHostCLI`.
- **Next Up:** Wait for user confirmation of live Phase N2 system audio streaming across Mac + Motorola phone before planning **Phase N3: Spatial Home Theater & Per-Device Calibration**.

### [Step 14] - Phase N2 Smoothness & Diagnostic Polish: Opus PLC, EMA Drift Smoothing, 200 ms Lead & 16 KB ELF Alignment (2026-12-20 16:18)
- **Goal:** Eliminate periodic audio pauses/skips during Phase N2 live streaming and clear the Android 15/16 16 KB page-size warning.
- **Files Created/Modified:**
  - `native/host-mac/Package.swift`
  - `native/host-mac/Sources/SyncHostCLI/Info.plist`
  - `native/host-mac/Sources/CTapBridge/tap_bridge.m`
  - `native/host-mac/Sources/SyncHostCLI/main.swift`
  - `native/client-android/app/src/main/cpp/CMakeLists.txt`
  - `native/client-android/app/src/main/cpp/sync_client.cpp`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Added Opus Packet Loss Concealment (`opus_decode(..., nullptr, 0, ...)` for up to 3 dropped frames) on `sync_client.cpp` so dropped UDP packets bridge smoothly without 10 ms silence gaps.
  - Smoothed both `hwLatencyUs_` (EMA 1/16) and `clockOffsetUs_` (EMA 1/5 every 8s) and raised the hard-jump threshold from `15 ms` -> `45 ms` (using 1–2 sample nudges across `3–45 ms`) so Wi-Fi/Tailscale RTT jitter never triggers audible pauses.
  - Increased Android `SO_RCVBUF` to 256 KB with non-blocking `MSG_DONTWAIT` socket draining, raised default Host lead time from `120 ms` -> `200 ms`, moved `print()` calls outside the Mac Core Audio tap lock, and added `-Wl,-z,max-page-size=16384` in `CMakeLists.txt`.
- **How to Verify:**
  - Run `pkill -f SyncHostCLI; swift run --package-path native/host-mac SyncHostCLI` in macOS **Terminal.app**.
  - Click **Run ▶** in Android Studio to deploy the updated Android build, connect to your Mac's Wi-Fi IP (`en0`) or Tailscale IP (`9000`), and press **`s` + Enter** in `Terminal.app`.
- **Next Up:** Wait for user confirmation of smooth, pause-free Phase N2 live streaming before planning **Phase N3: Spatial Home Theater & Per-Device Calibration**.


### [Step 15] - Phase N3 Implementation: Spatial Channel Routing, 220 Hz Butterworth HPF & Per-Device Offset Calibration (2026-12-20 16:42)
- **Goal:** Implement per-device spatial channel assignment (`FULL`, `LEFT`, `RIGHT`, `REAR-LEFT`, `REAR-RIGHT`), volume scaling (`0..100%`), optional 220 Hz 2nd-order Butterworth high-pass filtering (HPF) for phone speakers, and per-device `-150..+150 ms` latency calibration across macOS Host and Android NDK Client.
- **Files Created/Modified:**
  - `native/protocol/sync_packet.h`
  - `native/host-mac/Sources/SyncHostCore/PacketCodec.swift`
  - `native/host-mac/Sources/SyncHostCore/NodeRegistry.swift`
  - `native/host-mac/Sources/SyncHostCore/UdpHostServer.swift`
  - `native/host-mac/Sources/SyncHostCore/SpatialAudioProcessor.swift`
  - `native/host-mac/Sources/SyncHostCore/HostTonePlayer.swift`
  - `native/host-mac/Sources/SyncHostCLI/main.swift`
  - `native/host-mac/Tests/SyncHostCoreTests/SyncHostCoreTests.swift`
  - `native/client-android/app/src/main/cpp/sync_client.cpp`
  - `native/client-android/app/src/main/java/com/synctheater/client/NativeSyncClient.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/MainActivity.kt`
  - `ROADMAP.md`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Added `SyncSpeakerRole` (`0=FULL..4=REAR_RIGHT`) and a packed 12-byte `SyncDeviceConfigPayload` (`SYNC_PKT_DEVICE_CONFIG = 0x30`, verified via compile-time `_Static_assert` / `static_assert`) to `sync_packet.h`.
  - Stored per-node `DeviceConfigData` inside `NodeRegistry` and pushed `DEVICE_CONFIG` both immediately on CLI edits and alongside `REGISTER_ACK` / `HEARTBEAT_ACK` so dropped UDP packets or reconnecting phones automatically converge on the Host's configured role/EQ/offset.
  - Built a lock-free Direct Form II Transposed stereo 2nd-order Butterworth HPF (`220 Hz`, `Q = 1/sqrt(2)`) and stereo matrix mixer matching SyncTheater's Phase 3 routing (`FULL` stereo, `LEFT`/`RIGHT` mono mirror on both drivers, `REAR-LEFT`/`REAR-RIGHT` at `0.85x`) on both `HostTonePlayer.swift` and Android `AAudioLivePlayer::OnAudioReady` (`sync_client.cpp`).
  - Added `nodes`, `role <id|host> <role>`, `vol <id|host> <0..100>`, `hpf <id|host> <on|off>`, and `offset <id> <-150..150>` interactive commands to `SyncHostCLI`, plus a persisted `-150..+150 ms` **Speaker Delay Fine-Tune** slider and live `Role`/`Vol`/`HPF`/`HostOff` readout on `MainActivity.kt`.
- **How to Verify:**
  - Automated: `clang -std=c11 -fsyntax-only native/protocol/sync_packet.h && clang++ -std=c++20 -x c++-header -fsyntax-only native/protocol/sync_packet.h`, `swift package --package-path native/host-mac clean && swift test --package-path native/host-mac && swift build --package-path native/host-mac --product SyncHostCLI` (6/6 tests pass), and NDK `aarch64-linux-android28-clang++ -std=c++20 -Wall -Wextra -fsyntax-only native/client-android/app/src/main/cpp/sync_client.cpp`.
  - Local Device Test: Restart `SyncHostCLI` in `Terminal.app`, click **Run ▶** in Android Studio on your Motorola phone, connect & press `s` + Enter, then test `nodes`, `role 1 left`, `hpf 1 on`, `vol 1 70`, `offset 1 -20`, and the phone's `-150..+150 ms` fine-tune slider.
- **Next Up:** Wait for user verification of Phase N3 spatial roles, HPF bass cut, and fine-tune calibration before starting **Phase N4: Windows WASAPI Loopback & Polish**.


### [Step 16] - Phase M1 Implementation: Android ForegroundService, Wi-Fi/Wake Locks, Auto-Reconnect & Deep Links (2026-12-20 17:26)
- **Goal:** Make Android background playback resilient to screen locking/app switching, survive Host restarts or brief Wi-Fi drops, warn on Bluetooth output latency, and support `synctheater://` QR/URI deep-link auto-connect.
- **Files Created/Modified:**
  - `ROADMAP.md`
  - `PROGRESS_LOG.md`
  - `native/client-android/app/src/main/AndroidManifest.xml`
  - `native/client-android/app/src/main/cpp/sync_client.cpp`
  - `native/client-android/app/src/main/java/com/synctheater/client/NativeSyncClient.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/SyncPlaybackService.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/MainActivity.kt`
- **Key Technical Decisions:**
  - Moved `NativeSyncClient` ownership out of `MainActivity` into `SyncPlaybackService` (`foregroundServiceType="mediaPlayback"`, `START_NOT_STICKY`), acquiring `PowerManager.PARTIAL_WAKE_LOCK` + `WifiManager.WIFI_MODE_FULL_LOW_LATENCY` (falling back to `WIFI_MODE_FULL_HIGH_PERF` below API 29) + `AudioFocusRequest` (`USAGE_MEDIA`, muting transiently during phone calls).
  - Added a persistent notification with **Mute/Unmute** and **Disconnect** actions so guests can switch apps or lock the screen without dropping sync.
  - Added automatic Host-timeout detection in `sync_client.cpp` (`> 7s` without any server packet triggers `ResetForReconnect()`, `Status: reconnecting`, and `1s` `SYNC_PKT_REGISTER` retries) plus lock-free `localMuted_` in `AAudioLivePlayer::OnAudioReady` so local mute preserves sample-clock lockstep.
  - Added `synctheater://<ip>:<port>` and `synctheater://join?host=<ip>&port=<port>` deep-link handling via `DeepLinkParser` in `MainActivity` (`launchMode="singleTop"`), `AudioDeviceCallback` Bluetooth latency warning banner, and `FLAG_KEEP_SCREEN_ON` toggle.
- **How to Verify:**
  - Automated: `aarch64-linux-android28-clang++ -std=c++20 -Wall -Wextra -fsyntax-only ... sync_client.cpp` passed (0 warnings/errors); `JAVA_HOME=/Users/aadish/Library/Java/JavaVirtualMachines/jbr-21.0.13.1/Contents/Home ./gradlew :app:assembleDebug` succeeded cleanly across all 4 ABIs (`arm64-v8a`, `armeabi-v7a`, `x86`, `x86_64`).
  - Local Device Test: Install via Android Studio **Run ▶**, start `SyncHostCLI` on Mac (`s` + Enter), connect on phone, lock screen/switch apps (music keeps playing with notification Mute/Disconnect), stop and restart `SyncHostCLI` + `s` (phone auto-reconnects), toggle Keep Screen On / Mute Phone, and optionally test `adb shell am start -a android.intent.action.VIEW -d "synctheater://<YOUR_MAC_IP>:9000" com.synctheater.client`.
- **Next Up:** Wait for user verification of Phase M1 on phone before starting **Phase M2: Polished Android App UX (Discovery, QR & Theater Screen)**.


### [Step 17] - Phase M2 Implementation: Dark-Cinema Jetpack Compose UI, UDP Nearby Discovery & In-App QR Scanner (2026-12-20 18:42)
- **Goal:** Upgrade the Android client into a polished consumer UX with UDP broadcast Nearby Hosts auto-discovery, offline in-app QR scanning, Clipboard Paste Link, Recent Hosts, structured C++ audio RMS/telemetry, and a dark-cinema Theater screen.
- **Files Created/Modified:**
  - `ROADMAP.md`
  - `PROGRESS_LOG.md`
  - `native/protocol/sync_packet.h`
  - `native/host-mac/Sources/SyncHostCore/PacketCodec.swift`
  - `native/host-mac/Sources/SyncHostCore/UdpHostServer.swift`
  - `native/host-mac/Sources/SyncHostCLI/main.swift`
  - `native/host-mac/Tests/SyncHostCoreTests/SyncHostCoreTests.swift`
  - `native/client-android/build.gradle.kts`
  - `native/client-android/app/build.gradle.kts`
  - `native/client-android/app/src/main/AndroidManifest.xml`
  - `native/client-android/app/src/main/cpp/sync_client.cpp`
  - `native/client-android/app/src/main/java/com/synctheater/client/NativeSyncClient.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/SyncPlaybackService.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/ui/SyncTheme.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/ui/JoinScreen.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/ui/TheaterScreen.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/MainActivity.kt`
- **Key Technical Decisions:**
  - Added `SYNC_PKT_DISCOVER` (`0x06`) and `SYNC_PKT_DISCOVER_ACK` (`0x07`, 36-byte `SyncDiscoverAckPayload`) to `sync_packet.h` and `UdpHostServer` so Android scans `255.255.255.255` plus every active IPv4 subnet broadcast address on port `9000` (working around mobile hotspots that filter global broadcast) and lists live Mac hosts with speaker count and streaming state.
  - Added `nativeDiscoverHosts` and lock-free EMA `rmsLevel_` computation inside `AAudioLivePlayer::OnAudioReady`, switching JNI status updates to typed `onNativeSnapshot(...)` telemetry refreshed every `~150 ms` during playback.
  - Upgraded Android UI to Jetpack Compose + Material 3 (`Kotlin 2.1.0` Compose plugin) with `ScanContract` (`zxing-android-embedded`) for 100% offline QR scanning without Play Services, a Clipboard Paste Link button (`synctheater://...` or `ip:port`), persisted Recent Hosts (`RecentHostsStore`), editable Speaker Name, large Channel Role badge (`FULL`/`LEFT`/`RIGHT`/`REAR-*`), Sync Health pill, live animated RMS meter, and `-150..+150 ms` Delay Fine-Tune slider with **Reset 0 ms**.
- **How to Verify:**
  - Automated: `clang -std=c11` / `clang++ -std=c++20` on `sync_packet.h`, `aarch64-linux-android28-clang++` on `sync_client.cpp`, `swift test --package-path native/host-mac` (`6/6` tests passed), `swift build --package-path native/host-mac --product SyncHostCLI`, and `./gradlew :app:assembleDebug` (`BUILD SUCCESSFUL` across all 4 ABIs) all passed.
  - Local Device Test: Restart `SyncHostCLI` in `Terminal.app` (`swift run --package-path native/host-mac SyncHostCLI`), deploy via Android Studio **Run ▶** onto your Motorola phone, verify your Mac appears automatically under **Nearby Hosts** (1 tap to join), test **Scan QR** / **Paste Link** with `synctheater://<MAC_IP>:9000`, then press **`s` + Enter** on Mac and check the Role badge, animated audio meter, Sync Health pill, and Delay slider.
- **Next Up:** Wait for user verification of Phase M2 on Mac + Motorola phone before starting **Phase M3: Native macOS Host Control App (`SyncTheaterHost.app`)**.


### [Step 18] - Fix JNI `UnsatisfiedLinkError` Crash & Refresh Android UI to Calm Nature-Inspired Aesthetic (2026-12-20 18:50)
- **Goal:** Fix the launch crash caused by a mismatched JNI class name on `nativeDiscoverHosts` and redesign the Android Compose UI around a serene atmospheric landscape, pastel action tiles, rounded white sheet, and floating mint-green center Home dock.
- **Files Created/Modified:**
  - `native/client-android/app/src/main/java/com/synctheater/client/NativeSyncClient.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/ui/SyncTheme.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/ui/ScenicComponents.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/ui/JoinScreen.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/ui/TheaterScreen.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/MainActivity.kt`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Moved `@JvmStatic private external fun nativeDiscoverHosts(...)` from `NativeDiscoveryBridge` directly into `NativeSyncClient.Companion` so its JNI signature matches `Java_com_synctheater_client_NativeSyncClient_nativeDiscoverHosts` in `sync_client.cpp` (resolving the `UnsatisfiedLinkError` observed via `adb logcat`).
  - Built `ScenicHeaderHero` (Compose `Canvas` sky gradient, warm sun, layered ochre/sage mountains, lake reflection, pine silhouettes feeding into `#283C3E` deep pine slate), `FeaturedMedallionCard` (white card with curved pastel coral right-edge medallion), two-column pastel square tiles (`#A2CFDC` Sky + `#9BC99D` Sage), crisp `#F6F8F7` rounded lower sheet cards, and a floating bottom navigation dock with a raised Mint (`#84C38B`) circular Home button.
- **How to Verify:**
  - Automated/Device: `./gradlew :app:assembleDebug` (`BUILD SUCCESSFUL in 6s`), `adb install -r ...app-debug.apk` succeeded, launched `.MainActivity` on connected Motorola phone (`ZN42265ZVV`), verified process running (`PID 25811`) after 2s with 0 `AndroidRuntime` errors.
  - Visual & Functional Test: Browse the new UI on your phone, tap **Nearby Hosts** / **Scan QR** / **Paste Link** while `SyncHostCLI` runs in `Terminal.app`, and verify the Now Playing Theater card, live RMS meter, Mute/Screen On tiles, and Calibration slider.
- **Next Up:** Wait for user confirmation of the redesigned Android UI & stability before starting **Phase M3: Native macOS Host Control App (`SyncTheaterHost.app`)**.


### [Step 19] - Phase M3 Implementation: Native macOS Host Control App (`SyncTheaterHost.app`) Matching Calm Landscape UI (2026-12-20 19:01)
- **Goal:** Replace CLI-only Mac control with a standalone native SwiftUI + AppKit `.app` (`SyncTheaterHost.app`) styled identically to the Android client, wrapping `SyncHostCore` with QR generation, interface selection, live audio telemetry, presets, and per-speaker spatial controls.
- **Files Created/Modified:**
  - `ROADMAP.md`
  - `PROGRESS_LOG.md`
  - `native/host-mac/Package.swift`
  - `native/host-mac/Sources/SyncHostCore/PacketCodec.swift`
  - `native/host-mac/Sources/SyncHostCore/NetworkDiscovery.swift`
  - `native/host-mac/Sources/SyncHostCore/LiveStreamCoordinator.swift`
  - `native/host-mac/Sources/SyncHostCLI/main.swift`
  - `native/host-mac/Sources/SyncTheaterHost/Info.plist`
  - `native/host-mac/Sources/SyncTheaterHost/SyncHostViewModel.swift`
  - `native/host-mac/Sources/SyncTheaterHost/CalmComponents.swift`
  - `native/host-mac/Sources/SyncTheaterHost/SyncTheaterHostApp.swift`
  - `native/host-mac/scripts/build-mac-app.sh`
- **Key Technical Decisions:**
  - Extracted `LiveStreamCoordinator` + `LiveStreamTelemetry` into `SyncHostCore` so `SyncHostCLI` and `SyncTheaterHost.app` share 100% of the Core Audio Tap, Opus encoder, Host-as-a-Node output, and UDP broadcast engine without code duplication.
  - Built `SyncTheaterHost` natively in SwiftUI + AppKit (Menu Bar icon + main Theater window) with a SwiftUI `Canvas` mountain/pine header, pastel coral medallion live-stream card, pastel sky/sage Host Mute & Test Pulse tiles, built-in CoreImage `CIQRCodeGenerator` (`synctheater://<ip>:9000`), network interface picker (`en0`/hotspot/VPN), Lead Buffer slider, Room Presets (*All Full*, *Stereo Pair*, *Movie + HPF*), and per-speaker Role/Volume/HPF/Offset cards.
  - Packaged into a release `.app` bundle via `native/host-mac/scripts/build-mac-app.sh` with embedded `Info.plist` (`com.synctheater.host`, `NSAudioCaptureUsageDescription`) and ad-hoc `codesign`, plus an in-app privacy helper banner linking directly to macOS *Screen & System Audio Recording* if silence (`peak = 0.0`) is detected.
- **How to Verify:**
  - Automated: `swift test --package-path native/host-mac -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing` (`6/6` tests passed), `./native/host-mac/scripts/build-mac-app.sh` succeeded (`SyncTheaterHost.app` built & signed), and `open native/host-mac/dist/SyncTheaterHost.app` launched cleanly (`PID 93641`).
  - Local Device Test: Use **SyncTheaterHost.app** (now open on your Mac), click the top-right **QR button** and scan it with Android **SyncTheater -> Scan QR** (or tap **Nearby Hosts**), click **Start Live Stream** (grant audio permission if prompted on first launch), and test **Stereo Pair**, **Movie + HPF**, **Test Pulse**, and per-speaker sliders.
- **Next Up:** Wait for user verification of Phase M3 (`SyncTheaterHost.app`) before starting **Phase M4: Shareable Signed APK, App Icons & Local Wi-Fi Installer**.


### [Step 20] - Phase M4 Implementation: Signed Multi-ABI Release APK, Matching App Icons & Built-in Wi-Fi APK Installer (2026-12-20 19:15)
- **Goal:** Package SyncTheater into a polished, easily shareable Mac + Android MVP with matching app icons, a signed `1.0.0-mvp` multi-ABI Android Release APK, zero-USB HTTP APK sharing (`:9001`) built right into `SyncTheaterHost.app`, and `INSTALL.md`.
- **Files Created/Modified:**
  - `.gitignore`
  - `ROADMAP.md`
  - `PROGRESS_LOG.md`
  - `INSTALL.md`
  - `native/client-android/app/build.gradle.kts`
  - `native/client-android/app/src/main/AndroidManifest.xml`
  - `native/client-android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml`
  - `native/client-android/app/src/main/res/mipmap-anydpi-v26/ic_launcher_round.xml`
  - `native/client-android/app/src/main/res/drawable/ic_launcher_background.xml`
  - `native/client-android/app/src/main/res/drawable/ic_launcher_foreground.xml`
  - `native/client-android/scripts/build-android-release.sh`
  - `native/host-mac/Sources/SyncHostCore/ApkHttpServer.swift`
  - `native/host-mac/Tests/SyncHostCoreTests/SyncHostCoreTests.swift`
  - `native/host-mac/Sources/SyncTheaterHost/Info.plist`
  - `native/host-mac/Sources/SyncTheaterHost/SyncHostViewModel.swift`
  - `native/host-mac/Sources/SyncTheaterHost/SyncTheaterHostApp.swift`
  - `native/host-mac/scripts/generate-mac-icon.swift`
  - `native/host-mac/scripts/build-mac-app.sh`
- **Key Technical Decisions:**
  - Built matching vector/CoreGraphics icons (Deep Pine `#283C3E` + Coral `#EE9B8C` / Sky `#A2CFDC` sound arcs + Mint `#84C38B` speaker medallion) for both Android Adaptive Icons and macOS `AppIcon.icns`.
  - Configured signed multi-ABI (`arm64-v8a` + `armeabi-v7a`) Android Release builds (`1.0.0-mvp`) via `build-android-release.sh` (auto-generating a gitignored local release keystore if absent and outputting `native/client-android/dist/SyncTheater-1.0.0-mvp.apk`, compiled with release CMake optimizations for `libopus`).
  - Built `ApkHttpServer` (`port 9001`) directly into `SyncHostCore` and bundled `Resources/SyncTheater.apk` inside `SyncTheaterHost.app` so friends scan the **Get Android App** QR with any phone camera, download `SyncTheater.apk` over Wi-Fi, install, and join immediately.
- **How to Verify:**
  - Automated: `./native/client-android/scripts/build-android-release.sh` built `SyncTheater-1.0.0-mvp.apk` (`41M`, signed), `swift test` passed `7/7` tests (including `ApkHttpServer`), `./native/host-mac/scripts/build-mac-app.sh` generated `AppIcon.icns` and bundled `Resources/SyncTheater.apk` into `SyncTheaterHost.app`, and `curl -sI http://127.0.0.1:9001/SyncTheater.apk` returned `200 OK` (`Content-Length: 42616658`).
  - Local Party Test: Open `SyncTheaterHost.app` on your Mac, tap the top-right **QR** button, switch to **Get Android App**, scan with a friend's phone camera (or open `http://<MAC_IP>:9001/` in Chrome), download & install `SyncTheater.apk`, then connect and play live synced audio.
- **Next Up:** Wait for user verification of the Mac + Android MVP install/share flow before starting **Phase N4: Windows WASAPI Loopback**.


### [Step 21] - Unified SyncTheater Portal Website (Mac + Android Downloads & Restyled Website Mode) (2026-12-20 19:25)
- **Goal:** Create an elegant unified website matching the calm landscape SyncTheater UI that provides one-click downloads for both the macOS Host app (`SyncTheaterHost-macOS.zip`) and Android APK (`SyncTheater-1.0.0-mvp.apk`), alongside full zero-install Website Mode (`/host` and `/guest`).
- **Files Created/Modified:**
  - `native/host-mac/scripts/build-mac-app.sh`
  - `server/src/index.ts`
  - `client/index.html`
  - `client/src/App.tsx`
  - `client/src/components/CalmChrome.tsx`
  - `client/src/pages/LandingPage.tsx`
  - `client/src/pages/HostPage.tsx`
  - `client/src/pages/GuestPage.tsx`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Updated `build-mac-app.sh` to package `SyncTheaterHost.app` into `SyncTheaterHost-macOS.zip` via `ditto -c -k --keepParent` so macOS bundle metadata, code signature, and Unix permissions stay intact on download.
  - Added `/api/downloads`, `/api/downloads/mac`, and `/api/downloads/android` Express routes in `server/src/index.ts` returning availability, byte sizes, and streaming attachments for both `SyncTheaterHost-macOS.zip` (`~11.1 MB`) and `SyncTheater-1.0.0-mvp.apk` (`~40.6 MB`).
  - Made `/` the unified Landing & Downloads Portal (`LandingPage.tsx`), moved Browser Host Console to `/host` (`HostPage.tsx`), kept Browser Guest Mode at `/guest` (`GuestPage.tsx`), and shared `CalmScenicHero` + `MedallionCard` (`CalmChrome.tsx`) across all three pages with matching misty sky, mountain/pine SVG landscape, `#283C3E` Deep Pine stage, Pastel Sky/Sage tiles, and crisp `#F6F8F7` sheet cards while preserving 100% of Phase 1–4 web audio/WebRTC/spatial features.
- **How to Verify:**
  - Automated: `npm run typecheck && npm run build` passed (`tsc`, `vite build` 41 modules); smoke test on `NODE_ENV=production node server/dist/index.js` confirmed `/api/downloads`, `/api/downloads/mac` (`200 OK`), `/api/downloads/android` (`200 OK`), `/`, `/host`, and `/guest` all return HTTP `200`.
  - Local Browser Test: Run `npm run dev` (or `NODE_ENV=production PORT=3001 node server/dist/index.js`), open `http://localhost:5173/` (or `http://localhost:3001/`), test both download buttons and the Android APK / Web Guest QR switcher, and switch to **Web Host** (`/host`) and **Web Guest** (`/guest`) from the top navigation bar.
- **Next Up:** Wait for user review of the unified website & downloads portal before proceeding to **Phase N4: Windows WASAPI Loopback**.


### [Step 22] - Fix APK Install Compatibility, Enable R8 Shrinking (41 MB -> 3.4 MB), v3 Signing & `.debug` Suffix (2026-12-20 19:54)
- **Goal:** Eliminate release APK install conflicts against existing debug builds, shrink the bloated 39 MB icon DEX payload so Google Play Protect scans quickly, and ensure 16 KB zipalign + APK Signature Scheme v3 verification.
- **Files Created/Modified:**
  - `native/client-android/app/proguard-rules.pro`
  - `native/client-android/app/build.gradle.kts`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Inspected `SyncTheater-1.0.0-mvp.apk` (`41M`) and found 39.04 MB in `classes.dex`/`classes2.dex` from unshrunk `material-icons-extended`, which slows/stalls Play Protect scans, alongside `applicationId` collision (`com.synctheater.client`) against previously installed debug builds signed with the Android Studio debug keystore.
  - Enabled `isMinifyEnabled = true` and `isShrinkResources = true` with `proguard-rules.pro` preserving `NativeSyncClient` (`onNativeSnapshot` + `native*` JNI symbols), `SyncPlaybackService`, `MainActivity`, and ZXing classes—reducing the signed multi-ABI APK from `41M` down to `3.4M`.
  - Added `applicationIdSuffix = ".debug"` to `buildTypes.debug`, bumped `versionCode = 4`, and enabled APK Signature Scheme v3 (`enableV3Signing = true`), verified via `apksigner verify` and `zipalign -c -P 16 4`, then rebundled `SyncTheaterHost.app` and `SyncTheaterHost-macOS.zip`.
- **How to Verify:**
  - Uninstall any older debug build (`SyncTheater` / `SyncTheater Native`) from your Motorola phone first (to clear the old debug signature), then install the new `3.4M` `SyncTheater-1.0.0-mvp.apk` from `http://<MAC_IP>:9001/` or `http://<MAC_IP>:5173/api/downloads/android` (if Play Protect prompts, tap **More details → Install anyway** after the quick scan).
- **Next Up:** Wait for user confirmation that the `3.4M` signed APK installs and runs cleanly on Android before proceeding to **Phase N4: Windows WASAPI Loopback**.


### [Step 23] - Phase X1 Implementation: Mac Speaker Mode ("Join as Speaker"), Opus Decoder & Cross-Platform Discovery (2026-12-20 22:29)
- **Goal:** Enable `SyncTheaterHost.app` to act not only as a Host, but also as a synchronized room speaker (`Mac → Mac` or `Android → Mac`) using the shared `sync_packet.h` protocol.
- **Files Created/Modified:**
  - `ROADMAP.md`
  - `PROGRESS_LOG.md`
  - `native/protocol/sync_packet.h`
  - `native/host-mac/Sources/CSyncOpus/include/csync_opus.h`
  - `native/host-mac/Sources/CSyncOpus/csync_opus.c`
  - `native/host-mac/Sources/SyncHostCore/OpusDecoder.swift`
  - `native/host-mac/Sources/SyncHostCore/HostTonePlayer.swift`
  - `native/host-mac/Sources/SyncHostCore/UdpHostServer.swift`
  - `native/host-mac/Sources/SyncHostCore/UdpSpeakerClient.swift`
  - `native/host-mac/Sources/SyncTheaterHost/SyncHostViewModel.swift`
  - `native/host-mac/Sources/SyncTheaterHost/MacSpeakerView.swift`
  - `native/host-mac/Sources/SyncTheaterHost/SyncTheaterHostApp.swift`
  - `native/host-mac/Tests/SyncHostCoreTests/SyncHostCoreTests.swift`
- **Key Technical Decisions:**
  - Added `SyncHostPlatform` (`macOS = 1`, `Android = 2`, `Windows = 3`) in `sync_packet.h` carried in `SyncPacketHeader.meta` on `SYNC_PKT_DISCOVER_ACK` so the 36-byte `SyncDiscoverAckPayload` remains unchanged and backward-compatible.
  - Added `SyncOpusDecoder` to `CSyncOpus` and `OpusStreamDecoder` (`decodePacket` + `concealLoss` PLC), plus hardware presentation-latency subtraction and `< 3 ms` / `3–45 ms` / `> 45 ms` drift smoothing + RMS level metering inside `HostTonePlayer`.
  - Implemented `UdpSpeakerClient` (UDP broadcast discovery across active IPv4 interfaces, `REGISTER`, `HEARTBEAT`, 15-ping NTP burst + 8s background EMA clock sync, `DEVICE_CONFIG`, `TEST_TONE`, and `AUDIO_OPUS` PLC playback) and added a **Host Room | Join as Speaker** segmented mode switcher in `SyncTheaterHost.app` (`MacSpeakerStageView`).
- **How to Verify:**
  - Automated: `swift test` passed **9/9 tests** in 1 suite (including `OpusStreamDecoder` round-trip/PLC and `UdpSpeakerClient` loopback registration/sync/config), and `./native/host-mac/scripts/build-mac-app.sh` rebuilt `SyncTheaterHost.app` + `SyncTheaterHost-macOS.zip` cleanly.
  - Local Test: Open `SyncTheaterHost.app` (running `PID 4843`), toggle **Join as Speaker** at the top to test LAN host discovery / manual connect (`127.0.0.1:9000` if testing against `SyncHostCLI`, or another Mac on Wi-Fi), and toggle back to **Host Room** to host your Android phone.
- **Next Up:** Wait for user confirmation of Phase X1 before building **Phase X2: Android Host Mode (Local Media + `AudioPlaybackCapture` System Audio + Built-in APK Share)**.


### [Step 24] - Phase X2 Implementation: Android Host Mode (`AudioPlaybackCapture`, Local Audio Files, `:9001` APK Share & Host Dashboard) (2026-12-20 22:53)
- **Goal:** Enable any Android phone running SyncTheater to host synchronized audio rooms (`Android → Android` and `Android → Mac`), broadcast either Android 10+ OS audio via `AudioPlaybackCapture` or local audio files (`MediaExtractor` + `MediaCodec`), and share its own APK over Wi-Fi/Hotspot on port `:9001`.
- **Files Created/Modified:**
  - `ROADMAP.md`
  - `PROGRESS_LOG.md`
  - `native/client-android/app/src/main/AndroidManifest.xml`
  - `native/client-android/app/src/main/cpp/sync_client.cpp`
  - `native/client-android/app/src/main/java/com/synctheater/client/PhoneIpDiscovery.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/AndroidApkHttpServer.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/HostAudioSources.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/NativeSyncClient.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/SyncPlaybackService.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/ui/HostScreen.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/ui/JoinScreen.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/MainActivity.kt`
- **Key Technical Decisions:**
  - Implemented `UdpHostSession` directly inside C++ (`sync_client.cpp`) using a non-blocking UDP server (`INADDR_ANY:port`), 48 kHz 10 ms stereo `OpusEncoder` (`128 kbps`, FEC enabled, 10% packet loss hint), NTP `SYNC_PING`/`SYNC_PONG`, `DISCOVER`/`DISCOVER_ACK` (tagged with platform `2 = Android`), 6s node eviction, `TEST_TONE`, per-node spatial config pushes (`DEVICE_CONFIG`), and Host-as-a-Node delayed playback (`EnqueuePcm48kFrame`) on the same AAudio engine.
  - Added two Android audio capture paths in `HostAudioSources.kt`: `PlaybackAudioCapturer` (`MediaProjection` + `AudioPlaybackCaptureConfiguration` API 29+ with 48 kHz stereo `AudioRecord` + silence/DRM warning) and `LocalFileAudioStreamer` (`MediaExtractor` + `MediaCodec` + linear resampler to 48 kHz stereo with Play/Pause/Seek).
  - Updated `SyncPlaybackService` to enforce mutual exclusion between speaker mode (`activeClient`) and host mode (`activeHost`), promote foreground service type to `mediaPlayback|mediaProjection` only after `MediaProjection` user consent (Android 14+ requirement), and serve the installed APK (`applicationInfo.sourceDir`) on HTTP `:9001` via `AndroidApkHttpServer`.
  - Built `HostDashboardScreen` (`HostScreen.kt`) in the Calm Landscape palette with Mode Pill switcher (`Join Room` | `Host Room`), live RMS meter, System Audio / Music File controls, toggleable ZXing QR (`synctheater://<ip>:<port>` Room Join and `http://<ip>:9001/` APK Share), LAN/Hotspot interface picker, presets, and per-speaker Role/Volume/HPF/Offset cards; also surfaced platform badges (`macOS` / `Android` / `Windows`) on `JoinScreen`.
- **How to Verify:**
  - Automated: `./gradlew :app:assembleDebug` succeeded, `./native/client-android/scripts/build-android-release.sh` produced the signed `3.9M` R8 APK (`SyncTheater-1.0.0-mvp.apk`) verified with `zipalign -c -P 16 4` and `apksigner verify` (v2 + v3), `./native/host-mac/scripts/build-mac-app.sh` bundled the updated APK into `SyncTheaterHost.app` + `SyncTheaterHost-macOS.zip`, and `swift test --package-path native/host-mac` passed **9/9 tests**.
  - Local Cross-Platform Test (**Android → Mac** and **Android → Android**):
    1. Install/update `SyncTheater-1.0.0-mvp.apk` (`3.9M`) on your phone (`http://<MAC_IP>:9001/` from the updated `SyncTheaterHost.app` "Get Android App" QR, or ADB USB).
    2. On the Android phone, tap **Host Room** at the top → it opens your UDP host (`:9000`) and APK share server (`:9001`) and displays the Room QR code.
    3. On your Mac (`SyncTheaterHost.app`), switch to **Join as Speaker** (Phase X1) and click the discovered **Android** host (or enter your phone's IP) → tap **880 Hz Test Pulse** on the phone to verify tight lock, then tap **Music File** (for guaranteed playback on any app/file) or **System Audio** (YouTube / Chrome / VLC / DRM-free audio).
- **Next Up:** Wait for user verification of Phase X2 (`Android → Mac` / `Android → Android`) before proceeding to **Phase N4: Windows WASAPI Loopback**.


### [Step 25] - Phase X2 Diagnostics & Bug Fixes: Eliminate System Audio Loopback Echo, Fix Clock-Sync Packet-Drop Deadlock, and Improve Keep-Alive & Status UI (2026-12-21 01:09)
- **Goal:** Fix all three issues observed during initial `Android Host → Mac Speaker` testing: (1) phone audio repeating endlessly on the phone, (2) Mac showing "Connected" with zero sound while disappearing from Phone's speaker list, and (3) zero sound / test beeps on MacBook speakers.
- **Files Created/Modified:**
  - `native/client-android/app/src/main/java/com/synctheater/client/HostAudioSources.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/SyncPlaybackService.kt`
  - `native/client-android/app/src/main/cpp/sync_client.cpp`
  - `native/client-android/app/src/main/java/com/synctheater/client/ui/HostScreen.kt`
  - `native/host-mac/Sources/SyncHostCore/HostTonePlayer.swift`
  - `native/host-mac/Sources/SyncHostCore/UdpSpeakerClient.swift`
  - `native/host-mac/Sources/SyncHostCore/UdpHostServer.swift`
  - `native/host-mac/Sources/SyncTheaterHost/MacSpeakerView.swift`
  - `native/host-mac/Tests/SyncHostCoreTests/SyncHostCoreTests.swift`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - **Root Cause & Fix #1 (Phone self-repeating feedback echo):** `AudioPlaybackCaptureConfiguration.Builder` did not call `.excludeUid(Process.myUid())`, so `PlaybackAudioCapturer` captured SyncTheater's own `hostPlayer_` (`AAUDIO_USAGE_MEDIA`) output, delayed it by `leadTimeMs`, re-captured it, and looped infinitely. Added `.excludeUid(Process.myUid())`, registered a required Android 14+ `MediaProjection.Callback`, auto-muted `hostPlayer_` on System Audio start (since Android does not mute third-party source apps at `0 ms`), stopped stealing `AUDIOFOCUS_GAIN` on `Host Room` start (only requesting focus during Local Music File playback), and added `hostStateLock` around `hostSnapshot` updates.
  - **Root Cause & Fix #2 (Mac silent while "Connected" & Sync Deadlock):** Both `UdpSpeakerClient.swift` and `sync_client.cpp` required all 15/15 `SYNC_PONG` packets before setting `isSynced = true`; losing even 1 UDP ping out of 15 kept `isSynced == false` and silently dropped 100% of `TEST_TONE` and `AUDIO_OPUS` packets. Added immediate provisional sync on the first `SYNC_PONG` plus a `550 ms` burst completion deadline (and `1.5s` retry if empty), prevented `.heartbeatAck` from overwriting `"streaming"`, added `HostTonePlayer.ensureRunning()`, and tracked `playedFrames` / `lateDrops`.
  - **Root Cause & Fix #3 (Node eviction mismatch & honest UI):** Both Android (`sync_client.cpp`) and Mac (`UdpHostServer.swift`) Hosts now refresh `lastSeenUs` on `SYNC_PING`, emit `SYNC_PKT_UNREGISTER` if an evicted/unknown node sends `HEARTBEAT` so remote speakers immediately re-register instead of showing stale `"Connected"`, and speakers send `HEARTBEAT` every `1.5s`. Surfaced a top-level `Speakers Connected` banner on Android `HostScreen.kt` and accurate `Searching / Reconnecting` + `Rx / Played / Late` telemetry on `MacSpeakerView.swift`.
- **How to Verify:**
  - Automated: `swift test --package-path native/host-mac` passed **10/10 tests** (new `Phase X2` test explicitly verifies `-438s` cross-device clock skew + intentionally dropped ping #7 still syncs and plays `>= 8` Opus frames with `0` late drops). Signed `3.9M` R8 APK (`SyncTheater-1.0.0-mvp.apk`) passed `zipalign -c -P 16 4` and `apksigner verify` (v2 + v3), and `build-mac-app.sh` bundled it into `SyncTheaterHost.app` (relaunched as `PID 10226`).
  - Manual Test: Re-install the updated APK on your phone from `SyncTheaterHost.app` (`Get Android App` QR on `:9001`), switch Phone to **Host Room**, switch Mac to **Join as Speaker**, confirm Phone's top `Speakers Connected (1)` shows your Mac and Mac shows `RTT` + `SYNCED`, test **880 Hz Test Pulse**, then test **Music File** and **System Audio**.
- **Next Up:** Wait for user verification of the fixed `Android → Mac` audio/beep/echo behavior before proceeding to **Phase N4: Windows WASAPI Loopback**.


### [Step 26] - Phase X2 Acoustic Alignment & Echo-Guard Polish (`v1.0.1-host`) (2026-12-21 01:23)
- **Goal:** Eliminate Mac speaker lag behind Android Host System Audio playback (`~180–230 ms` gap), lock Echo Guard in System Audio mode so the phone never outputs a 2nd delayed stream, and widen Mac fine-tune offset (`-250..+250 ms`).
- **Files Created/Modified:**
  - `native/client-android/app/build.gradle.kts`
  - `native/client-android/app/src/main/java/com/synctheater/client/HostAudioSources.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/SyncPlaybackService.kt`
  - `native/client-android/app/src/main/cpp/sync_client.cpp`
  - `native/client-android/app/src/main/java/com/synctheater/client/ui/HostScreen.kt`
  - `native/host-mac/Sources/SyncHostCore/HostTonePlayer.swift`
  - `native/host-mac/Sources/SyncHostCore/UdpSpeakerClient.swift`
  - `native/host-mac/Sources/SyncTheaterHost/SyncHostViewModel.swift`
  - `native/host-mac/Sources/SyncTheaterHost/MacSpeakerView.swift`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - **System Audio vs Music File Lead Timing:** When capturing third-party apps via `AudioPlaybackCapture`, Android continues playing the source app directly on the phone speaker (`~50–80 ms` HAL delay) and cannot be muted by another app. Previously stamping capture + `200 ms` lead made Mac speakers lag `~165–200 ms` behind the phone. Lowered `SetLeadTimeMs` minimum to `15 ms` (`15–400 ms`), tightened `PlaybackAudioCapturer`'s `AudioRecord` buffer (`3x` frames) and `PushPcm48k` stamp deadband (`20 ms`), auto-selected `25 ms` lead in `startHostCapture` (so capture + `25 ms` + Wi-Fi + CoreAudio's `1.25 ms` presentation latency lands right on top of the phone speaker), and `120 ms` lead in `startHostFile`.
  - **System Audio Echo-Guard Lock:** Locked `hostPlayer_` muted whenever `captureSource == "system"` (preventing accidental unmute from spawning a 2nd delayed output stream in the phone itself) and skipped unnecessary `hostPlayer_.EnqueuePcm48kFrame` work while muted. Kept unmuted Host-as-a-Node sync active for **Music File** mode, where tapping **Host Muted** completely silences the phone.
  - **Mac Speaker Buffer & Calibration:** Fixed `HostTonePlayer.enqueueLiveFrame` so it evaluates late drops after drift correction (with a `25 ms` startup cushion on frame 1), snapped `UdpSpeakerClient` directly to the median clock offset after the first full ping burst (`hasFullSyncBurst`), widened Mac **Speaker Offset** slider to `-250..+250 ms`, and bumped Android to `versionCode = 5` / `versionName = "1.0.1-host"` visible on the Host header (`HOST v1.0.1`).
- **How to Verify:**
  - Automated: `swift test --package-path native/host-mac` passed **10/10 tests**, `build-android-release.sh` built signed `3.9M` R8 APK (`versionCode = 5`), `zipalign -c -P 16 4` & `apksigner verify` (v2+v3) passed, and `build-mac-app.sh` bundled it into `SyncTheaterHost.app` (`PID 11488`).
  - Manual Test: Install the updated `v1.0.1-host` APK from `SyncTheaterHost.app` (`Show QR → Get Android App`), confirm `HOST v1.0.1` shows on your phone's Host header, test **Music File** (full mutual Mute & zero echo between Phone + Mac) and **System Audio** (`25 ms` Low-Lag + Echo Guard ON, fine-tuning Mac's `-250..+250 ms` slider if needed for room alignment).
- **Next Up:** Wait for user verification before moving to **Phase N4: Windows WASAPI Loopback**.


### [Step 27] - Fix Mac Speaker Audio Gaps (Timestamp Deadband, 50 ms System Audio Lead & Jitter Cushion) (2026-12-21 01:32)
- **Goal:** Eliminate intermittent silence gaps/spaces on MacBook speakers when streaming from an Android Host.
- **Files Created/Modified:**
  - `native/client-android/app/src/main/cpp/sync_client.cpp`
  - `native/client-android/app/src/main/java/com/synctheater/client/SyncPlaybackService.kt`
  - `native/host-mac/Sources/SyncHostCore/HostTonePlayer.swift`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Widened `PushPcm48k` timestamp re-anchor deadband in `sync_client.cpp` from `20 ms` to `80 ms` so normal Android `AudioRecord` scheduler wake-up jitter never forces forward timestamp jumps that create silence gaps in the Mac ring buffer.
  - Raised `System Audio` default lead time in `SyncPlaybackService.kt` from `25 ms` to `50 ms` so campus/hotspot Wi-Fi jitter doesn't starve the playback buffer.
  - Widened `HostTonePlayer.enqueueLiveFrame` smooth-nudge ceiling from `45 ms` to `75 ms` and added a `<= 35 ms` late-arrival recovery write (`renderedSamples + 96`) instead of dropping packets into silence gaps.
- **How to Verify:**
  - Automated: `swift test --package-path native/host-mac` passed **10/10 tests**, `build-android-release.sh` built signed `3.9M` APK, and `build-mac-app.sh` bundled and relaunched `SyncTheaterHost.app`.
  - Manual Test: Update phone APK via `Get Android App (:9001)` in `SyncTheaterHost.app` if testing `System Audio`, or test directly in **Join as Speaker** on Mac; verify continuous, gap-free audio playback and `Late 0` in **Audio Pipeline Telemetry**.
- **Next Up:** Wait for user confirmation before proceeding to **Phase N4: Windows WASAPI Loopback**.


### [Step 28] - Jitter & Low-Lag Polish Pack (Linear Interpolation, 3-Slot Reorder Buffer, IP_TOS QoS & Quick-Nudge) (2026-12-21 12:56)
- **Goal:** Eliminate residual micro-jitter and reduce end-to-end delay when MacBook acts as a speaker for Android Host.
- **Files Created/Modified:**
  - `native/host-mac/Sources/SyncHostCore/HostTonePlayer.swift`
  - `native/host-mac/Sources/SyncHostCore/UdpSpeakerClient.swift`
  - `native/host-mac/Sources/SyncHostCore/UdpHostServer.swift`
  - `native/host-mac/Sources/SyncTheaterHost/MacSpeakerView.swift`
  - `native/client-android/app/src/main/cpp/sync_client.cpp`
  - `native/client-android/app/src/main/java/com/synctheater/client/HostAudioSources.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/SyncPlaybackService.kt`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Replaced nearest-neighbor sample dropping in `HostTonePlayer.enqueueLiveFrame` with linear interpolation across `10 ms` frames and a gentler `> 6 ms` (`±1` sample) nudge threshold.
  - Added a 3-slot (`30 ms`) sequence reorder buffer in `UdpSpeakerClient.handleAudioOpus` so out-of-order Wi-Fi packets snap back in order without false Opus PLC.
  - Enabled `IP_TOS = 0xB8` (DSCP EF / `IPTOS_LOWDELAY`) on UDP audio sockets in `UdpSpeakerClient`, `UdpHostServer`, and `sync_client.cpp` for Wi-Fi WMM audio prioritization.
  - Tightened `PlaybackAudioCapturer` `AudioRecord` buffer (`2x` chunks = `20 ms`), set System Audio default lead time to `35 ms`, and added `-10 ms` / `+10 ms` quick-nudge buttons in `MacSpeakerView.swift`.
- **How to Verify:**
  - Automated: `swift test --package-path native/host-mac` passed **10/10 tests**, `build-android-release.sh` built signed `3.9M` APK, and `build-mac-app.sh` bundled and relaunched `SyncTheaterHost.app`.
  - Manual Test: Update phone APK via `Get Android App (:9001)` in `SyncTheaterHost.app`, switch Mac to **Join as Speaker**, and use `-10 ms` / `+10 ms` quick-nudge buttons if needed to lock room alignment.
- **Next Up:** Wait for user confirmation before proceeding to **Phase N4: Windows WASAPI Loopback**.


### [Step 29] - Fix UdpSpeakerClient `UInt32` Sequence Reorder Overflow Crash (2026-12-21 13:01)
- **Goal:** Fix the `EXC_BREAKPOINT` (`arithmetic overflow`) crash at `UdpSpeakerClient.swift:594` triggered when flushing buffered out-of-order Opus packets.
- **Files Created/Modified:**
  - `native/host-mac/Sources/SyncHostCore/UdpSpeakerClient.swift`
  - `native/host-mac/Tests/SyncHostCoreTests/SyncHostCoreTests.swift`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - When flushing consecutive buffered packets inside the `reorderBuffer` drain loop, `expectedOpusSeq` could advance past `packet.seq`, causing `(packet.seq - expectedOpusSeq)` on `UInt32` to underflow and trap.
  - Guarded the loop with `expectedOpusSeq < packet.seq`, switched gap math to signed `Int64`, and added automatic stream re-anchoring if the host restarts its sequence numbering.
  - Added out-of-order + gap sequence (`[1, 3, 2, 5, 6, 7, 8, 9, 10]`) regression coverage to `speakerClientAudioAndSkewTest`.
- **How to Verify:**
  - Automated: `swift test --package-path native/host-mac` passed **10/10 tests**, and `build-mac-app.sh` rebuilt and relaunched `SyncTheaterHost.app`.
  - Manual Test: Switch `SyncTheaterHost.app` back to **Join as Speaker**, connect to your phone, and stream **System Audio** / **Music File** — verify smooth playback with zero crashes.
- **Next Up:** Wait for user verification before proceeding to **Phase N4: Windows WASAPI Loopback**.


### [Step 30] - Fix Android Music File Startup State Bug (`onEnded` Separation) (2026-12-21 13:20)
- **Goal:** Fix **Music File** mode not streaming when picking a local MP3/M4A/WAV file on Android Host.
- **Files Created/Modified:**
  - `native/client-android/app/src/main/java/com/synctheater/client/HostAudioSources.kt`
  - `native/client-android/app/src/main/java/com/synctheater/client/SyncPlaybackService.kt`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - `LocalFileAudioStreamer.start(uri)` called `stop()`, which emitted `LocalTrackState(isPlaying = false, error = null)` before the decoder thread started; `SyncPlaybackService.startHostFile` treated that as track completion and immediately called `activeHost?.setHostStreaming(false)`.
  - Added `stop(notify = false)` on startup, emitted initial `isPlaying = true` immediately, and introduced an explicit `onEnded` callback triggered only on natural EOF.
- **How to Verify:**
  - Automated: `./native/client-android/scripts/build-android-release.sh` built signed `3.9M` APK (`BUILD SUCCESSFUL`), bundled into `SyncTheaterHost.app` via `build-mac-app.sh`.
  - Manual Test: Update phone APK via `Get Android App (:9001)`, open **Host Room → Music File**, pick any audio track, and confirm both Phone and Mac play synchronously without early stop.
- **Next Up:** Wait for user verification of Music File mode and choice on the next smoothness/jitter upgrade or **Phase N4: Windows WASAPI Loopback**.


### [Step 31] - Wait-Free CoreAudio Ring Buffer, Opus In-Band FEC Recovery & Adaptive Jitter Cushion (2026-12-21 14:17)
- **Goal:** Eliminate CoreAudio render lock contention, replace blind PLC silence-guessing with real Opus in-band FEC audio recovery, and dynamically adapt to Wi-Fi burst spikes without adding fixed lag.
- **Files Created/Modified:**
  - `native/host-mac/Sources/CSyncOpus/include/csync_opus.h`
  - `native/host-mac/Sources/CSyncOpus/csync_opus.c`
  - `native/host-mac/Sources/SyncHostCore/OpusDecoder.swift`
  - `native/host-mac/Sources/SyncHostCore/HostTonePlayer.swift`
  - `native/host-mac/Sources/SyncHostCore/UdpSpeakerClient.swift`
  - `native/host-mac/Tests/SyncHostCoreTests/SyncHostCoreTests.swift`
  - `native/client-android/app/src/main/cpp/sync_client.cpp`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Added C11 `<stdatomic.h>` `SyncAtomicCursor` (`rendered_samples` + `last_callback_us`) and pre-allocated raw `UnsafeMutablePointer<Float>` stereo ring storage in `HostTonePlayer.swift` so CoreAudio's `AVAudioSourceNode` render thread never blocks on network frame writes (`producerLock` vs `configLock` separation).
  - Enabled `OPUS_SET_PACKET_LOSS_PERC(10)` on both Mac and Android encoders (`csync_opus.c` and `sync_client.cpp`) and added true LBRR in-band FEC decoding (`decode_fec = 1`) via `OpusStreamDecoder.decodeFec(nextPacketBytes:)` (`UdpSpeakerClient.swift`) and `AAudioLivePlayer::EnqueueOpusPacket` (`sync_client.cpp`).
  - Added an `adaptiveExtraDelayMs` cushion (`0..+25 ms`) in `HostTonePlayer.enqueueLiveFrame` that expands `+3 ms` when Wi-Fi spikes occur and smoothly decays `-1 ms` per 200 clean consecutive frames.
- **How to Verify:**
  - Automated: `swift test --package-path native/host-mac` passed **10/10 tests** in `0.499s` (covering `decodeFec`, wait-free ring cursor, out-of-order reorder buffer, and `-438s` cross-clock skew). `./native/client-android/scripts/build-android-release.sh` built signed `3.9M` APK, bundled into `SyncTheaterHost.app` via `build-mac-app.sh`.
  - Manual Test: Update phone APK via `Get Android App (:9001)` in `SyncTheaterHost.app`, then test both **Music File** and **System Audio** (`Join as Speaker` on Mac).
- **Next Up:** Wait for user verification before proceeding to **Phase N4: Windows WASAPI Loopback**.


### [Step 32] - Saved Speaker Calibration Profiles, Live Wi-Fi Health Badge & Auto IP Refresh (2026-12-21 16:10)
- **Goal:** Persist Mac speaker fine-tune offset across sessions, surface live Wi-Fi signal health in Mac Speaker telemetry, and auto-refresh Android Host LAN/Hotspot IP on room launch.
- **Files Created/Modified:**
  - `native/host-mac/Sources/SyncTheaterHost/SyncHostViewModel.swift`
  - `native/host-mac/Sources/SyncTheaterHost/MacSpeakerView.swift`
  - `native/client-android/app/src/main/java/com/synctheater/client/ui/HostScreen.kt`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Persisted `speakerOffsetMs` in `UserDefaults.standard` (`synctheater.speakerOffsetMs`) so Mac speaker calibration survives app restarts.
  - Added a `Wi-Fi: Smooth / Fair / Jittery` pill in `MacSpeakerView.swift` driven by `medianRttMs` and `lateDrops`.
  - Added `LaunchedEffect(hostState.isHosting)` in `HostScreen.kt` to auto-refresh `PhoneIpDiscovery.detectLanIps()` when hosting starts.
- **How to Verify:**
  - Automated: `swift test --package-path native/host-mac` passed **10/10 tests**, `build-android-release.sh` built signed `3.9M` APK, and `build-mac-app.sh` bundled and relaunched `SyncTheaterHost.app`.
  - Manual Test: Update phone APK via `Get Android App (:9001)`, adjust Mac Speaker Offset, quit and reopen `SyncTheaterHost.app` to confirm offset is remembered, and observe the `Wi-Fi: Smooth` badge while streaming.
- **Next Up:** Wait for user confirmation before proceeding to **Phase N4: Windows WASAPI Loopback** (or Android Music Queue if desired).


### [Step 33] - macOS Host Music Queue (`LocalFilePlayer.swift` + SwiftUI Playlist Controls) (2026-12-21 16:23)
- **Goal:** Add a synchronized multi-track Music Queue directly inside `SyncTheaterHost.app` so Mac Hosts can stream MP3/WAV/M4A/FLAC playlists to all speakers with Play/Pause/Prev/Next/Seek controls.
- **Files Created/Modified:**
  - `native/host-mac/Sources/SyncHostCore/LocalFilePlayer.swift`
  - `native/host-mac/Sources/SyncTheaterHost/SyncHostViewModel.swift`
  - `native/host-mac/Sources/SyncTheaterHost/SyncTheaterHostApp.swift`
  - `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Used `AVAudioFile` + `AVAudioConverter` to decode local audio files into 48 kHz stereo `Float32`, pacing `10 ms` Opus frames to `UdpHostServer` and `HostTonePlayer` while enforcing mutual exclusion with `SystemAudioTap`.
  - Added a **Music Queue** card in `SyncTheaterHostApp.swift` (`+ Add Songs`, `Prev`, `Pause/Resume`, `Next`, `Stop`, `Clear`, seek slider, and clickable track list).
- **How to Verify:**
  - Automated: `swift test --package-path native/host-mac` passed **10/10 tests**, and `build-mac-app.sh` rebuilt and relaunched `SyncTheaterHost.app`.
  - Manual Test: In `SyncTheaterHost.app` (**Host Room**), click **+ Add Songs**, pick 1+ audio files, and verify synchronized playback across Mac and connected Android speakers.
- **Next Up:** Wait for user confirmation before proceeding to **Phase N4: Windows WASAPI Loopback**.


### [Step 34] - Phase N4: Windows WASAPI Loopback Host & Speaker Mode (`native/host-win`) (2026-12-21 16:30)
- **Goal:** Implement the **Phase N4** Windows Host (WASAPI Loopback) and Windows Speaker Mode sharing the canonical 28-byte `sync_packet.h` UDP Unicast + 10 ms Opus protocol.
- **Files Created/Modified:**
  - `native/host-win/CMakeLists.txt`
  - `native/host-win/include/sync_win/platform_socket.hpp`, `src/platform_socket.cpp`
  - `native/host-win/include/sync_win/packet_codec.hpp`, `src/packet_codec.cpp`
  - `native/host-win/include/sync_win/node_registry.hpp`, `src/node_registry.cpp`
  - `native/host-win/include/sync_win/clock_sync.hpp`, `src/clock_sync.cpp`
  - `native/host-win/include/sync_win/audio_dsp.hpp`, `src/audio_dsp.cpp`
  - `native/host-win/include/sync_win/opus_codec.hpp`, `src/opus_codec.cpp`
  - `native/host-win/include/sync_win/host_session.hpp`, `src/host_session.cpp`
  - `native/host-win/include/sync_win/speaker_session.hpp`, `src/speaker_session.cpp`
  - `native/host-win/include/sync_win/wasapi_audio.hpp`, `src/wasapi_audio.cpp`
  - `native/host-win/src/main_win.cpp`
  - `native/host-win/tests/sync_win_core_tests.cpp`
  - `native/host-win/scripts/build-win.ps1`, `native/host-win/README.md`
  - `ROADMAP.md`, `PROGRESS_LOG.md`
- **Key Technical Decisions:**
  - Split the Windows implementation into a portable C++20 `sync_win_core` static library (Winsock2/POSIX UDP sockets, `PacketCodec`, `NodeRegistry`, `ClockSyncEstimator` + `DriftController`, `LinearStereoResampler` + `AudioDsp`, `OpusCodec`, `UdpHostSession`, `UdpSpeakerSession`) and a `#ifdef _WIN32` WASAPI layer (`WasapiLoopbackCapture` + `WasapiOutputPlayer`) using `IMMDeviceEnumerator`, `AUDCLNT_STREAMFLAGS_LOOPBACK`, and `MMCSS Pro Audio`.
  - Added idle silence-frame injection in `WasapiLoopbackCapture` so Windows render endpoints that pause when silent do not stall connected Android/Mac speakers, plus Opus PLC (`decode(nullptr, 0)`) and 6s host-timeout auto-reconnect in `UdpSpeakerSession`.
- **How to Verify:**
  - Automated (macOS): `cmake -S native/host-win -B native/host-win/build -G Ninja && cmake --build native/host-win/build && ctest --test-dir native/host-win/build --output-on-failure` and `./native/host-win/build/sync_win_core_tests` passed **6/6 tests** (`testPacketCodecAndStructSizes`, `testNodeRegistryLifecycle`, `testClockSyncAndDrift`, `testResamplerAndDsp`, `testOpusRoundTripAndPlc`, `testLiveUdpLoopbackHostToSpeaker`).
  - Manual Test (Windows PC): Run `.\native\host-win\scripts\build-win.ps1` in PowerShell with Visual Studio 2022 / CMake, launch `SyncTheaterWinHost.exe`, allow UDP port `9000` in Windows Defender Firewall, and test `host` + `s` (WASAPI Loopback) or `discover` + `join <ip>` (Speaker Mode).
- **Next Up:** Test `SyncTheaterWinHost.exe` on a Windows machine and report any WASAPI device/firewall feedback.
