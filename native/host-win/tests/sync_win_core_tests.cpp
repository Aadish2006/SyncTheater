#include "sync_win/audio_dsp.hpp"
#include "sync_win/clock_sync.hpp"
#include "sync_win/host_session.hpp"
#include "sync_win/node_registry.hpp"
#include "sync_win/opus_codec.hpp"
#include "sync_win/packet_codec.hpp"
#include "sync_win/speaker_session.hpp"

#include <cassert>
#include <chrono>
#include <cmath>
#include <iostream>
#include <thread>
#include <vector>

using namespace sync_win;

namespace {

void testPacketCodecAndStructSizes() {
  static_assert(sizeof(SyncPacketHeader) == 28);
  static_assert(sizeof(SyncRegisterAckPayload) == 8);
  static_assert(sizeof(SyncPongPayload) == 16);
  static_assert(sizeof(SyncTestTonePayload) == 8);
  static_assert(sizeof(SyncDeviceConfigPayload) == 12);
  static_assert(sizeof(SyncDiscoverAckPayload) == 36);

  const auto reg = PacketCodec::buildRegister(7, 123456, "WinLaptop");
  const auto decReg = PacketCodec::decode(reg.data(), reg.size());
  assert(decReg.has_value());
  assert(decReg->header.packetType == SYNC_PKT_REGISTER);
  assert(decReg->header.seq == 7);
  assert(std::string(decReg->payload.begin(), decReg->payload.end()) == "WinLaptop");

  const auto disc = PacketCodec::buildDiscoverAck(3, 999, 9000, true, 2, "Gaming-PC", SYNC_PLATFORM_WINDOWS);
  const auto decDisc = PacketCodec::decode(disc.data(), disc.size());
  assert(decDisc.has_value());
  assert(decDisc->header.meta == SYNC_PLATFORM_WINDOWS);
  const auto parsedDisc = PacketCodec::parseDiscoverAck(*decDisc);
  assert(parsedDisc.has_value());
  assert(parsedDisc->hostPort == 9000);
  assert(parsedDisc->isStreaming == 1);
  assert(parsedDisc->nodeCount == 2);
  assert(std::string(parsedDisc->hostName) == "Gaming-PC");

  std::cout << "[PASS] testPacketCodecAndStructSizes\n";
}

void testNodeRegistryLifecycle() {
  NodeRegistry reg(6000);
  const UdpEndpoint ep{"192.168.1.44", 51234};
  const auto r1 = reg.registerOrRefresh(ep, "Phone-1", 1000000);
  assert(r1.isNew);
  assert(r1.node.nodeId == 1);

  const auto r2 = reg.registerOrRefresh(ep, "Phone-1", 2000000);
  assert(!r2.isNew);
  assert(r2.node.nodeId == 1);

  const auto hb = reg.recordHeartbeat(1, ep, 3000000);
  assert(hb.has_value());
  assert(hb->heartbeatCount == 1);

  assert(reg.evictExpired(8000000).empty());
  const auto evicted = reg.evictExpired(9500000);
  assert(evicted.size() == 1);
  assert(reg.count() == 0);

  std::cout << "[PASS] testNodeRegistryLifecycle\n";
}

void testClockSyncAndDrift() {
  ClockSyncEstimator est;
  // Simulate host clock ahead of client by +5000 us, with 2 outlier spikes.
  for (int i = 0; i < 10; ++i) {
    const int64_t t1 = 1000000 + i * 10000;
    const int64_t rtt = (i >= 8) ? 80000 : 2000;
    const int64_t t2 = t1 + 5000 + rtt / 2;
    const int64_t t3 = t2 + 100;
    const int64_t t4 = t1 + rtt + 100;
    est.addSample(t1, t2, t3, t4);
  }
  const auto summary = est.summarize();
  assert(summary.valid);
  assert(summary.keptSamples == 7);
  assert(std::abs(summary.medianOffsetUs - 5000) <= 50);

  assert(DriftController::evaluate(1500).action == DriftAction::Hold);
  assert(DriftController::evaluate(8000).action == DriftAction::NudgeRate);
  assert(DriftController::evaluate(-20000).action == DriftAction::HardResync);

  std::cout << "[PASS] testClockSyncAndDrift\n";
}

void testResamplerAndDsp() {
  LinearStereoResampler resampler;
  resampler.reset(44100.0, 2);
  std::vector<float> src(441 * 2, 0.5f); // 10 ms @ 44.1 kHz
  const auto out = resampler.process(src.data(), 441);
  assert(out.size() >= 478 * 2 && out.size() <= 482 * 2);

  std::vector<float> stereo(480 * 2, 0.0f);
  for (int i = 0; i < 480; ++i) {
    stereo[i * 2] = 0.6f;     // L
    stereo[i * 2 + 1] = 0.1f; // R
  }
  BiquadHighPass hpf;
  hpf.configure(48000.0, 220.0);
  SyncDeviceConfigPayload cfg{SYNC_ROLE_LEFT, 0, 220, 1000, 0, 0};
  AudioDsp::applyDeviceConfig(stereo.data(), 480, cfg, hpf);
  assert(std::abs(stereo[0] - 0.6f) < 0.001f);
  assert(std::abs(stereo[1] - 0.6f) < 0.001f);

  std::cout << "[PASS] testResamplerAndDsp\n";
}

void testOpusRoundTripAndPlc() {
  OpusEncoderWrapper enc;
  OpusDecoderWrapper dec;
  assert(enc.init(48000, 2, 128000));
  assert(dec.init(48000, 2));

  auto tone = AudioDsp::generateToneFrames(440, 10, 0.3f);
  std::vector<uint8_t> encoded(SYNC_MAX_PAYLOAD_BYTES);
  const int nBytes = enc.encode(tone.data(), kSyncFrameSamples, encoded.data(), static_cast<int>(encoded.size()));
  assert(nBytes > 10);

  std::vector<float> decoded(kSyncFrameSamples * 2, 0.0f);
  const int nSamples = dec.decode(encoded.data(), nBytes, decoded.data(), kSyncFrameSamples);
  assert(nSamples == kSyncFrameSamples);
  assert(AudioDsp::computePeakAbs(decoded.data(), decoded.size()) > 0.05f);

  std::vector<float> plc(kSyncFrameSamples * 2, 0.0f);
  const int plcSamples = dec.decode(nullptr, 0, plc.data(), kSyncFrameSamples);
  assert(plcSamples == kSyncFrameSamples);

  std::cout << "[PASS] testOpusRoundTripAndPlc\n";
}

void testLiveUdpLoopbackHostToSpeaker() {
  UdpHostSession host(0, "WinLoopbackHost");
  assert(host.start());
  const uint16_t port = host.boundPort();
  assert(port > 0);

  const auto discovered = UdpSpeakerSession::discoverHosts(port, 350);
  bool foundSelf = false;
  for (const auto& h : discovered) {
    if (h.port == port && h.platform == SYNC_PLATFORM_WINDOWS && h.hostName == "WinLoopbackHost") {
      foundSelf = true;
    }
  }
  assert(foundSelf);

  UdpSpeakerSession speaker;
  assert(speaker.start("127.0.0.1", port, "WinLoopbackSpeaker"));

  for (int i = 0; i < 40; ++i) {
    if (speaker.stats().connected && speaker.stats().clockSynced) {
      break;
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(25));
  }
  const auto st = speaker.stats();
  assert(st.connected);
  assert(st.clockSynced);
  assert(st.nodeId == 1);

  const auto tone = AudioDsp::generateToneFrames(660, 10, 0.35f);
  const int64_t playAt = monotonicNowUs() + 10000;
  assert(host.broadcastPcmFrame(tone.data(), playAt));

  std::this_thread::sleep_for(std::chrono::milliseconds(30));
  std::vector<float> rendered(kSyncFrameSamples * 2, 0.0f);
  speaker.renderOutputFrames(rendered.data(), kSyncFrameSamples, monotonicNowUs() + 20000);
  assert(speaker.stats().packetsReceived >= 1);
  assert(AudioDsp::computePeakAbs(rendered.data(), rendered.size()) > 0.02f);

  speaker.stop();
  host.stop();
  std::cout << "[PASS] testLiveUdpLoopbackHostToSpeaker\n";
}

} // namespace

int main() {
  testPacketCodecAndStructSizes();
  testNodeRegistryLifecycle();
  testClockSyncAndDrift();
  testResamplerAndDsp();
  testOpusRoundTripAndPlc();
  testLiveUdpLoopbackHostToSpeaker();
  std::cout << "All sync_win_core tests passed (6/6).\n";
  return 0;
}
