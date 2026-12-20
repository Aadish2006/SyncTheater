import CSyncProtocol
import Foundation

public enum PacketType: UInt8, Sendable {
  case register = 0x01
  case registerAck = 0x02
  case heartbeat = 0x03
  case heartbeatAck = 0x04
  case unregister = 0x05
  case discover = 0x06
  case discoverAck = 0x07
  case syncPing = 0x10
  case syncPong = 0x11
  case testTone = 0x12
  case audioOpus = 0x20
  case deviceConfig = 0x30
}

public struct SyncPacket: Sendable, Equatable {
  public var packetType: PacketType
  public var flags: UInt16
  public var nodeId: UInt32
  public var seq: UInt32
  public var timestampUs: Int64
  public var meta: UInt16
  public var payload: Data

  public init(
    packetType: PacketType,
    flags: UInt16 = 0,
    nodeId: UInt32 = 0,
    seq: UInt32 = 0,
    timestampUs: Int64 = 0,
    meta: UInt16 = 0,
    payload: Data = Data()
  ) {
    self.packetType = packetType
    self.flags = flags
    self.nodeId = nodeId
    self.seq = seq
    self.timestampUs = timestampUs
    self.meta = meta
    self.payload = payload
  }
}

public struct RegisterAckData: Sendable, Equatable {
  public var assignedNodeId: UInt32
  public var heartbeatIntervalMs: UInt16
  public var heartbeatTimeoutMs: UInt16

  public init(
    assignedNodeId: UInt32,
    heartbeatIntervalMs: UInt16 = UInt16(SYNC_HEARTBEAT_INTERVAL_MS),
    heartbeatTimeoutMs: UInt16 = UInt16(SYNC_HEARTBEAT_TIMEOUT_MS)
  ) {
    self.assignedNodeId = assignedNodeId
    self.heartbeatIntervalMs = heartbeatIntervalMs
    self.heartbeatTimeoutMs = heartbeatTimeoutMs
  }
}

public struct SyncPongData: Sendable, Equatable {
  public var serverReceiveUs: Int64
  public var serverSendUs: Int64

  public init(serverReceiveUs: Int64, serverSendUs: Int64) {
    self.serverReceiveUs = serverReceiveUs
    self.serverSendUs = serverSendUs
  }
}

public struct TestToneData: Sendable, Equatable {
  public var frequencyHz: UInt16
  public var durationMs: UInt16

  public init(frequencyHz: UInt16 = 880, durationMs: UInt16 = 250) {
    self.frequencyHz = frequencyHz
    self.durationMs = durationMs
  }
}

public enum SpeakerRole: UInt8, Sendable, Equatable, CaseIterable, Hashable {
  case full = 0
  case left = 1
  case right = 2
  case rearLeft = 3
  case rearRight = 4

  public var displayName: String {
    switch self {
    case .full: return "FULL"
    case .left: return "LEFT"
    case .right: return "RIGHT"
    case .rearLeft: return "REAR-LEFT"
    case .rearRight: return "REAR-RIGHT"
    }
  }

  public init?(cliName: String) {
    switch cliName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "full", "stereo", "f":
      self = .full
    case "left", "l":
      self = .left
    case "right", "r":
      self = .right
    case "rear-left", "rear_left", "rearleft", "rl":
      self = .rearLeft
    case "rear-right", "rear_right", "rearright", "rr":
      self = .rearRight
    default:
      return nil
    }
  }
}

public struct DeviceConfigData: Sendable, Equatable {
  public var speakerRole: SpeakerRole
  public var highPassEnabled: Bool
  public var highPassCutoffHz: UInt16
  public var volumePermille: UInt16
  public var latencyOffsetMs: Int16

  public init(
    speakerRole: SpeakerRole = .full,
    highPassEnabled: Bool = false,
    highPassCutoffHz: UInt16 = 220,
    volumePermille: UInt16 = 1000,
    latencyOffsetMs: Int16 = 0
  ) {
    self.speakerRole = speakerRole
    self.highPassEnabled = highPassEnabled
    self.highPassCutoffHz = highPassCutoffHz
    self.volumePermille = min(volumePermille, 1000)
    self.latencyOffsetMs = max(-150, min(150, latencyOffsetMs))
  }
}

