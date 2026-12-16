# SyncTheater — Architectural Roadmap

## 1. Core Vision
**SyncTheater** is a zero-install, local Wi-Fi web application that turns 5+ phones and 3+ laptops on the same local network (or mobile hotspot) into a unified, sub-millisecond synchronized speaker array and spatial home theater.

### Track Strategy: Laptop Host First → Android Host Later
1. **Track 1 — Laptop Host ("Host-as-a-Server" / Share Whatever You Play):** The host laptop acts as a local wireless aux splitter / radio station. Whatever audio the host plays (Spotify, Netflix, YouTube, VLC, games) is captured and broadcast in sync to all connected nodes (phones/laptops), while guests remain 100% zero-install browser tabs.
2. **Track 2 — Android Host Expansion (Phase 6+):** Built *after* the Laptop Host track is complete, reusing the transport-agnostic guest sync and audio engines.

---

## 2. Core Architectural Principles

1. **Zero-Install Guest UX**
   - The Host runs a local server and displays a QR code pointing to the server's LAN IP.
   - Guests scan the QR code, open a browser tab, and tap **"Join Room"** (explicit user gesture required to unlock mobile Web Audio autoplay via `audioCtx.resume()`).
2. **Separated Control Plane & Audio Plane**
   - **MVP (Phases 1–3):** Audio assets are downloaded over fast local HTTP and decoded into memory (`AudioBuffer`). Playback is coordinated over raw WebSockets (`ws`) and scheduled locally via `AudioBufferSourceNode.start(when, offset)` for sub-millisecond accuracy.
   - **Live Mode (Phase 4):** Instead of raw PCM over TCP WebSockets (which suffers from head-of-line blocking on Wi-Fi) or cloud SFUs, capture tab/system audio via `getDisplayMedia()` and stream directly over **P2P WebRTC `RTCPeerConnection` (`iceServers: []`)** using the browser's native C++ UDP + Opus engine (SDP tuned for 128 kbps stereo music). Host routes its own local monitor through a tunable Web Audio `DelayNode` (`0–350 ms`) to match LAN WebRTC arrival latency.
3. **Clock Sync & Drift Correction**
   - **Initial Sync:** On join, run an NTP-style burst of 15 `SYNC_PING` / `SYNC_PONG` exchanges, discard the top 30% highest RTT outliers, and take the median clock offset.
   - **Continuous Drift Correction:** Background sync checks every 5s:
     - `< 5ms` drift: ignore (within perceptual threshold).
     - `5ms – 30ms` drift: smoothly nudge `playbackRate` (`0.995` – `1.005`) to catch up/slow down without audible clicks.
     - `> 30ms` drift: hard-reschedule playback position.
4. **Browser & Hardware Realities**
   - **Autoplay Lock:** Require an explicit user tap before creating/resuming `AudioContext`.
   - **Sleep Prevention:** Use the Screen Wake Lock API (`navigator.wakeLock`) when available so mobile browsers do not throttle timers or suspend audio.
   - **Hardware Latency Offset:** Provide a `-150ms` to `+150ms` manual fine-tune slider in MVP to compensate for device DAC/Bluetooth/speaker pipeline delays (automated in Post-MVP).
5. **Host-as-a-Node Rule (Live Mode)**
   - When streaming live audio, the host laptop must mute its own direct OS output and play audio through the *exact same delayed sync buffer* as the guest nodes so the laptop and phones fire together with zero echo.
6. **Bandwidth Awareness**
   - Phase 4 live streaming uses WebRTC's native **Opus (~128 kbps stereo)** codec over UDP so 8+ simultaneous nodes consume ~1 Mbps total on local Wi-Fi without TCP head-of-line blocking. Phase 5 extends capture from browser tabs to native OS desktop audio.
7. **Transport-Agnostic Modularity (Future-Proofing Rule)**
   - Keep the **Guest Audio Engine (`Engine.ts`)** and **Clock Sync Engine (`Sync.ts`)** cleanly decoupled from the network transport layer (WebSockets/HTTP). When Android Web Hosting (**WebRTC DataChannels**) is added in Phase 6+, 100% of the guest playback and clock sync code must be reusable without rewriting it.

---

## 3. Tech Stack
- **Backend:** Node.js, Express, `ws` (raw WebSockets for minimal framing/timing overhead), TypeScript.
- **Frontend:** React, Vite, TypeScript, Tailwind CSS, `qrcode.react`.
- **Audio Engine:** Native Browser Web Audio API (`AudioContext`, `AudioBufferSourceNode`, `ChannelSplitterNode`, `GainNode`, `BiquadFilterNode`, `AudioWorklet`).
- **Monorepo Layout:** `shared/` (protocol & timing types), `server/` (Express + `ws`), `client/` (React + Vite).

---

## 4. Phased Execution Plan (Track 1: Laptop Host)

### Phase 0: Project Setup & Tracking Infrastructure *(Completed)*
- Initialize monorepo structure (`shared/`, `server/`, `client/`) using npm workspaces and TypeScript.
- Auto-detect the Host's active LAN IPv4 address using Node's `os` module and expose it via an API endpoint (e.g., `/api/host-info`) to the Host UI.
- Render the Guest join URL as a QR code on the Host UI using `qrcode.react`.
- Establish `ROADMAP.md` and `PROGRESS_LOG.md`.

