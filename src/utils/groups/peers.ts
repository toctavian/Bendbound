import type { GroupRoom } from '@/services/groups/client';
import type { Coordinate, MotorcycleType } from '@/types';
import type { ClockReading, ServerClockSample } from './clock';
import { serverTimeBounds } from './clock';
import { calibratedGroupFixFreshness } from './location';
import { motorcycleTypeOrDefault } from '@/data/motorcycles';
export type GroupMapPeer = { userId: string; displayName: string; motorcycleType: MotorcycleType; point: Coordinate; heading: number | null; freshness: 'fresh' | 'stale' | 'offline' };
export function groupMapPeers(room: GroupRoom | null, ownId: string | undefined, clock: ServerClockSample | null, reading: ClockReading): GroupMapPeer[] {
  const bounds = serverTimeBounds(clock, reading);
  if (!ownId || !bounds || !room || room.state !== 'riding' || room.expiresAt <= bounds.latest) return [];
  return room.members.flatMap(member => {
    const freshness = calibratedGroupFixFreshness(member.fix, clock, reading);
    if (member.userId === ownId || !member.sharing || !member.fix || freshness === 'hidden') return [];
    return [{ userId: member.userId, displayName: member.displayName, motorcycleType: motorcycleTypeOrDefault(member.motorcycleType),
      point: { latitude: member.fix.latitude, longitude: member.fix.longitude }, heading: member.fix.headingDeg, freshness }];
  });
}
