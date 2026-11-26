import type { DraftRoute, NavigationManeuver, Tour } from '@/types';

export type CarPlayRoute = Omit<DraftRoute, 'curves' | 'maneuvers'> & { id: string; maneuvers: NavigationManeuver[] };
const cache = new WeakMap<object, CarPlayRoute | null>();

// GPX-only tracks cannot supply turn guidance. Do not advertise them as
// navigable CarPlay routes until they have been routed and have instructions.
export function carPlayRoute(route: DraftRoute | Tour): CarPlayRoute | null {
  if (cache.has(route)) return cache.get(route)!;
  const maneuvers = route.maneuvers ?? [];
  const valid = route.route.length >= 2 && route.route.every((p) => Number.isFinite(p.latitude) && Math.abs(p.latitude) <= 90 && Number.isFinite(p.longitude) && Math.abs(p.longitude) <= 180)
    && route.route.some((p) => p.latitude !== route.route[0].latitude || p.longitude !== route.route[0].longitude)
    && Number.isFinite(route.distanceKm) && route.distanceKm > 0 && Number.isFinite(route.durationMin) && route.durationMin > 0 && maneuvers.some((m) => m.type > 3)
    && maneuvers.every((m, i) => m.instruction.trim() && Number.isInteger(m.beginShapeIndex) && Number.isInteger(m.endShapeIndex)
      && m.beginShapeIndex >= 0 && m.endShapeIndex >= m.beginShapeIndex && m.endShapeIndex < route.route.length
      && (i === 0 || m.beginShapeIndex >= maneuvers[i - 1].beginShapeIndex));
  if (!valid) { cache.set(route, null); return null; }
  const data = { stops: route.stops, roundTrip: route.roundTrip, title: route.title, route: route.route, maneuvers, durationMin: route.durationMin, distanceKm: route.distanceKm, profile: 'profile' in route ? route.profile : 'winding' as const };
  let hash = 2166136261;
  for (const char of JSON.stringify(data)) hash = Math.imul(hash ^ char.charCodeAt(0), 16777619);
  const nativeId = 'carPlayId' in route && typeof route.carPlayId === 'string' && route.carPlayId.startsWith('carplay-') ? route.carPlayId : undefined;
  const result = { ...data, ...(nativeId ? { carPlayId: nativeId } : {}), id: nativeId ?? `route-${(hash >>> 0).toString(16)}` };
  cache.set(route, result);
  return result;
}

export function carPlayLibrary(tours: Tour[], active: DraftRoute | null) {
  const routes = [active ? carPlayRoute(active) : null, ...tours.filter((tour) => tour.saved && !tour.recording).map(carPlayRoute)]
    .filter((route): route is CarPlayRoute => route !== null);
  return [...new Map(routes.map((route) => [route.id, route])).values()];
}
