# SyncTheater Windows Host & Speaker (Phase N4 · WASAPI Loopback)

Windows native implementation of the **SyncTheater** UDP Unicast + 10 ms Opus protocol (`native/protocol/sync_packet.h`).

## Features
- **Host Mode (WASAPI Loopback):** Captures Windows system-wide audio via `IMMDeviceEnumerator` + `IAudioClient` (`AUDCLNT_STREAMFLAGS_LOOPBACK` + `MMCSS Pro Audio`), resamples to 48 kHz stereo, encodes 10 ms Opus frames (`128 kbps`), and fans out via UDP Unicast (`:9000`) to Android, macOS, and Windows speakers.
- **Speaker Mode (Join Room):** Discovers macOS, Android, and Windows hosts (`SYNC_PKT_DISCOVER` / `SYNC_PLATFORM_WINDOWS`), runs 15-ping NTP clock sync (top-30% RTT trimming), decodes Opus with Packet Loss Concealment (PLC), applies spatial roles (`FULL` / `LEFT` / `RIGHT` / `REAR_LEFT` / `REAR_RIGHT`) + 220 Hz Butterworth HPF, and auto-reconnects on 6s host timeout.
- **Cross-Platform Core (`sync_win_core`):** Compiles and passes CTest unit + UDP loopback tests on both Windows and macOS.

## Build on Windows (Visual Studio 2022 / CMake 3.20+)
```powershell
cd native\host-win
.\scripts\build-win.ps1
.\build-win\Release\SyncTheaterWinHost.exe
```

## Firewall Note
Allow **UDP port 9000** on your Private/Local Wi-Fi network in Windows Defender Firewall so Android and macOS speakers can register and receive Opus packets.
