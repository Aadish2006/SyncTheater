#include "sync_win/audio_dsp.hpp"
#include "sync_win/host_session.hpp"
#include "sync_win/platform_socket.hpp"
#include "sync_win/speaker_session.hpp"
#include "sync_win/wasapi_audio.hpp"

#include <atomic>
#include <chrono>
#include <iostream>
#include <sstream>
#include <string>

using namespace sync_win;

namespace {

std::string platformName(SyncHostPlatform p) {
  switch (p) {
    case SYNC_PLATFORM_MACOS:
      return "macOS";
    case SYNC_PLATFORM_ANDROID:
      return "Android";
    case SYNC_PLATFORM_WINDOWS:
      return "Windows";
    default:
      return "Unknown";
  }
}

void printHelp() {
  std::cout << "\nCommands:\n"
            << "  host                Start Windows WASAPI Host mode (port 9000)\n"
            << "  s                   Start/Stop WASAPI Loopback live audio broadcast (Host mode)\n"
            << "  t                   Send timed 880 Hz Test Tone to all speakers (Host mode)\n"
            << "  l                   List connected speakers (Host mode)\n"
            << "  role <id> <0..4>    Set speaker role (0=FULL,1=L,2=R,3=RL,4=RR)\n"
            << "  vol <id> <0..1000>  Set speaker volume permille\n"
            << "  hpf <id> <0|1>      Toggle 220 Hz High-Pass Filter for speaker\n"
            << "  off <id> <-150..150> Set speaker latency offset (ms)\n"
            << "  discover            Scan LAN for Mac/Android/Windows hosts\n"
            << "  join <ip> [port]    Join a host as a synchronized Windows speaker\n"
            << "  stats               Show Speaker Mode sync stats\n"
            << "  mute                Toggle local speaker mute\n"
            << "  leave               Stop current Host/Speaker session\n"
            << "  q                   Quit\n\n";
}

} // namespace

