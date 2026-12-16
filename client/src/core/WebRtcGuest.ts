import type {
  RtcIceCandidatePayload,
  RtcSessionDescriptionPayload,
  WebRtcIceState,
} from '@synctheater/shared';
import { mungeOpusStereoSdp } from './WebRtcHost';

export interface GuestSignalingCallbacks {
  sendAnswer: (targetId: string, sdp: RtcSessionDescriptionPayload) => void;
  sendIceCandidate: (
    targetId: string,
    candidate: RtcIceCandidatePayload,
  ) => void;
  onIceStateChange: (state: WebRtcIceState) => void;
  onRemoteStream: (stream: MediaStream | null) => void;
}

/**
 * Manages the Guest's P2P RTCPeerConnection (iceServers: []).
 * Attaches incoming MediaStream to a hidden <audio> element (required by
 * Chromium to wake WebRTC decoding) and exposes Direct Audio Mode fallback.
 */
export class WebRtcGuestReceiver {
  private pc: RTCPeerConnection | null = null;
  private hostId: string | null = null;
  private remoteDescSet = false;
  private pendingIce: RtcIceCandidatePayload[] = [];
  private remoteStream: MediaStream | null = null;
  private audioEl: HTMLAudioElement | null = null;
  private directAudioMode = false;

  constructor(private readonly callbacks: GuestSignalingCallbacks) {}

  setDirectAudioMode(enabled: boolean): void {
    this.directAudioMode = enabled;
    if (this.audioEl) {
      this.audioEl.muted = !enabled;
      if (enabled && this.remoteStream) {
        void this.audioEl.play().catch(() => {});
      }
    }
  }

  /**
   * Call inside a user gesture (e.g. Tap to Join) or after ontrack to ensure
   * the hidden <audio> element starts pumping WebRTC frames on mobile browsers.
   */
  async ensureElementPlaying(): Promise<void> {
    if (this.audioEl && this.remoteStream) {
      this.audioEl.muted = !this.directAudioMode;
      try {
        await this.audioEl.play();
      } catch {
        // Browser may require a tap first; unlockAudio() will retry
      }
    }
  }

  getRemoteStream(): MediaStream | null {
    return this.remoteStream;
  }

  async handleOffer(
    fromId: string,
    sdp: RtcSessionDescriptionPayload,
  ): Promise<void> {
    this.close();

    const pc = new RTCPeerConnection({ iceServers: [] });
    this.pc = pc;
    this.hostId = fromId;
    this.remoteDescSet = false;
    this.pendingIce = [];

    this.callbacks.onIceStateChange(pc.iceConnectionState as WebRtcIceState);

    pc.onicecandidate = (event) => {
      if (!event.candidate || !this.hostId) return;
      this.callbacks.sendIceCandidate(this.hostId, event.candidate.toJSON());
    };

    pc.oniceconnectionstatechange = () => {
      if (this.pc !== pc) return;
      this.callbacks.onIceStateChange(pc.iceConnectionState as WebRtcIceState);
    };

    pc.ontrack = (event) => {
      if (this.pc !== pc) return;
      const stream = event.streams[0] ?? new MediaStream([event.track]);
      this.remoteStream = stream;
      this.attachAudioElement(stream);
      this.callbacks.onRemoteStream(stream);
    };

    await pc.setRemoteDescription(new RTCSessionDescription(sdp));
    this.remoteDescSet = true;

    for (const candidate of this.pendingIce) {
      await pc.addIceCandidate(new RTCIceCandidate(candidate));
    }
    this.pendingIce = [];

    const answer = await pc.createAnswer();
    const tunedSdp = answer.sdp ? mungeOpusStereoSdp(answer.sdp) : answer.sdp;
    const finalAnswer: RTCSessionDescriptionInit = {
      type: answer.type,
      sdp: tunedSdp,
    };

    await pc.setLocalDescription(finalAnswer);
    this.callbacks.sendAnswer(fromId, {
      type: finalAnswer.type ?? 'answer',
      sdp: finalAnswer.sdp,
    });
  }

  async handleIceCandidate(
    fromId: string,
    candidate: RtcIceCandidatePayload,
  ): Promise<void> {
    if (!this.pc || this.hostId !== fromId) return;
    if (!this.remoteDescSet) {
      this.pendingIce.push(candidate);
      return;
    }
    await this.pc.addIceCandidate(new RTCIceCandidate(candidate));
  }

  close(): void {
    if (this.pc) {
      this.pc.onicecandidate = null;
      this.pc.oniceconnectionstatechange = null;
      this.pc.ontrack = null;
      try {
        this.pc.close();
      } catch {
        // Ignore
      }
      this.pc = null;
    }
    if (this.audioEl) {
      this.audioEl.pause();
      this.audioEl.srcObject = null;
    }
    this.hostId = null;
    this.remoteDescSet = false;
    this.pendingIce = [];
    this.remoteStream = null;
    this.callbacks.onRemoteStream(null);
    this.callbacks.onIceStateChange('idle');
  }

  private attachAudioElement(stream: MediaStream): void {
    if (!this.audioEl) {
      const el = document.createElement('audio');
      el.autoplay = true;
      el.setAttribute('playsinline', 'true');
      el.style.display = 'none';
      this.audioEl = el;
    }
    this.audioEl.srcObject = stream;
    this.audioEl.muted = !this.directAudioMode;
    void this.audioEl.play().catch(() => {
      // Unlock tap will trigger ensureElementPlaying()
    });
  }
}