public struct DiscoverAckData: Sendable, Equatable {
  public var hostPort: UInt16
  public var isStreaming: Bool
  public var nodeCount: UInt8
  public var hostName: String

  public init(
    hostPort: UInt16,
    isStreaming: Bool,
    nodeCount: UInt8,
    hostName: String
  ) {
    self.hostPort = hostPort
    self.isStreaming = isStreaming
    self.nodeCount = nodeCount
    self.hostName = hostName
  }
}

public enum PacketCodecError: Error, Equatable {
  case bufferTooSmall
  case invalidMagic
  case unsupportedVersion
  case unknownPacketType(UInt8)
  case payloadTooLarge
  case truncatedPayload
}

public enum PacketCodec {
  public static let headerSize = Int(SYNC_HEADER_BYTES)
  public static let maxPayloadBytes = Int(SYNC_MAX_PAYLOAD_BYTES)

  public static func encode(_ packet: SyncPacket) throws -> Data {
    guard packet.payload.count <= maxPayloadBytes else {
      throw PacketCodecError.payloadTooLarge
    }

    var data = Data(capacity: headerSize + packet.payload.count)
    appendLE(UInt32(SYNC_PACKET_MAGIC), to: &data)
    data.append(UInt8(SYNC_PROTOCOL_VERSION))
    data.append(packet.packetType.rawValue)
    appendLE(packet.flags, to: &data)
    appendLE(packet.nodeId, to: &data)
    appendLE(packet.seq, to: &data)
    appendLE(packet.timestampUs, to: &data)
    appendLE(UInt16(packet.payload.count), to: &data)
    appendLE(packet.meta, to: &data)
    data.append(packet.payload)
    return data
  }

  public static func decode(_ data: Data) throws -> SyncPacket {
    guard data.count >= headerSize else {
      throw PacketCodecError.bufferTooSmall
    }

    let magic: UInt32 = readLE(data, offset: 0)
    guard magic == UInt32(SYNC_PACKET_MAGIC) else {
      throw PacketCodecError.invalidMagic
    }

    let version = data[data.startIndex + 4]
    guard version == UInt8(SYNC_PROTOCOL_VERSION) else {
      throw PacketCodecError.unsupportedVersion
    }

    let rawType = data[data.startIndex + 5]
    guard let packetType = PacketType(rawValue: rawType) else {
      throw PacketCodecError.unknownPacketType(rawType)
    }

    let flags: UInt16 = readLE(data, offset: 6)
    let nodeId: UInt32 = readLE(data, offset: 8)
    let seq: UInt32 = readLE(data, offset: 12)
    let timestampUs: Int64 = readLE(data, offset: 16)
    let payloadLen = Int(readLE(data, offset: 24) as UInt16)
    let meta: UInt16 = readLE(data, offset: 26)

    guard payloadLen <= maxPayloadBytes else {
      throw PacketCodecError.payloadTooLarge
    }
    guard data.count >= headerSize + payloadLen else {
      throw PacketCodecError.truncatedPayload
    }

    let payloadStart = data.startIndex + headerSize
    let payload = Data(data[payloadStart ..< (payloadStart + payloadLen)])

    return SyncPacket(
      packetType: packetType,
      flags: flags,
      nodeId: nodeId,
      seq: seq,
      timestampUs: timestampUs,
      meta: meta,
      payload: payload
    )
  }

  public static func encodeRegisterAck(_ ack: RegisterAckData) -> Data {
    var data = Data(capacity: 8)
    appendLE(ack.assignedNodeId, to: &data)
    appendLE(ack.heartbeatIntervalMs, to: &data)
    appendLE(ack.heartbeatTimeoutMs, to: &data)
    return data
  }

  public static func decodeRegisterAck(_ data: Data) throws -> RegisterAckData {
    guard data.count >= 8 else {
      throw PacketCodecError.truncatedPayload
    }
    return RegisterAckData(
      assignedNodeId: readLE(data, offset: 0),
      heartbeatIntervalMs: readLE(data, offset: 4),
      heartbeatTimeoutMs: readLE(data, offset: 6)
    )
  }

