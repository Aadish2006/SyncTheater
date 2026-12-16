import { randomUUID } from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import type { TrackInfo } from '@synctheater/shared';

const TRACK_DIR = path.join(os.tmpdir(), 'synctheater-tracks');

interface StoredTrack {
  info: TrackInfo;
  filePath: string;
}

export class TrackStore {
  private current: StoredTrack | null = null;

  constructor() {
    fs.mkdirSync(TRACK_DIR, { recursive: true });
  }

  saveTrack(params: {
    name: string;
    mimeType: string;
    buffer: Buffer;
  }): TrackInfo {
    this.clearCurrent();

    const id = randomUUID();
    const safeBaseName = path.basename(params.name).replace(/[^\w.\- ()]/g, '_');
    const filePath = path.join(TRACK_DIR, `${id}-${safeBaseName}`);
    fs.writeFileSync(filePath, params.buffer);

    const info: TrackInfo = {
      id,
      name: params.name,
      mimeType: params.mimeType || 'audio/mpeg',
      sizeBytes: params.buffer.byteLength,
      url: `/api/tracks/${id}`,
    };

    this.current = { info, filePath };
    return info;
  }

  getActiveTrack(): TrackInfo | null {
    return this.current?.info ?? null;
  }

  getTrackFile(id: string): StoredTrack | null {
    if (!this.current || this.current.info.id !== id) {
      return null;
    }
    return this.current;
  }

  clearCurrent(): void {
    if (!this.current) return;
    try {
      if (fs.existsSync(this.current.filePath)) {
        fs.unlinkSync(this.current.filePath);
      }
    } catch {
      // Ignore cleanup errors on temp files
    }
    this.current = null;
  }
}
