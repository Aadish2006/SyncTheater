import AppKit
import SwiftUI
import SyncHostCore

final class AppDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApplication.shared.setActivationPolicy(.regular)
    NSApplication.shared.activate(ignoringOtherApps: true)
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    false
  }
}

@main
struct SyncTheaterHostApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  @StateObject private var vm = SyncHostViewModel()

  var body: some Scene {
    WindowGroup("SyncTheater Host") {
      HostDashboardView(vm: vm)
        .frame(minWidth: 440, idealWidth: 470, maxWidth: 580, minHeight: 700, idealHeight: 820)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
          vm.shutdown()
        }
    }
    .windowResizability(.contentSize)

    MenuBarExtra {
      Text(vm.telemetry.isStreaming ? "Streaming Live Opus (128 kbps)" : "Host Ready · \(vm.nodes.count) speaker(s)")
      Divider()
      Button(vm.telemetry.isStreaming ? "Stop Live Stream" : "Start Live Stream") {
        vm.toggleStreaming()
      }
      Button("Fire +300 ms Test Pulse") {
        vm.fireTestPulse()
      }
      Button(vm.telemetry.hostMuted ? "Unmute Host Speaker" : "Mute Host Speaker") {
        vm.toggleHostMute()
      }
      Divider()
      Button("Show Host Window") {
        NSApplication.shared.activate(ignoringOtherApps: true)
        NSApplication.shared.windows.first?.makeKeyAndOrderFront(nil)
      }
      Button("Quit SyncTheater Host") {
        vm.shutdown()
        NSApplication.shared.terminate(nil)
      }
    } label: {
      Image(systemName: vm.telemetry.isStreaming ? "hifispeaker.2.fill" : "hifispeaker.2")
    }
  }
}

struct HostDashboardView: View {
  @ObservedObject var vm: SyncHostViewModel

