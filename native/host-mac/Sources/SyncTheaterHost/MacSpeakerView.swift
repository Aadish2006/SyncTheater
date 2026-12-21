import SwiftUI
import SyncHostCore

struct MacSpeakerStageView: View {
  @ObservedObject var vm: SyncHostViewModel

  var body: some View {
    if vm.speakerTelemetry.isRunning {
      connectedStage
    } else {
      discoveryStage
    }
  }

  private var discoveryStage: some View {
    VStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 14) {
        Text("MAC SPEAKER MODE · READY TO JOIN")
          .font(.system(size: 11, weight: .semibold))
          .tracking(1)
          .foregroundColor(Color.white.opacity(0.72))

        if let first = vm.discoveredHosts.first {
          MacMedallionCard(
            iconName: "hifispeaker.2.fill",
            title: first.hostName,
            bodyText: "\(first.platform.displayName) · \(first.hostIp):\(first.port) · \(first.nodeCount) speaker(s)" +
              (first.isStreaming ? " · Live audio active" : ""),
            actionLabel: "Join this Host →",
            medallionColor: first.isStreaming ? SyncMacColors.mintPrimary : SyncMacColors.pastelCoral,
            action: {
              vm.connectAsSpeaker(hostIp: first.hostIp, port: first.port, hostName: first.hostName)
            }
          ) { EmptyView() }
        } else {
          MacMedallionCard(
            iconName: "wifi.circle.fill",
            title: vm.isScanningHosts ? "Scanning Wi-Fi..." : "No Nearby Host Found",
            bodyText: "Start SyncTheater Host on another Mac or Android device on the same Wi-Fi, then refresh.",
            actionLabel: vm.isScanningHosts ? "Searching..." : "Scan Wi-Fi Again →",
            medallionColor: SyncMacColors.pastelCoral,
            action: { vm.scanNearbyHosts() }
          ) { EmptyView() }
        }

        HStack(spacing: 12) {
          MacPastelTile(
            title: vm.isScanningHosts ? "Scanning..." : "Scan Wi-Fi",
            subtitle: "Port \(vm.manualHostPort)",
            iconName: "arrow.clockwise",
            containerColor: SyncMacColors.pastelSky,
            iconTint: SyncMacColors.linkTeal,
            action: { vm.scanNearbyHosts() }
          )
          MacPastelTile(
            title: vm.speakerMuted ? "Muted" : "Audio Ready",
            subtitle: "CoreAudio 48 kHz",
            iconName: vm.speakerMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
            containerColor: SyncMacColors.pastelSage,
            iconTint: vm.speakerMuted ? SyncMacColors.roseSoft : SyncMacColors.mintDark,
            action: { vm.toggleSpeakerMute() }
          )
        }
      }
      .padding(.horizontal, 20)
      .padding(.bottom, 22)
      .background(SyncMacColors.deepPine)

