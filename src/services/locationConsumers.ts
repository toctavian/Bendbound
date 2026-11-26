import type { LocationObject } from 'expo-location';

type SharingConsumer = {
  active: () => boolean;
  locations: (locations: LocationObject[], error?: { message: string } | null) => Promise<void>;
};
let sharing: SharingConsumer | undefined;
// The recorder owns the one native GPS task; sharing consumes its delivered
// samples independently. No screen, second watcher or coordinate queue is needed.
export function registerSharingConsumer(consumer: SharingConsumer) { sharing = consumer; }
export function sharingLocationActive() { return sharing?.active() ?? false; }
export async function consumeSharingLocations(locations: LocationObject[], error?: { message: string } | null) {
  await sharing?.locations(locations, error);
}