  var body: some View {
    ScrollView {
      VStack(spacing: 0) {
        MacScenicHeaderHero(
          eyebrow: vm.appMode == .speaker
            ? (vm.speakerTelemetry.isRunning
                ? "SPEAKER · \(vm.speakerTelemetry.connectionState.uppercased())"
                : "SPEAKER MODE · JOIN ANY HOST")
            : (vm.telemetry.isStreaming
                ? "STREAMING · \(vm.telemetry.sampleRateHz / 1000) KHZ OPUS"
                : "UDP UNICAST · PORT \(vm.activePort)"),
          headline: vm.appMode == .speaker && vm.speakerTelemetry.isRunning
            ? vm.speakerTelemetry.hostName
            : "SyncTheater Mac",
          activeDot: vm.appMode == .speaker
            ? vm.speakerTelemetry.isRunning
            : (vm.telemetry.isStreaming || !vm.nodes.isEmpty),
          onToggleQr: {
            withAnimation(.easeInOut(duration: 0.2)) {
              vm.showQrSheet.toggle()
            }
          }
        )

        // Mode Switcher + Error Banner inside DeepPine
        VStack(alignment: .leading, spacing: 12) {
          Picker(
            "App Mode",
            selection: Binding(
              get: { vm.appMode },
              set: { vm.switchAppMode($0) }
            )
          ) {
            ForEach(AppOperationMode.allCases, id: \.self) { mode in
              Text(mode.rawValue).tag(mode)
            }
          }
          .pickerStyle(.segmented)

          if let err = vm.startupError {
            Text(err)
              .font(.system(size: 12.5, weight: .medium))
              .foregroundColor(.white)
              .padding(12)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(SyncMacColors.roseSoft.opacity(0.85))
              .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
          }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .background(SyncMacColors.deepPine)

        if vm.appMode == .speaker {
          MacSpeakerStageView(vm: vm)
        } else {
        // Deep Pine Upper Section
        VStack(alignment: .leading, spacing: 14) {
          if vm.telemetry.silenceDetected {
            VStack(alignment: .leading, spacing: 8) {
              Text("Captured Silence (Peak = 0.0)")
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(SyncMacColors.inkDark)
              Text("Grant Screen & System Audio Recording permission to SyncTheater Host, or make sure music is playing.")
                .font(.system(size: 12))
                .foregroundColor(SyncMacColors.inkDark)
              Button("Open Privacy Settings") {
                vm.openAudioPrivacySettings()
              }
              .buttonStyle(.borderedProminent)
              .tint(SyncMacColors.mintDark)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SyncMacColors.amberBg)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
          }

          Text("HOST ENGINE · \(vm.nodes.count) CONNECTED")
            .font(.system(size: 11, weight: .semibold))
            .tracking(1)
            .foregroundColor(Color.white.opacity(0.72))

          MacMedallionCard(
            iconName: vm.telemetry.isStreaming ? "waveform" : "play.fill",
            title: vm.telemetry.isStreaming ? "Live Audio Active" : "Ready to Broadcast",
            bodyText: vm.telemetry.isStreaming
              ? "Tapping macOS system audio at 10 ms Opus · \(vm.telemetry.packetsSent) frames sent"
              : "Tap below to share Spotify, YouTube, VLC, or movies in sync across all speakers.",
            actionLabel: vm.telemetry.isStreaming ? "Stop Live Stream →" : "Start Live Stream →",
            medallionColor: vm.telemetry.isStreaming ? SyncMacColors.mintPrimary : SyncMacColors.pastelCoral,
            action: { vm.toggleStreaming() }
          ) {
            GeometryReader { geo in
              ZStack(alignment: .leading) {
                Capsule()
                  .fill(SyncMacColors.borderLight)
                Capsule()
                  .fill(
                    LinearGradient(
                      colors: [SyncMacColors.mintPrimary, SyncMacColors.linkTeal],
                      startPoint: .leading,
                      endPoint: .trailing
                    )
                  )
                  .frame(width: geo.size.width * CGFloat(min(1.0, vm.telemetry.recentPeak * 2.2)))
                  .animation(.easeOut(duration: 0.12), value: vm.telemetry.recentPeak)
              }
            }
            .frame(height: 8)
          }

          HStack(spacing: 12) {
            MacPastelTile(
              title: vm.telemetry.hostMuted ? "Host Muted" : "Host Active",
              subtitle: vm.telemetry.hostMuted ? "Laptop silent" : "Host-as-a-Node",
              iconName: vm.telemetry.hostMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
              containerColor: SyncMacColors.pastelSky,
              iconTint: vm.telemetry.hostMuted ? SyncMacColors.roseSoft : SyncMacColors.linkTeal,
              action: { vm.toggleHostMute() }
            )
            MacPastelTile(
              title: "Test Pulse",
              subtitle: "880 Hz · +300 ms",
              iconName: "metronome.fill",
              containerColor: SyncMacColors.pastelSage,
              iconTint: SyncMacColors.mintDark,
              action: { vm.fireTestPulse() }
            )
          }

          if vm.showQrSheet {
            VStack(spacing: 10) {
              HStack {
                Text(vm.qrMode == .getAndroidApp ? "Install Android App via Wi-Fi" : "Scan in Android SyncTheater")
                  .font(.system(size: 14, weight: .bold, design: .serif))
                  .foregroundColor(SyncMacColors.inkDark)
                Spacer()
                Button("Copy Link") {
                  vm.copyJoinLinkToClipboard()
                }
                .font(.system(size: 12, weight: .semibold))
                .buttonStyle(.link)
              }

              if vm.apkShareAvailable {
                Picker("QR Mode", selection: $vm.qrMode) {
                  ForEach(QrShareMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                  }
                }
                .pickerStyle(.segmented)
              }

              QrCodeView(payload: vm.activeQrPayload)

              Text(vm.activeQrPayload)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundColor(SyncMacColors.inkSecondary)

              if vm.qrMode == .getAndroidApp && vm.apkShareAvailable {
                Text("Scan with any Android Camera app to download & install SyncTheater.apk over Wi-Fi.")
                  .font(.system(size: 11.5))
                  .foregroundColor(SyncMacColors.inkSecondary)
                  .multilineTextAlignment(.center)
              }
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
          }

          if let pulseMsg = vm.pulseStatusText {
            Text(pulseMsg)
              .font(.system(size: 12))
              .foregroundColor(Color.white.opacity(0.85))
          }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 22)
        .background(SyncMacColors.deepPine)

        // Bright Rounded White Sheet
        VStack(alignment: .leading, spacing: 18) {
          // Network & Lead Buffer Card
          VStack(alignment: .leading, spacing: 12) {
            HStack {
              Text("Room Connection & Buffer")
                .font(.system(size: 18, weight: .bold, design: .serif))
                .foregroundColor(SyncMacColors.inkDark)
              Spacer()
              Button(action: { vm.refreshNetwork() }) {
                Label("Refresh", systemImage: "arrow.clockwise")
                  .font(.system(size: 12, weight: .semibold))
              }
              .buttonStyle(.plain)
              .foregroundColor(SyncMacColors.linkTeal)
            }

            HStack {
              Text("LAN IP:")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(SyncMacColors.inkSecondary)
              Picker("Interface", selection: $vm.selectedAddress) {
                ForEach(vm.interfaceCandidates, id: \.address) { cand in
                  Text("\(cand.interfaceName) · \(cand.address)").tag(cand.address)
                }
              }
              .labelsHidden()
              Spacer()
              Button(vm.showQrSheet ? "Hide QR" : "Show QR") {
                withAnimation { vm.showQrSheet.toggle() }
              }
              .font(.system(size: 12, weight: .bold))
              .foregroundColor(SyncMacColors.linkTeal)
              .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 4) {
              HStack {
                Text("Live Lead Buffer: \(vm.telemetry.leadTimeMs) ms")
                  .font(.system(size: 13, weight: .semibold))
                  .foregroundColor(SyncMacColors.inkDark)
                Spacer()
                Text("40–400 ms")
                  .font(.system(size: 11))
                  .foregroundColor(SyncMacColors.inkSecondary)
              }
              Slider(
                value: Binding(
                  get: { Double(vm.telemetry.leadTimeMs) },
                  set: { vm.setLeadTimeMs($0) }
                ),
                in: 40...400,
                step: 5
              )
              .tint(SyncMacColors.mintDark)
            }
          }

          // Music Queue Card
          VStack(alignment: .leading, spacing: 10) {
            HStack {
              Text("Music Queue (\(vm.musicQueue.count))")
                .font(.system(size: 18, weight: .bold, design: .serif))
                .foregroundColor(SyncMacColors.inkDark)
              Spacer()
              if !vm.musicQueue.isEmpty {
                Button("Clear") { vm.clearMusicQueue() }
                  .font(.system(size: 12, weight: .semibold))
                  .foregroundColor(SyncMacColors.roseSoft)
                  .buttonStyle(.plain)
              }
              Button("+ Add Songs") { vm.addMusicFiles() }
                .buttonStyle(.borderedProminent)
                .tint(SyncMacColors.mintDark)
                .controlSize(.small)
            }

            if vm.musicState.isPlaying || vm.musicState.isPaused {
              VStack(alignment: .leading, spacing: 6) {
                Text(vm.musicState.currentTitle)
                  .font(.system(size: 13.5, weight: .semibold))
                  .foregroundColor(SyncMacColors.inkDark)
                  .lineLimit(1)
                if vm.musicState.durationSec > 0.5 {
                  Slider(
                    value: Binding(
                      get: { vm.musicState.positionSec },
                      set: { vm.seekMusic(to: $0) }
                    ),
                    in: 0...max(1, vm.musicState.durationSec)
                  )
                  .tint(SyncMacColors.mintPrimary)
                }
                HStack(spacing: 10) {
                  Button("Prev") { vm.previousMusicTrack() }.buttonStyle(.bordered).controlSize(.small)
                  Button(vm.musicState.isPaused ? "Resume" : "Pause") { vm.toggleMusicPause() }
                    .buttonStyle(.borderedProminent).tint(SyncMacColors.mintDark).controlSize(.small)
                  Button("Next") { vm.nextMusicTrack() }.buttonStyle(.bordered).controlSize(.small)
                  Spacer()
                  Button("Stop") { vm.stopMusicQueue() }.buttonStyle(.bordered).controlSize(.small)
                }
              }
            } else if vm.musicQueue.isEmpty {
              Text("Add MP3, WAV, M4A, or FLAC files to stream a synchronized music playlist to all speakers.")
                .font(.system(size: 12))
                .foregroundColor(SyncMacColors.inkSecondary)
            }

            ForEach(Array(vm.musicQueue.enumerated()), id: \.offset) { idx, url in
              Button {
                vm.playMusicQueue(at: idx)
              } label: {
                HStack {
                  Text("\(idx + 1). \(url.lastPathComponent)")
                    .font(.system(size: 12.5, weight: (vm.musicState.isPlaying && vm.musicState.queueIndex == idx) ? .bold : .regular))
                    .foregroundColor((vm.musicState.isPlaying && vm.musicState.queueIndex == idx) ? SyncMacColors.mintDark : SyncMacColors.inkDark)
                    .lineLimit(1)
                  Spacer()
                  if (vm.musicState.isPlaying || vm.musicState.isPaused) && vm.musicState.queueIndex == idx {
                    Text(vm.musicState.isPaused ? "PAUSED" : "PLAYING")
                      .font(.system(size: 10, weight: .bold))
                      .foregroundColor(SyncMacColors.mintDark)
                  }
                }
                .padding(.vertical, 3)
              }
              .buttonStyle(.plain)
            }
          }
          .padding(16)
          .background(SyncMacColors.pureWhite)
          .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
              .stroke(SyncMacColors.borderLight, lineWidth: 1)
          )
          .padding(16)
          .background(SyncMacColors.pureWhite)
          .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
              .stroke(SyncMacColors.borderLight, lineWidth: 1)
          )

          // One-Click Room Presets
          VStack(alignment: .leading, spacing: 10) {
            Text("Theater Presets")
              .font(.system(size: 18, weight: .bold, design: .serif))
              .foregroundColor(SyncMacColors.inkDark)

            HStack(spacing: 8) {
              PresetChip(title: "All Full", color: SyncMacColors.mintDark) {
                vm.applyPresetPartyAllFull()
              }
              PresetChip(title: "Stereo Pair", color: SyncMacColors.linkTeal) {
                vm.applyPresetStereoPair()
              }
              PresetChip(title: "Movie + HPF", color: SyncMacColors.pastelCoral) {
                vm.applyPresetMovieTheater()
              }
            }
          }

          // Host Speaker Card
          VStack(alignment: .leading, spacing: 12) {
            Text("Speakers (\(1 + vm.nodes.count))")
              .font(.system(size: 18, weight: .bold, design: .serif))
              .foregroundColor(SyncMacColors.inkDark)

            SpeakerControlCard(
              title: "Host MacBook",
              subtitle: "Local Host-as-a-Node · \(vm.telemetry.hostMuted ? "Muted" : "Active")",
              badge: "HOST",
              badgeColor: SyncMacColors.mintDark,
              role: vm.hostConfig.speakerRole,
              volumePct: Double(vm.hostConfig.volumePermille / 10),
              hpfEnabled: vm.hostConfig.highPassEnabled,
              offsetMs: nil,
              onRoleChange: { vm.setHostRole($0) },
              onVolumeChange: { vm.setHostVolumePct($0) },
              onHpfToggle: { vm.setHostHpf($0) },
              onOffsetChange: nil
            )

            if vm.nodes.isEmpty {
              HStack(spacing: 12) {
                Image(systemName: "iphone.radiowaves.left.and.right")
                  .font(.system(size: 20))
                  .foregroundColor(SyncMacColors.linkTeal)
                VStack(alignment: .leading, spacing: 2) {
                  Text("Waiting for Android Speakers")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(SyncMacColors.inkDark)
                  Text("Open SyncTheater on your phone — this Mac will appear automatically.")
                    .font(.system(size: 12))
                    .foregroundColor(SyncMacColors.inkSecondary)
                }
              }
              .padding(16)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(SyncMacColors.pureWhite)
              .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                  .stroke(SyncMacColors.borderLight, lineWidth: 1)
              )
            } else {
              ForEach(vm.nodes, id: \.nodeId) { node in
                SpeakerControlCard(
                  title: node.label,
                  subtitle: "\(node.endpoint.description) · beats=\(node.heartbeatCount)",
                  badge: "#\(node.nodeId)",
                  badgeColor: SyncMacColors.linkTeal,
                  role: node.config.speakerRole,
                  volumePct: Double(node.config.volumePermille / 10),
                  hpfEnabled: node.config.highPassEnabled,
                  offsetMs: Double(node.config.latencyOffsetMs),
                  onRoleChange: { vm.setNodeRole(node.nodeId, $0) },
                  onVolumeChange: { vm.setNodeVolumePct(node.nodeId, $0) },
                  onHpfToggle: { vm.setNodeHpf(node.nodeId, $0) },
                  onOffsetChange: { vm.setNodeOffsetMs(node.nodeId, $0) }
                )
              }
            }
          }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SyncMacColors.sheetWhite)
        .clipShape(
          UnevenRoundedRectangle(
            topLeadingRadius: 28,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: 28
          )
        )
        }
      }
      .background(SyncMacColors.deepPine)
    }
    .background(SyncMacColors.sheetWhite)
  }
}

