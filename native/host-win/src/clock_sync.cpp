#include "sync_win/clock_sync.hpp"

#include <algorithm>
#include <cmath>

namespace sync_win {

void ClockSyncEstimator::reset() {
  samples_.clear();
}

void ClockSyncEstimator::addSample(int64_t clientSendUs,
                                   int64_t serverReceiveUs,
                                   int64_t serverSendUs,
                                   int64_t clientReceiveUs) {
  const int64_t rtt = (clientReceiveUs - clientSendUs) - (serverSendUs - serverReceiveUs);
  if (rtt < 0) {
    return;
  }
  const int64_t offset =
      ((serverReceiveUs - clientSendUs) + (serverSendUs - clientReceiveUs)) / 2;
  samples_.push_back({rtt, offset});
}

ClockSyncSummary ClockSyncEstimator::summarize() const {
  ClockSyncSummary summary;
  summary.totalSamples = samples_.size();
  if (samples_.empty()) {
    return summary;
  }

  std::vector<ClockSyncSample> sorted = samples_;
  std::sort(sorted.begin(), sorted.end(), [](const ClockSyncSample& a, const ClockSyncSample& b) {
    return a.rttUs < b.rttUs;
  });

  // Trim top 30% RTT outliers.
  const size_t keepCount = std::max<size_t>(1, (sorted.size() * 7 + 9) / 10);
  sorted.resize(keepCount);

  summary.valid = true;
  summary.keptSamples = keepCount;
  summary.medianRttMs = static_cast<double>(sorted[keepCount / 2].rttUs) / 1000.0;

  std::sort(sorted.begin(), sorted.end(), [](const ClockSyncSample& a, const ClockSyncSample& b) {
    return a.offsetUs < b.offsetUs;
  });
  summary.medianOffsetUs = sorted[keepCount / 2].offsetUs;
  return summary;
}

DriftDecision DriftController::evaluate(int64_t driftUs) {
  const int64_t absDrift = std::abs(driftUs);
  if (absDrift < kDeadbandUs) {
    return {DriftAction::Hold, driftUs, 1.0};
  }
  if (absDrift > kHardResyncUs) {
    return {DriftAction::HardResync, driftUs, 1.0};
  }
  // Gentle proportional rate nudge in [0.996, 1.004].
  const double normalized = static_cast<double>(driftUs) / static_cast<double>(kHardResyncUs);
  const double ratio = std::clamp(1.0 + normalized * 0.004, 0.996, 1.004);
  return {DriftAction::NudgeRate, driftUs, ratio};
}

} // namespace sync_win
