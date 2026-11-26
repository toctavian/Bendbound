import type { AppSettings, Coordinate } from '@/types';
import type { PlaceSuggestion } from '@/utils/places';
import { fetchPlaceSuggestions } from '@/utils/places';
import { buildPointToPoint, snapDraftToRoads } from '@/utils/routes';
import { carPlayRoute } from './routes';

export type CarPlayRequest = {
  id: string;
  kind: 'search' | 'route';
  center: Coordinate;
  query?: string;
  destination?: PlaceSuggestion;
};
const validPoint = (point: Coordinate | undefined) => point && Number.isFinite(point.latitude) && Math.abs(point.latitude) <= 90
  && Number.isFinite(point.longitude) && Math.abs(point.longitude) <= 180;

// Use the phone's providers and routing policy, including public Valhalla abroad.
// Previewing a search result never starts or modifies a recording.
export async function executeCarPlayRequest(request: CarPlayRequest, settings: Pick<AppSettings, 'routingProfile' | 'avoidMotorways'>, signal: AbortSignal) {
  const checkCancelled = () => { if (signal.aborted) throw new Error('Search cancelled.'); };
  checkCancelled();
  if (!validPoint(request.center)) throw new Error('Waiting for GPS. Try Search again shortly.');
  if (request.kind === 'search') {
    const places = await fetchPlaceSuggestions(request.query ?? '', request.center, signal);
    checkCancelled();
    return { places };
  }
  if (request.kind !== 'route' || !validPoint(request.destination) || !request.destination?.name.trim()) {
    throw new Error('Choose a valid destination.');
  }
  const destination = request.destination;
  const draft = { ...buildPointToPoint(request.center, destination, settings.routingProfile ?? 'winding', destination.name), stops: [destination] };
  const routed = await snapDraftToRoads(draft, { avoidMotorways: settings.avoidMotorways });
  checkCancelled();
  const route = carPlayRoute(routed);
  if (!route) throw new Error('No route with turn instructions was found. Try a nearby destination.');
  return { route };
}
