import os from 'node:os';
import type { NetworkCandidate } from '@synctheater/shared';

const VIRTUAL_INTERFACE_PATTERN =
  /^(utun|tun|tap|bridge|docker|veth|vbox|vmnet|awdl|llw|anpi|lo)/i;

const PREFERRED_INTERFACE_PATTERN =
  /^(en0|en1|eth\d*|wlan\d*|wi-?fi|ethernet)/i;

function isPrivateLanIpv4(ip: string): boolean {
  if (ip.startsWith('192.168.') || ip.startsWith('10.')) {
    return true;
  }
  const match = /^172\.(\d+)\./.exec(ip);
  if (match) {
    const secondOctet = Number(match[1]);
    return secondOctet >= 16 && secondOctet <= 31;
  }
  return false;
}

function scoreInterface(interfaceName: string, address: string): number {
  let score = 0;

  if (PREFERRED_INTERFACE_PATTERN.test(interfaceName)) {
    score += 50;
  }
  if (interfaceName === 'en0') {
    score += 20;
  }
  if (isPrivateLanIpv4(address)) {
    score += 30;
  }
  if (address.startsWith('169.254.')) {
    // Link-local fallback address; rarely routable for phone guests
    score -= 100;
  }
  if (VIRTUAL_INTERFACE_PATTERN.test(interfaceName)) {
    score -= 80;
  }

  return score;
}

/**
 * Inspects host network interfaces and returns sorted external IPv4 candidates
 * along with the best primary LAN IP for mobile QR code scanning.
 */
export function detectLanNetwork(): {
  primaryIp: string;
  candidates: NetworkCandidate[];
} {
  const overrideIp = process.env.HOST_IP?.trim();
  const interfaces = os.networkInterfaces();
  const candidates: NetworkCandidate[] = [];

  for (const [interfaceName, entries] of Object.entries(interfaces)) {
    if (!entries) continue;

    for (const entry of entries) {
      if (entry.family !== 'IPv4' || entry.internal) {
        continue;
      }

      candidates.push({
        interfaceName,
        address: entry.address,
        priority: scoreInterface(interfaceName, entry.address),
      });
    }
  }

  candidates.sort((a, b) => b.priority - a.priority);

  if (overrideIp) {
    return {
      primaryIp: overrideIp,
      candidates,
    };
  }

  const primaryIp = candidates[0]?.address ?? '127.0.0.1';
  return { primaryIp, candidates };
}