### Phase 1: The Metronome Sync Test (Proof of Core Physics) *(Completed)*
- Implement the WebSocket `SYNC_PING` / `SYNC_PONG` protocol and client clock-offset estimator (15-ping burst, discard top 30% RTT outliers, median offset).
- Build a minimal Host trigger button and a Guest "Tap to Join" screen (with Wake Lock + `audioCtx.resume()`).
- **Acceptance Criteria:** Host triggers a 1-second synthesized `OscillatorNode` beep scheduled `600ms` in the future. A laptop and a phone on the same Wi-Fi must play the beep as one clean sound with zero echo. *Do not proceed to Phase 2 until this passes.*

### Phase 2: Synchronized File Playback (MVP Core) *(Completed)*
- Add MP3/WAV upload on the Host UI and serve audio files over local HTTP (with range/CORS support as needed).
- Guests fetch, decode via `decodeAudioData`, and report `CLIENT_LOADED` readiness over WebSocket.
- Implement synchronized `PLAY`, `PAUSE`, and `SEEK` commands scheduled against synchronized server time.
- Add continuous 5s background drift checks (`playbackRate` nudging for `5ms–30ms`, hard reschedule for `> 30ms`).
- Add a `-150ms` to `+150ms` manual hardware latency fine-tune slider on the Guest UI.

### Phase 3: Spatial Home Theater Mode (Channel Splitting & EQ) *(Completed)*
- Build the Guest Web Audio routing graph: `Source -> ChannelSplitterNode -> GainNode -> BiquadFilterNode -> Destination`.
- Add a Host room-control dashboard listing connected devices with:
  - Speaker role assignment: `FULL`, `LEFT`, `RIGHT`, `REAR-LEFT`, `REAR-RIGHT`.
  - Per-device volume control (`GainNode`).
  - Optional high-pass filter toggle (`BiquadFilterNode`) for phone speakers to prevent bass distortion while laptops carry full-range/low-end frequencies.

### Phase 4: Live Audio Streaming (YouTube / Netflix / Spotify Web via P2P WebRTC) *(Current Active Phase)*
- Implement Host tab/system audio capture using `getDisplayMedia({ audio: { echoCancellation: false, noiseSuppression: false, autoGainControl: false }, video: true, systemAudio: "include", suppressLocalAudioPlayback: true })`, discarding the video track immediately.
- Stream directly from Host to each Guest over local Wi-Fi using **P2P WebRTC (`RTCPeerConnection`, `iceServers: []`)** with WebSocket JSON signaling (`RTC_OFFER`, `RTC_ANSWER`, `RTC_ICE_CANDIDATE`, `LIVE_STATUS`) and SDP Opus stereo music tuning (`stereo=1;sprop-stereo=1;maxaveragebitrate=128000;useinbandfec=1`).
- Apply the **Host-as-a-Node Rule**: route the Host's own local stream through a Web Audio `DelayNode` (`0–350 ms`, default `45 ms`) plus an Active/Muted toggle so laptop and phones align cleanly.
- On Guests, wake Chromium's WebRTC decoder with a muted hidden `<audio>` element while routing `createMediaStreamSource(remoteStream)` into the Phase 3 Spatial Graph (`ChannelSplitter -> Gain -> BiquadFilter -> Destination`), plus a **Direct Audio Mode** fallback toggle.

### Phase 5: Native System Audio Capture (Final Laptop Host Milestone)
- Build a lightweight native desktop capture helper using **macOS Core Audio Process Tap** and **Windows WASAPI Loopback** so the host can capture audio from *any* native desktop app (Spotify desktop, VLC, games) beyond browser tab limits, feeding the same P2P Opus stream + Host-as-a-Node sync delay.

---

## 5. Phase 6+: Android Host Expansion (Post-Laptop Track)
Only begin this track after Track 1 (Phases 0–5) is complete. Because `Engine.ts` and `Sync.ts` are decoupled from the transport layer, guests continue to run the exact same core audio/sync engine:

- **Path A — Pure Web Android Host (Zero Install for Host & Guests):**
  - Since mobile browsers cannot run a local server or capture other apps' audio, use a lightweight cloud WebSocket signaling server strictly to introduce devices, then transfer audio files directly over local Wi-Fi using **WebRTC DataChannels** (for local MP3s / in-app audio).
- **Path B — Hybrid Native Android Host + Web Guests:**
  - Only the host installs a lightweight native Android app (Kotlin + embedded Ktor HTTP/WebSocket server + QR code) using `AudioPlaybackCapture` (noting Android OS DRM restrictions on apps such as Netflix and Spotify). Guests still join via browser with zero install.

---

## 6. Cross-Cutting Enhancements (Post-MVP)
Keep modules cleanly decoupled (clock sync, transport, audio graph, capture) so these can be layered on cleanly:

1. **Mic-Based Auto-Calibration:** Host emits a short acoustic chirp; guest microphones detect it and compute exact hardware + acoustic latency automatically, replacing the manual slider.
2. **Local HTTPS Support (`mkcert`):** Serve over local TLS so secure-context-only APIs (`navigator.wakeLock`, `getUserMedia`, `AudioWorklet` on non-localhost LAN IPs) work reliably across all iOS/Android browsers.