      VStack(alignment: .leading, spacing: 16) {
        Text("Nearby Hosts (\(vm.discoveredHosts.count))")
          .font(.system(size: 18, weight: .bold, design: .serif))
          .foregroundColor(SyncMacColors.inkDark)

        if vm.discoveredHosts.isEmpty {
          Text("No SyncTheater hosts answered LAN broadcast yet. Enter the host IP manually below.")
            .font(.system(size: 12.5))
            .foregroundColor(SyncMacColors.inkSecondary)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SyncMacColors.pureWhite)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        } else {
          ForEach(vm.discoveredHosts) { host in
            Button {
              vm.connectAsSpeaker(hostIp: host.hostIp, port: host.port, hostName: host.hostName)
            } label: {
              HStack {
                VStack(alignment: .leading, spacing: 3) {
                  HStack(spacing: 6) {
                    Text(host.hostName)
                      .font(.system(size: 15, weight: .bold, design: .serif))
                      .foregroundColor(SyncMacColors.inkDark)
                    Text(host.platform.displayName)
                      .font(.system(size: 10.5, weight: .bold))
                      .foregroundColor(SyncMacColors.linkTeal)
                      .padding(.horizontal, 7)
                      .padding(.vertical, 2)
                      .background(SyncMacColors.skyMist)
                      .clipShape(Capsule())
                  }
                  Text("\(host.hostIp):\(host.port) · \(host.nodeCount) speaker(s)")
                    .font(.system(size: 12))
                    .foregroundColor(SyncMacColors.inkSecondary)
                }
                Spacer()
                Text(host.isStreaming ? "LIVE" : "Join")
                  .font(.system(size: 12, weight: .bold))
                  .foregroundColor(host.isStreaming ? SyncMacColors.mintDark : SyncMacColors.linkTeal)
              }
              .padding(15)
              .background(SyncMacColors.pureWhite)
              .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                  .stroke(SyncMacColors.borderLight, lineWidth: 1)
              )
            }
            .buttonStyle(.plain)
          }
        }

        VStack(alignment: .leading, spacing: 10) {
          Text("Manual Connection")
            .font(.system(size: 18, weight: .bold, design: .serif))
            .foregroundColor(SyncMacColors.inkDark)

          TextField("Mac Speaker Name", text: $vm.macSpeakerName)
            .textFieldStyle(.roundedBorder)

          HStack(spacing: 8) {
            TextField("Host LAN IP (e.g. 192.168.14.186)", text: $vm.manualHostIp)
              .textFieldStyle(.roundedBorder)
            TextField("Port", text: $vm.manualHostPort)
              .textFieldStyle(.roundedBorder)
              .frame(width: 72)
          }

          Button {
            let p = UInt16(vm.manualHostPort) ?? 9000
            vm.connectAsSpeaker(hostIp: vm.manualHostIp, port: p)
          } label: {
            Text("Connect as Speaker")
              .font(.system(size: 13.5, weight: .bold))
              .foregroundColor(.white)
              .frame(maxWidth: .infinity)
              .padding(.vertical, 10)
              .background(SyncMacColors.mintDark)
              .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
          }
          .buttonStyle(.plain)
        }
        .padding(16)
        .background(SyncMacColors.pureWhite)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 20, style: .continuous)
            .stroke(SyncMacColors.borderLight, lineWidth: 1)
        )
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

  private var connectedStage: some View {
    let s = vm.speakerTelemetry
    let hpfText = s.config.highPassEnabled ? "\(s.config.highPassCutoffHz) Hz HPF" : "Full Bass"
    let hostSign = s.config.latencyOffsetMs >= 0 ? "+" : ""

    let statusBody = if (s.nodeId == 0 || s.connectionState == "registering" || s.connectionState == "reconnecting") {
      "Searching / Reconnecting to \(s.hostName) (\(s.hostIp):\(s.port))..."
    } else if s.connectionState == "syncing" {
      "Clock-syncing with \(s.hostName) (\(s.hostIp):\(s.port)) · Ping RTT \(Int(s.medianRttMs.rounded())) ms"
    } else {
      "Connected to \(s.hostName) (\(s.hostIp):\(s.port)) · Vol \(s.config.volumePermille / 10)% · \(hpfText) · Host \(hostSign)\(s.config.latencyOffsetMs) ms"
    }

    return VStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 14) {
        Text(
          "SPEAKER #\(s.nodeId) · \(s.connectionState.uppercased()) · " +
            String(format: "%.0f MS RTT", s.medianRttMs)
        )
        .font(.system(size: 11, weight: .semibold))
        .tracking(1)
        .foregroundColor(Color.white.opacity(0.72))

        MacMedallionCard(
          iconName: "speaker.wave.3.fill",
          title: s.nodeId == 0 ? "Status: \(s.connectionState.capitalized)" : "Role: \(s.config.speakerRole.displayName)",
          bodyText: statusBody,
          actionLabel: "Disconnect from Room →",
          medallionColor: (s.connectionState == "streaming" || s.connectionState == "synced" || s.connectionState == "connected")
            ? SyncMacColors.mintPrimary
            : SyncMacColors.pastelCoral,
          action: { vm.disconnectSpeaker() }
        ) {
          GeometryReader { geo in
            ZStack(alignment: .leading) {
              Capsule().fill(SyncMacColors.borderLight)
              Capsule()
                .fill(
                  LinearGradient(
                    colors: [SyncMacColors.mintPrimary, SyncMacColors.linkTeal],
                    startPoint: .leading,
                    endPoint: .trailing
                  )
                )
                .frame(width: geo.size.width * CGFloat(s.localMuted ? 0 : min(1.0, s.rmsLevel * 2.4)))
                .animation(.easeOut(duration: 0.12), value: s.rmsLevel)
            }
          }
          .frame(height: 8)
        }

        HStack(spacing: 12) {
          MacPastelTile(
            title: vm.speakerMuted ? "Unmute Mac" : "Mute Mac",
            subtitle: vm.speakerMuted ? "Speaker silent" : "Playing synced",
            iconName: vm.speakerMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
            containerColor: SyncMacColors.pastelSky,
            iconTint: vm.speakerMuted ? SyncMacColors.roseSoft : SyncMacColors.linkTeal,
            action: { vm.toggleSpeakerMute() }
          )
          MacPastelTile(
            title: "Reset 0 ms",
            subtitle: "Clear fine-tune",
            iconName: "tuningfork",
            containerColor: SyncMacColors.pastelSage,
            iconTint: SyncMacColors.mintDark,
            action: { vm.setSpeakerOffsetMs(0) }
          )
        }
      }
      .padding(.horizontal, 20)
      .padding(.bottom, 22)
      .background(SyncMacColors.deepPine)

      VStack(alignment: .leading, spacing: 16) {
        Text("Delay Fine-Tune")
          .font(.system(size: 18, weight: .bold, design: .serif))
          .foregroundColor(SyncMacColors.inkDark)

        VStack(alignment: .leading, spacing: 8) {
          let sign = vm.speakerOffsetMs >= 0 ? "+" : ""
          Text("Speaker Offset: \(sign)\(Int(vm.speakerOffsetMs)) ms")
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(SyncMacColors.inkDark)

          Slider(
            value: Binding(
              get: { vm.speakerOffsetMs },
              set: { vm.setSpeakerOffsetMs($0) }
            ),
            in: -250...250,
            step: 5
          )
          .tint(SyncMacColors.mintDark)

          HStack {
            Text("-250 ms (Earlier)")
            Spacer()
            HStack(spacing: 8) {
              Button("-10 ms") {
                vm.setSpeakerOffsetMs(vm.speakerOffsetMs - 10)
              }
              .buttonStyle(.bordered)
              .controlSize(.small)
              Button("+10 ms") {
                vm.setSpeakerOffsetMs(vm.speakerOffsetMs + 10)
              }
              .buttonStyle(.bordered)
              .controlSize(.small)
            }
            Spacer()
            Text("+250 ms (Later)")
          }
          .font(.system(size: 11))
          .foregroundColor(SyncMacColors.inkSecondary)
        }
        .padding(16)
        .background(SyncMacColors.pureWhite)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 20, style: .continuous)
            .stroke(SyncMacColors.borderLight, lineWidth: 1)
        )

        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Text("Audio Pipeline Telemetry")
              .font(.system(size: 15, weight: .bold, design: .serif))
              .foregroundColor(SyncMacColors.inkDark)
            Spacer()
            let healthText = (s.lateDrops == 0 && s.medianRttMs < 25)
              ? "Wi-Fi: Smooth"
              : (s.lateDrops <= 3 && s.medianRttMs < 60 ? "Wi-Fi: Fair" : "Wi-Fi: Jittery")
            let healthColor = (s.lateDrops == 0 && s.medianRttMs < 25)
              ? SyncMacColors.mintDark
              : (s.lateDrops <= 3 && s.medianRttMs < 60 ? SyncMacColors.linkTeal : SyncMacColors.roseSoft)
            Text(healthText)
              .font(.system(size: 11, weight: .bold))
              .foregroundColor(healthColor)
              .padding(.horizontal, 8)
              .padding(.vertical, 3)
              .background(SyncMacColors.skyMist)
              .clipShape(Capsule())
          }
          Text(
            String(
              format: "48 kHz CoreAudio · Drift %+.1f ms · Clock %+.1f ms · Rx %llu · Played %llu · Late %llu",
              s.driftMs,
              s.clockOffsetMs,
              s.opusFramesReceived,
              s.playedFrames,
              s.lateDrops
            )
          )
          .font(.system(size: 12))
          .foregroundColor(SyncMacColors.inkSecondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SyncMacColors.pureWhite)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 20, style: .continuous)
            .stroke(SyncMacColors.borderLight, lineWidth: 1)
        )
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
}
