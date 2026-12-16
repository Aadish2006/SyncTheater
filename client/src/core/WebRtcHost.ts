import type {
  RtcIceCandidatePayload,
  RtcSessionDescriptionPayload,
  WebRtcIceState,
} from '@synctheater/shared';

const OPUS_MUSIC_PARAMS: Record<string, string> = {
  stereo: '1',
  'sprop-stereo': '1',
  maxaveragebitrate: '128000',
  useinbandfec: '1',
};

/**
 * Tunes the Opus fmtp line in an SDP offer/answer for 128 kbps stereo music
 * with in-band FEC over local Wi-Fi.
 */
export function mungeOpusStereoSdp(sdp: string): string {
  const lineBreak = sdp.includes('\r\n') ? '\r\n' : '\n';
  const lines = sdp.split(/\r?\n/);

  const rtpmapIndex = lines.findIndex((line) =>
    /^a=rtpmap:(\d+)\s+opus\/48000\/2/i.test(line),
  );
  if (rtpmapIndex === -1) {
    return sdp;
  }

  const ptMatch = /^a=rtpmap:(\d+)\s+opus\/48000\/2/i.exec(lines[rtpmapIndex]);
  if (!ptMatch) {
    return sdp;
  }
  const pt = ptMatch[1];

  const fmtpPrefix = `a=fmtp:${pt} `;
  const fmtpIndex = lines.findIndex((line) => line.startsWith(fmtpPrefix));

  if (fmtpIndex !== -1) {
    const rawParams = lines[fmtpIndex].slice(fmtpPrefix.length).trim();
    const pairs = rawParams
      .split(';')
      .map((s) => s.trim())
      .filter(Boolean);

    const paramMap = new Map<string, string>();
    for (const pair of pairs) {
      const eqIdx = pair.indexOf('=');
      if (eqIdx !== -1) {
        paramMap.set(pair.slice(0, eqIdx).trim(), pair.slice(eqIdx + 1).trim());
      } else {
        paramMap.set(pair, '');
      }
    }

    for (const [k, v] of Object.entries(OPUS_MUSIC_PARAMS)) {
      paramMap.set(k, v);
    }

    const serialized = Array.from(paramMap.entries())
      .map(([k, v]) => (v ? `${k}=${v}` : k))
      .join(';');
    lines[fmtpIndex] = `${fmtpPrefix}${serialized}`;
  } else {
    const defaults = [
      'minptime=10',
      ...Object.entries(OPUS_MUSIC_PARAMS).map(([k, v]) => `${k}=${v}`),
    ].join(';');
    lines.splice(rtpmapIndex + 1, 0, `${fmtpPrefix}${defaults}`);
  }

  return lines.join(lineBreak);
}

interface HostPeerEntry {
  pc: RTCPeerConnection;
  pendingIce: RtcIceCandidatePayload[];
  remoteDescSet: boolean;
  iceState: WebRtcIceState;
}

export interface HostSignalingCallbacks {
  sendOffer: (targetId: string, sdp: RtcSessionDescriptionPayload) => void;
  sendIceCandidate: (
    targetId: string,
    candidate: RtcIceCandidatePayload,
  ) => void;
  onPeerStatesChange: (states: Record<string, WebRtcIceState>) => void;
}

/**
 * Manages one P2P RTCPeerConnection (iceServers: []) per connected Guest
 * when Host live capture is active.
 */
export class WebRtcHostManager {
  private stream: MediaStream | null = null;
  private peers = new Map<string, HostPeerEntry>();

  constructor(private readonly callbacks: HostSignalingCallbacks) {}

  start(stream: MediaStream, guestIds: string[]): void {
    this.stop();
    this.stream = stream;
    this.syncGuests(guestIds);
  }

  syncGuests(guestIds: string[]): void {
    if (!this.stream) return;

    const targetSet = new Set(guestIds);

    for (const [peerId] of this.peers) {
      if (!targetSet.has(peerId)) {
        this.closePeer(peerId);
      }
    }

    for (const guestId of guestIds) {
      if (!this.peers.has(guestId)) {
        void this.createOfferForGuest(guestId);
      }
    }
  }

  async handleAnswer(
    fromId: string,
    sdp: RtcSessionDescriptionPayload,
  ): Promise<void> {
    const entry = this.peers.get(fromId);
    if (!entry) return;

    await entry.pc.setRemoteDescription(new RTCSessionDescription(sdp));
    entry.remoteDescSet = true;

    for (const candidate of entry.pendingIce) {
      await entry.pc.addIceCandidate(new RTCIceCandidate(candidate));
    }
    entry.pendingIce = [];
  }

  async handleIceCandidate(
    fromId: string,
    candidate: RtcIceCandidatePayload,
  ): Promise<void> {
    const entry = this.peers.get(fromId);
    if (!entry) return;

    if (!entry.remoteDescSet) {
      entry.pendingIce.push(candidate);
      return;
    }

    await entry.pc.addIceCandidate(new RTCIceCandidate(candidate));
  }

  stop(): void {
    this.stream = null;
    for (const peerId of Array.from(this.peers.keys())) {
      this.closePeer(peerId);
    }
    this.emitStates();
  }

  private async createOfferForGuest(guestId: string): Promise<void> {
    if (!this.stream) return;

    const pc = new RTCPeerConnection({ iceServers: [] });
    const entry: HostPeerEntry = {
      pc,
      pendingIce: [],
      remoteDescSet: false,
      iceState: pc.iceConnectionState as WebRtcIceState,
    };
    this.peers.set(guestId, entry);
    this.emitStates();

    for (const track of this.stream.getAudioTracks()) {
      pc.addTrack(track, this.stream);
    }

    pc.onicecandidate = (event) => {
      if (!event.candidate) return;
      this.callbacks.sendIceCandidate(guestId, event.candidate.toJSON());
    };

    pc.oniceconnectionstatechange = () => {
      const current = this.peers.get(guestId);
      if (!current || current.pc !== pc) return;
      current.iceState = pc.iceConnectionState as WebRtcIceState;
      this.emitStates();
    };

    try {
      const offer = await pc.createOffer({
        offerToReceiveAudio: false,
        offerToReceiveVideo: false,
      });

      const tunedSdp = offer.sdp ? mungeOpusStereoSdp(offer.sdp) : offer.sdp;
      const finalOffer: RTCSessionDescriptionInit = {
        type: offer.type,
        sdp: tunedSdp,
      };

      await pc.setLocalDescription(finalOffer);
      if (this.peers.get(guestId)?.pc !== pc) return;

      this.callbacks.sendOffer(guestId, {
        type: finalOffer.type ?? 'offer',
        sdp: finalOffer.sdp,
      });
    } catch {
      this.closePeer(guestId);
    }
  }

  private closePeer(peerId: string): void {
    const entry = this.peers.get(peerId);
    if (!entry) return;
    entry.pc.onicecandidate = null;
    entry.pc.oniceconnectionstatechange = null;
    try {
      entry.pc.close();
    } catch {
      // Ignore close errors
    }
    this.peers.delete(peerId);
    this.emitStates();
  }

  private emitStates(): void {
    const map: Record<string, WebRtcIceState> = {};
    for (const [id, entry] of this.peers) {
      map[id] = entry.iceState;
    }
    this.callbacks.onPeerStatesChange(map);
  }
}
