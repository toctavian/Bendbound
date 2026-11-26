import { createCarPlayGroupBridge } from '@/services/carplay/groups';
import { groupLiveState, subscribeGroupLive, refreshGroupLive } from '@/services/groups/live';
import { accountSession } from '@/services/auth/cognito';
import { groupSessionApi } from '@/services/auth/groupSessions';
import { roomClient } from '@/services/groups/lobby';
import { useEffect, useRef } from 'react';
import * as Location from 'expo-location';
import { useApp } from '@/state/AppProvider';
import { readRideState } from '@/services/rideStore';
import { endRide, pauseRide, recoverRide, resumeRide, startRide } from '@/services/rideTracking';
import { carPlay, setCarPlayConnected, type CarPlayState } from '@/services/carplay/native';
import { executeCarPlayRequest } from '@/services/carplay/search';
import { carPlayLibrary, carPlayRoute } from '@/services/carplay/routes';
import { routeColors } from '@/data/routeColors';
import { rideMapStyle } from '@/utils/mapStyle';
import { colors } from '@/theme';
import { motorcycleTypeOrDefault } from '@/data/motorcycles';

const mapStyleJSON = JSON.stringify(rideMapStyle);

export function useCarPlay() {
  const app = useApp();
  const current = useRef(app);
  useEffect(() => { current.current = app; }, [app]);
  useEffect(() => {
    if (!carPlay || !app.ready) return;
    const native = carPlay;
    const group = createCarPlayGroupBridge({
      endpoint: roomClient?.baseUrl, sessionEndpoint: groupSessionApi?.baseUrl,
      state: () => ({ accountId: accountSession.state().account?.id, logoutPending: accountSession.state().logoutPending, room: groupLiveState().room }),
      token: () => accountSession.accessToken(), refresh: refreshGroupLive,
      send: async json => { await native.setGroup?.(json); },
    });
    const groupSubscription = subscribeGroupLive(() => { void group.update(); });
    const accountSubscription = accountSession.subscribe(() => { void group.update(); });
    let disposed = false, busy = false, handled = 0, libraryJSON = '';
    let initialized = false;
    let inFlight: { id: string; controller: AbortController } | undefined;
    const tick = async () => {
      if (busy || disposed) return;
      busy = true;
      try {
        if (!initialized) { await recoverRide(); initialized = true; }
        const state = JSON.parse(await native.getState()) as CarPlayState;
        setCarPlayConnected(state.connected);
        group.context(state);
        // Search/routing runs alongside synchronization so slow network requests
        // cannot delay End, Mute, recording acknowledgements or phone updates.
        const request = state.connected ? state.request : undefined;
        if (inFlight?.id !== request?.id) {
          inFlight?.controller.abort();
          inFlight = undefined;
          if (request) {
            const controller = new AbortController();
            inFlight = { id: request.id, controller };
            const reply = async (payload: unknown) => {
              if (!disposed && !controller.signal.aborted && inFlight?.id === request.id) {
                await native.completeRequest(request.id, JSON.stringify(payload));
              }
            };
            void executeCarPlayRequest(request, current.current.settings, controller.signal)
              .then(reply, error => reply({ error: error instanceof Error ? error.message : 'Search is unavailable. Please try again.' }))
              .catch(() => { /* A timed-out/disconnected native request is already dismissed. */ });
          }
        }
        const latest = current.current;
        let voice = latest.settings.voiceGuidance;
        if (state.revision > handled) {
          // Resolve the vehicle action before sending a phone snapshot. Native
          // rejects snapshots for an older revision so a late poll cannot undo it.
          const existing = readRideState().active;
          try {
            if (state.command === 'start' && state.route) {
              if (existing && (existing.route ? carPlayRoute(existing.route)?.id : null) !== state.route.id) {
                throw new Error('Finish the current ride on your phone before starting another route.');
              }
              const permission = await Location.getBackgroundPermissionsAsync();
              if (native.startRecordingService && (await Location.getForegroundPermissionsAsync()).android?.accuracy !== 'fine') {
                throw new Error('Enable precise location on your phone before starting a ride.');
              }
              if (!permission.granted) throw new Error('Open Bendbound on your phone and enable background location (Always or Allow all the time) to record and synchronize this ride.');
              if (!existing) await startRide('navigation', { ...state.route, curves: 0 }, native);
              else if (existing.session.activeSince === null) await resumeRide(native);
              latest.setActiveRoute({ ...state.route, curves: 0 });
            } else if (state.command === 'pause') await pauseRide();
            else if (state.command === 'resume') await resumeRide(native);
            else if (state.command === 'end' || state.command === 'discard') {
              const tour = await endRide(state.command === 'discard');
              if (tour) latest.saveTour(tour);
              latest.setActiveRoute(null);
            } else if (state.command === 'voice') { voice = state.voice; latest.updateSettings({ voiceGuidance: state.voice }); }
          } catch (error) {
            await native.reportError(error instanceof Error ? error.message : 'Open Bendbound on your phone to continue.');
          }
          handled = state.revision;
        }
        const ride = readRideState().active;
        const route = ride?.mode === 'navigation' && ride.route ? carPlayRoute(ride.route) : null;
        await native.syncRide(JSON.stringify({ route, paused: ride?.session.activeSince === null, recording: ride?.mode === 'recording' }), handled);
        const payload = JSON.stringify({ routes: carPlayLibrary(latest.tours, latest.activeRoute), voice, color: routeColors[latest.settings.routeColor].value, mapStyleJSON, appearance: colors, motorcycle: motorcycleTypeOrDefault(latest.settings.motorcycleType), routingProfile: latest.settings.routingProfile, avoidMotorways: latest.settings.avoidMotorways });
        if (payload !== libraryJSON) { await native.setLibrary(payload); libraryJSON = payload; }
      } catch {
        // Older binaries and temporary bridge startup failures leave the phone
        // usable. Retry without logging routes or rider coordinates.
      } finally { busy = false; }
    };
    const subscription = native.addListener('stateChanged', () => { void tick(); });
    void tick();
    const timer = setInterval(() => { void tick(); }, 750);
    return () => { group.dispose(); groupSubscription(); accountSubscription(); disposed = true; inFlight?.controller.abort(); clearInterval(timer); subscription.remove(); setCarPlayConnected(false); };
  }, [app.ready]);
}
