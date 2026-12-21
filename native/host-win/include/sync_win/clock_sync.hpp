#pragma once

#include <cstdint>
#include <vector>

namespace sync_win {

struct ClockSyncSample {
  int64_t rttUs = 0;
  int64_t offsetUs = 0; // hostUs = clientUs + offsetUs
};

struct ClockSyncSummary {
  bool valid = false;
  double medianRttMs = 0.0;
  int64_t medianOffsetUs = 0;
  size_t totalSamples = 0;
  size_t keptSamples = 0;
};

class ClockSyncEstimator {
public:
  void reset();
  void addSample(int64_t clientSendUs,
                 int64_t serverReceiveUs,
                 int64_t serverSendUs,
                 int64_t clientReceiveUs);

  // Trims the top 30% RTT outliers and returns the median clock offset.
  ClockSyncSummary summarize() const;

private:
  std::vector<ClockSyncSample> samples_;
};

enum class DriftAction {
  Hold,      // |drift| < 2 ms
  NudgeRate, // 2 ms <= |drift| <= 15 ms
  HardResync // |drift| > 15 ms
};

struct DriftDecision {
  DriftAction action = DriftAction::Hold;
  int64_t driftUs = 0;
  double playbackRatio = 1.0;
};

class DriftController {
public:
  static constexpr int64_t kDeadbandUs = 2000;     // 2 ms
  static constexpr int64_t kHardResyncUs = 15000;  // 15 ms

  static DriftDecision evaluate(int64_t driftUs);
};

} // namespace sync_win
