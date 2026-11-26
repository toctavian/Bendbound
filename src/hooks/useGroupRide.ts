import { useEffect, useState } from 'react';
import { AppState } from 'react-native';
import { groupLiveState, subscribeGroupLive, refreshGroupLive, resumeGroupLocationUpdates } from '@/services/groups/live';

export function useGroupLive() {
  const [state, setState] = useState(groupLiveState);
  const [reading, setReading] = useState(() => ({ wallTimeMs: Date.now(), monotonicTimeMs: performance.now() }));
  useEffect(() => {
    const tick = () => { if (AppState.currentState === 'active') setReading({ wallTimeMs: Date.now(), monotonicTimeMs: performance.now() }); };
    tick();
    const timer = setInterval(tick, 1000);
    const resume = AppState.addEventListener('change', next => { if (next === 'active') tick(); });
    return () => { clearInterval(timer); resume.remove(); };
  }, [state]);
  useEffect(() => subscribeGroupLive(() => setState(groupLiveState())), []);
  return { ...state, reading };
}
// Exactly one root-level poller. Background publishing uses native GPS delivery,
// not JS timers; peer reads are only needed while looking at the phone screen.
export function useGroupRideSync() {
  useEffect(() => {
    void resumeGroupLocationUpdates().catch(() => {});
    const refresh = () => { if (AppState.currentState === 'active') void refreshGroupLive(); };
    refresh();
    const timer = setInterval(refresh, 5000);
    const subscription = AppState.addEventListener('change', next => { if (next === 'active') refresh(); });
    return () => { clearInterval(timer); subscription.remove(); };
  }, []);
}
