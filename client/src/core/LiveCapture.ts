export interface LiveCaptureSession {
  stream: MediaStream;
  audioTrack: MediaStreamTrack;
  trackLabel: string;
  displaySurface: string;
  suppressLocalAudioPlayback: boolean;
}

/**
 * Captures Host tab/system audio via getDisplayMedia with voice processing
 * disabled, immediately discards the video track, and returns the raw audio MediaStream.
 */
export class LiveAudioCapturer {
  private stream: MediaStream | null = null;

  async start(onEnded: () => void): Promise<LiveCaptureSession> {
    this.stop();

    if (!navigator.mediaDevices?.getDisplayMedia) {
      throw new Error(
        'Tab/system audio capture requires Chrome or Edge on localhost/HTTPS.',
      );
    }

    const displayOptions: DisplayMediaStreamOptions & {
      systemAudio?: string;
      suppressLocalAudioPlayback?: boolean;
      selfBrowserSurface?: string;
    } = {
      audio: {
        echoCancellation: false,
        noiseSuppression: false,
        autoGainControl: false,
      },
      video: true,
      systemAudio: 'include',
      suppressLocalAudioPlayback: true,
      selfBrowserSurface: 'exclude',
    };

    const stream = await navigator.mediaDevices.getDisplayMedia(displayOptions);

    const firstVideoTrack = stream.getVideoTracks()[0];
    const videoSettings = firstVideoTrack?.getSettings() as
      | (MediaTrackSettings & { displaySurface?: string })
      | undefined;

    for (const videoTrack of stream.getVideoTracks()) {
      videoTrack.stop();
      stream.removeTrack(videoTrack);
    }

    const audioTracks = stream.getAudioTracks();
    if (audioTracks.length === 0) {
      stream.getTracks().forEach((t) => t.stop());
      throw new Error(
        'No audio track captured. Please enable "Share tab audio" or "Share system audio" in the browser prompt.',
      );
    }

    const audioTrack = audioTracks[0];
    const audioSettings = audioTrack.getSettings() as MediaTrackSettings & {
      suppressLocalAudioPlayback?: boolean;
      displaySurface?: string;
    };

    const displaySurface =
      audioSettings.displaySurface ??
      videoSettings?.displaySurface ??
      'unknown';
    const suppressLocalAudioPlayback = Boolean(
      audioSettings.suppressLocalAudioPlayback,
    );

    audioTrack.onended = () => {
      this.stop();
      onEnded();
    };

    this.stream = stream;

    return {
      stream,
      audioTrack,
      trackLabel: audioTrack.label || 'Captured Tab/System Audio',
      displaySurface,
      suppressLocalAudioPlayback,
    };
  }

  stop(): void {
    if (!this.stream) return;
    for (const track of this.stream.getTracks()) {
      track.onended = null;
      track.stop();
    }
    this.stream = null;
  }
}