int main() {
  std::cout << "============================================================\n"
            << " SyncTheater Windows Host & Speaker (Phase N4 · WASAPI)\n"
            << "============================================================\n"
            << " Primary LAN IP : " << UdpSocket::primaryLanIPv4() << ":" << SYNC_DEFAULT_PORT << "\n"
            << " Protocol       : 28-byte STN1 UDP Unicast + 10 ms Opus\n";
  printHelp();

  UdpHostSession hostSession(SYNC_DEFAULT_PORT, "Windows-PC");
  WasapiLoopbackCapture loopback;
  UdpSpeakerSession speakerSession;
  WasapiOutputPlayer speakerOutput;
  std::atomic<bool> streaming{false};

  auto stopAll = [&]() {
    if (streaming.exchange(false)) {
      loopback.stop();
      hostSession.setStreaming(false);
    }
    hostSession.stop();
    speakerOutput.stop();
    speakerSession.stop();
  };

  std::string line;
  while (std::cout << "> " && std::getline(std::cin, line)) {
    std::istringstream iss(line);
    std::string cmd;
    iss >> cmd;
    if (cmd.empty()) {
      continue;
    }

    if (cmd == "q" || cmd == "quit" || cmd == "exit") {
      break;
    } else if (cmd == "help" || cmd == "?") {
      printHelp();
    } else if (cmd == "host") {
      stopAll();
      HostCallbacks cb;
      cb.onNodeJoined = [](const ConnectedNode& n) {
        std::cout << "\n[JOINED] nodeId=" << n.nodeId << " label=\"" << n.label
                  << "\" endpoint=" << n.endpoint.key() << "\n> " << std::flush;
      };
      cb.onNodeEvicted = [](const ConnectedNode& n) {
        std::cout << "\n[TIMEOUT] Evicted nodeId=" << n.nodeId << " (" << n.label << ")\n> "
                  << std::flush;
      };
      cb.onNodeUnregistered = [](const ConnectedNode& n) {
        std::cout << "\n[LEFT] nodeId=" << n.nodeId << " (" << n.label << ")\n> " << std::flush;
      };
      if (hostSession.start(std::move(cb))) {
        std::cout << "[HOST] Listening UDP on 0.0.0.0:" << hostSession.boundPort() << "\n";
      } else {
        std::cout << "[HOST] Failed to bind UDP port " << SYNC_DEFAULT_PORT << "\n";
      }
    } else if (cmd == "s") {
      if (!hostSession.isRunning()) {
        std::cout << "[HOST] Start host mode first with `host`.\n";
        continue;
      }
      if (!streaming.load()) {
        streaming.store(true);
        hostSession.setStreaming(true);
        const bool ok = loopback.start([&](const float* pcm480Stereo, int64_t captureUs) {
          // 120 ms synchronized lead time so LAN speakers & Host align cleanly.
          hostSession.broadcastPcmFrame(pcm480Stereo, captureUs + 120000);
        });
        if (ok) {
          std::cout << "[LIVE] WASAPI Loopback started -> 48 kHz 10 ms Opus @ 128 kbps\n";
        } else {
          streaming.store(false);
          hostSession.setStreaming(false);
          std::cout << "[LIVE] Failed to initialize WASAPI Loopback.\n";
        }
      } else {
        streaming.store(false);
        loopback.stop();
        hostSession.setStreaming(false);
        std::cout << "[LIVE] WASAPI Loopback stopped.\n";
      }
    } else if (cmd == "t") {
      if (!hostSession.isRunning()) {
        std::cout << "[HOST] Start host mode first with `host`.\n";
        continue;
      }
      const int64_t target = hostSession.sendTestTone(880, 150, 300000);
      std::cout << "[TONE] Broadcast 880 Hz pulse -> targetPlayTimeUs=" << target << "\n";
    } else if (cmd == "l") {
      const auto nodes = hostSession.nodes();
      std::cout << "Connected speakers (" << nodes.size() << "):\n";
      for (const auto& n : nodes) {
        std::cout << "  #" << n.nodeId << " " << n.label << " (" << n.endpoint.key()
                  << ") role=" << static_cast<int>(n.config.speakerRole)
                  << " vol=" << n.config.volumePermille
                  << " hpf=" << static_cast<int>(n.config.highPassEnabled)
                  << " offsetMs=" << n.config.latencyOffsetMs << "\n";
      }
    } else if (cmd == "role" || cmd == "vol" || cmd == "hpf" || cmd == "off") {
      uint32_t id = 0;
      int val = 0;
      if (!(iss >> id >> val)) {
        std::cout << "Usage: " << cmd << " <nodeId> <value>\n";
        continue;
      }
      auto node = [&]() -> std::optional<ConnectedNode> {
        for (const auto& n : hostSession.nodes()) {
          if (n.nodeId == id) return n;
        }
        return std::nullopt;
      }();
      if (!node.has_value()) {
        std::cout << "Unknown nodeId=" << id << "\n";
        continue;
      }
      auto cfg = node->config;
      if (cmd == "role") cfg.speakerRole = static_cast<uint8_t>(std::clamp(val, 0, 4));
      if (cmd == "vol") cfg.volumePermille = static_cast<uint16_t>(std::clamp(val, 0, 1000));
      if (cmd == "hpf") cfg.highPassEnabled = (val != 0) ? 1 : 0;
      if (cmd == "off") cfg.latencyOffsetMs = static_cast<int16_t>(std::clamp(val, -150, 150));
      hostSession.pushNodeConfig(id, cfg);
      std::cout << "[CONFIG] Updated nodeId=" << id << "\n";
    } else if (cmd == "discover") {
      const auto found = UdpSpeakerSession::discoverHosts(SYNC_DEFAULT_PORT, 700);
      if (found.empty()) {
        std::cout << "[DISCOVER] No SyncTheater hosts found on LAN.\n";
      } else {
        for (const auto& h : found) {
          std::cout << "  " << h.hostName << " (" << platformName(h.platform) << ") -> "
                    << h.ip << ":" << h.port << " speakers=" << static_cast<int>(h.nodeCount)
                    << (h.isStreaming ? " [STREAMING]" : " [IDLE]") << "\n";
        }
      }
    } else if (cmd == "join") {
      std::string ip;
      uint16_t port = SYNC_DEFAULT_PORT;
      if (!(iss >> ip)) {
        std::cout << "Usage: join <hostIp> [port]\n";
        continue;
      }
      iss >> port;
      stopAll();
      speakerSession.setLogCallback([](const std::string& msg) {
        std::cout << "\n" << msg << "\n> " << std::flush;
      });
      if (!speakerSession.start(ip, port, "Windows-Speaker")) {
        std::cout << "[SPEAKER] Failed to start speaker session.\n";
        continue;
      }
      if (!speakerOutput.start([&](float* out, int frames, int64_t nowUs) {
            speakerSession.renderOutputFrames(out, frames, nowUs);
          })) {
        std::cout << "[SPEAKER] Failed to open WASAPI output device.\n";
        speakerSession.stop();
        continue;
      }
      std::cout << "[SPEAKER] Connecting to " << ip << ":" << port << "...\n";
    } else if (cmd == "stats") {
      const auto st = speakerSession.stats();
      std::cout << "Speaker connected=" << (st.connected ? "yes" : "no")
                << " nodeId=" << st.nodeId
                << " synced=" << (st.clockSynced ? "yes" : "no")
                << " rtt=" << st.medianRttMs << "ms"
                << " offsetUs=" << st.clockOffsetUs
                << " driftUs=" << st.lastDriftUs
                << " pkts=" << st.packetsReceived
                << " plc=" << st.plcFrames
                << " reconnects=" << st.reconnectCount << "\n";
    } else if (cmd == "mute") {
      speakerSession.setMuted(!speakerSession.isMuted());
      std::cout << "[SPEAKER] Muted=" << (speakerSession.isMuted() ? "ON" : "OFF") << "\n";
    } else if (cmd == "leave") {
      stopAll();
      std::cout << "[SESSION] Stopped.\n";
    } else {
      std::cout << "Unknown command: " << cmd << " (type `help`)\n";
    }
  }

  stopAll();
  return 0;
}