private struct PresetChip: View {
  let title: String
  let color: Color
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: 12.5, weight: .bold))
        .foregroundColor(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(color)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    .buttonStyle(.plain)
  }
}

private struct SpeakerControlCard: View {
  let title: String
  let subtitle: String
  let badge: String
  let badgeColor: Color
  let role: SpeakerRole
  let volumePct: Double
  let hpfEnabled: Bool
  let offsetMs: Double?
  let onRoleChange: (SpeakerRole) -> Void
  let onVolumeChange: (Double) -> Void
  let onHpfToggle: (Bool) -> Void
  let onOffsetChange: ((Double) -> Void)?

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(.system(size: 15.5, weight: .bold, design: .serif))
            .foregroundColor(SyncMacColors.inkDark)
          Text(subtitle)
            .font(.system(size: 11.5))
            .foregroundColor(SyncMacColors.inkSecondary)
        }
        Spacer()
        Text(badge)
          .font(.system(size: 11, weight: .bold))
          .foregroundColor(badgeColor)
          .padding(.horizontal, 9)
          .padding(.vertical, 4)
          .background(badgeColor.opacity(0.12))
          .clipShape(Capsule())
      }

      HStack(spacing: 12) {
        Text("Role")
          .font(.system(size: 12, weight: .semibold))
          .foregroundColor(SyncMacColors.inkSecondary)
        Picker(
          "Role",
          selection: Binding(
            get: { role },
            set: { onRoleChange($0) }
          )
        ) {
          ForEach(SpeakerRole.allCases, id: \.self) { r in
            Text(r.displayName).tag(r)
          }
        }
        .labelsHidden()
        .frame(width: 125)

        Spacer()

        Toggle(
          "220Hz HPF",
          isOn: Binding(
            get: { hpfEnabled },
            set: { onHpfToggle($0) }
          )
        )
        .toggleStyle(.switch)
        .controlSize(.small)
        .font(.system(size: 12, weight: .medium))
        .foregroundColor(SyncMacColors.inkDark)
      }

      HStack(spacing: 10) {
        Text("Vol \(Int(volumePct))%")
          .font(.system(size: 12, weight: .semibold))
          .foregroundColor(SyncMacColors.inkSecondary)
          .frame(width: 62, alignment: .leading)
        Slider(
          value: Binding(
            get: { volumePct },
            set: { onVolumeChange($0) }
          ),
          in: 0...100,
          step: 5
        )
        .tint(SyncMacColors.mintDark)
      }

      if let offsetMs, let onOffsetChange {
        let sign = offsetMs >= 0 ? "+" : ""
        HStack(spacing: 10) {
          Text("Off \(sign)\(Int(offsetMs))ms")
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(SyncMacColors.inkSecondary)
            .frame(width: 72, alignment: .leading)
          Slider(
            value: Binding(
              get: { offsetMs },
              set: { onOffsetChange($0) }
            ),
            in: -150...150,
            step: 5
          )
          .tint(SyncMacColors.linkTeal)
        }
      }
    }
    .padding(16)
    .background(SyncMacColors.pureWhite)
    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 20, style: .continuous)
        .stroke(SyncMacColors.borderLight, lineWidth: 1)
    )
  }
}