  public static func encodeSyncPong(_ pong: SyncPongData) -> Data {
    var data = Data(capacity: 16)
    appendLE(pong.serverReceiveUs, to: &data)
    appendLE(pong.serverSendUs, to: &data)
    return data
  }

  public static func decodeSyncPong(_ data: Data) throws -> SyncPongData {
    guard data.count >= 16 else {
      throw PacketCodecError.truncatedPayload
    }
    return SyncPongData(
      serverReceiveUs: readLE(data, offset: 0),
      serverSendUs: readLE(data, offset: 8)
    )
  }

  public static func encodeTestTone(_ tone: TestToneData) -> Data {
    var data = Data(capacity: 8)
    appendLE(tone.frequencyHz, to: &data)
    appendLE(tone.durationMs, to: &data)
    appendLE(UInt32(0), to: &data)
    return data
  }

  public static func decodeTestTone(_ data: Data) throws -> TestToneData {
    guard data.count >= 8 else {
      throw PacketCodecError.truncatedPayload
    }
    return TestToneData(
      frequencyHz: readLE(data, offset: 0),
      durationMs: readLE(data, offset: 2)
    )
  }

  public static func encodeDeviceConfig(_ config: DeviceConfigData) -> Data {
    var data = Data(capacity: 12)
    data.append(config.speakerRole.rawValue)
    data.append(config.highPassEnabled ? 1 : 0)
    appendLE(config.highPassCutoffHz, to: &data)
    appendLE(min(config.volumePermille, 1000), to: &data)
    appendLE(max(-150, min(150, config.latencyOffsetMs)), to: &data)
    appendLE(UInt32(0), to: &data)
    return data
  }

  public static func decodeDeviceConfig(_ data: Data) throws -> DeviceConfigData {
    guard data.count >= 12 else {
      throw PacketCodecError.truncatedPayload
    }
    let rawRole = data[data.startIndex]
    let role = SpeakerRole(rawValue: rawRole) ?? .full
    let hpfEnabled = data[data.startIndex + 1] != 0
    let cutoff: UInt16 = readLE(data, offset: 2)
    let vol: UInt16 = readLE(data, offset: 4)
    let offsetMs: Int16 = readLE(data, offset: 6)
    return DeviceConfigData(
      speakerRole: role,
      highPassEnabled: hpfEnabled,
      highPassCutoffHz: cutoff,
      volumePermille: vol,
      latencyOffsetMs: offsetMs
    )
  }

  public static func encodeDiscoverAck(_ ack: DiscoverAckData) -> Data {
    var data = Data(capacity: 36)
    appendLE(ack.hostPort, to: &data)
    data.append(ack.isStreaming ? 1 : 0)
    data.append(ack.nodeCount)

    var nameBytes = Array(ack.hostName.utf8.prefix(31))
    while nameBytes.count < 32 {
      nameBytes.append(0)
    }
    data.append(contentsOf: nameBytes)
    return data
  }

  public static func decodeDiscoverAck(_ data: Data) throws -> DiscoverAckData {
    guard data.count >= 36 else {
      throw PacketCodecError.truncatedPayload
    }
    let hostPort: UInt16 = readLE(data, offset: 0)
    let isStreaming = data[data.startIndex + 2] != 0
    let nodeCount = data[data.startIndex + 3]
    let nameSlice = data[(data.startIndex + 4) ..< (data.startIndex + 36)]
    let rawName = nameSlice.prefix { $0 != 0 }
    let hostName = String(decoding: rawName, as: UTF8.self)
    return DiscoverAckData(
      hostPort: hostPort,
      isStreaming: isStreaming,
      nodeCount: nodeCount,
      hostName: hostName
    )
  }

  private static func appendLE<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
    var le = value.littleEndian
    withUnsafeBytes(of: &le) { bytes in
      data.append(contentsOf: bytes)
    }
  }

  private static func readLE<T: FixedWidthInteger>(_ data: Data, offset: Int) -> T {
    var raw: T = 0
    _ = withUnsafeMutableBytes(of: &raw) { dst in
      data.copyBytes(
        to: dst,
        from: (data.startIndex + offset) ..< (data.startIndex + offset + MemoryLayout<T>.size)
      )
    }
    return T(littleEndian: raw)
  }
}
