import Darwin

public enum MonotonicClock {
  private static let timebase: mach_timebase_info_data_t = {
    var info = mach_timebase_info_data_t()
    mach_timebase_info(&info)
    return info
  }()

  /// Returns monotonic host clock in microseconds (immune to wall-clock jumps).
  public static func nowUs() -> Int64 {
    let ticks = mach_continuous_time()
    let ns = (ticks &* UInt64(timebase.numer)) / UInt64(timebase.denom)
    return Int64(ns / 1_000)
  }
}
