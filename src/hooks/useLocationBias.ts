import { useCallback, useEffect, useRef, useState } from 'react';
import { AppState } from 'react-native';
import * as Location from 'expo-location';
import type { Coordinate } from '@/types';

// One foreground lookup on opening/resuming the app. Do not prompt for location
// or start a continuous/background watcher just to centre the map and search.
export function useLocationBias() {
  const [position, setPosition] = useState<Coordinate | null>(null);
  const revision = useRef(0);
  const updatePosition = useCallback((point: Coordinate | null) => {
    revision.current++;
    setPosition(point);
  }, []);
  useEffect(() => {
    let disposed = false;
    const refresh = async () => {
      const request = ++revision.current;
      const current = () => !disposed && request === revision.current;
      const apply = (fix: Location.LocationObject | null) => {
        if (!current() || !fix) return;
        const { latitude, longitude } = fix.coords;
        if (Number.isFinite(latitude) && Math.abs(latitude) <= 90 && Number.isFinite(longitude) && Math.abs(longitude) <= 180) {
          setPosition({ latitude, longitude });
        }
      };
      try {
        const permission = await Location.getForegroundPermissionsAsync();
        if (!current()) return;
        if (!permission.granted || !await Location.hasServicesEnabledAsync()) {
          if (current()) setPosition(null);
          return;
        }
        if (!current()) return;
        try { apply(await Location.getLastKnownPositionAsync({ maxAge: 60000, requiredAccuracy: 1000 })); } catch { /* Still try a fresh fix. */ }
        if (!current()) return;
        apply(await Location.getCurrentPositionAsync({ accuracy: Location.Accuracy.Balanced, mayShowUserSettingsDialog: false }));
      } catch { /* Search and manual map browsing remain available without a fix. */ }
    };
    void refresh();
    const subscription = AppState.addEventListener('change', state => {
      if (state === 'active') void refresh();
      else revision.current++; // Ignore lookups that finish after leaving the foreground.
    });
    return () => { disposed = true; subscription.remove(); };
  }, []);
  return [position, updatePosition] as const;
}
