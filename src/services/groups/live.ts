import * as SecureStore from 'expo-secure-store';
import { getBackgroundPermissionsAsync, type LocationObject } from 'expo-location';
import { accountSession } from '@/services/auth/cognito';
import { groupSessionApi } from '@/services/auth/groupSessions';
import { createGroupUploader, createHttpGroupSender, GroupUploadError } from '@/services/groupUpload';
import { registerSharingConsumer } from '@/services/locationConsumers';
import { startSharingLocationUpdates, stopSharingLocationUpdates } from '@/services/rideTracking';
import { groupCommand, readLobby, roomClient } from './lobby';
import type { GroupRoom, SharingLease, GroupCommand } from './client';
import { GroupRequestError } from './client';
import { serverTimeBounds } from '@/utils/groups/clock';
import type { ServerClockSample } from '@/utils/groups/clock';

const KEY = 'bendbound.group.sharing.v1';
const options = { keychainService: 'com.octavian.bendbound.accounts', keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY };
type SavedSharing = { accountId: string; endpoint: string; roomId: string } & ({ kind: 'active'; lease: SharingLease } | { kind: 'stop'; command: GroupCommand });
export type GroupLiveState = { room: GroupRoom | null; sharing: boolean; error: string; lastUploadAt: number | null; clock: ServerClockSample | null };
let state: GroupLiveState = { room: null, sharing: false, error: '', lastUploadAt: null, clock: null };
let active: SavedSharing & { kind: 'active' } | null = null;
let pendingStop: SavedSharing & { kind: 'stop' } | null = null;
let initialized: Promise<void> | undefined;
let revision = 0, clockAt = 0, polling = false, controlling = false;
const listeners = new Set<() => void>();
const reading = () => ({ wallTimeMs: Date.now(), monotonicTimeMs: performance.now() });
function update(value: Partial<GroupLiveState>) { state = { ...state, ...value }; for (const listener of listeners) listener(); }
export const groupLiveState = () => state;
export function subscribeGroupLive(listener: () => void) { listeners.add(listener); return () => { listeners.delete(listener); }; }
const httpSend = roomClient ? createHttpGroupSender(roomClient.baseUrl) : null;
const uploader = createGroupUploader({
  accessToken: () => accountSession.accessToken(),
  async send(lease, fix, token, signal) {
    try { if (!httpSend) throw new Error('Group sharing is unavailable.'); await httpSend(lease, fix, token, signal); }
    catch (error) {
      // A server denial is terminal for this epoch. Do not keep uploading or
      // automatically re-enable consent after removal/logout/room end.
      if (error instanceof GroupUploadError && [401, 403, 404, 409].includes(error.status)) {
        void stopGroupSharing().catch(() => {});
        update({ room: null, error: 'Sharing stopped. Open Group ride to check your session and share again.' });
      }
      throw error;
    }
  },
});
function halt(error = '') {
  ++revision; active = null; uploader.stop();
  update({ sharing: false, lastUploadAt: null, error });
  // Never await the recorder's serial queue from inside a GPS delivery.
  void stopSharingLocationUpdates().catch(() => {});
}
let calibration: Promise<void> | undefined;
function calibrate() {
  if (calibration) return calibration;
  calibration = sampleClock().finally(() => { calibration = undefined; });
  return calibration;
}
async function sampleClock() {
  const account = accountSession.state().account;
  if (!account || !groupSessionApi) throw new Error('Sign in to share your location.');
  const clock = await groupSessionApi.sampleClock(await accountSession.accessToken(), account, reading);
  if (accountSession.state().account?.id !== account.id) throw new Error('Your account changed.');
  const bounds = serverTimeBounds(clock, reading());
  if (!bounds || Math.max(Math.abs(bounds.earliest - Date.now()), Math.abs(bounds.latest - Date.now())) > 1000) throw new Error('Enable automatic date and time before sharing your location.');
  clockAt = Date.now(); update({ clock });
}
async function retryStop() {
  let saved = pendingStop;
  if (!saved || !roomClient || accountSession.state().account?.id !== saved.accountId) return;
  if (Date.now() - saved.command.createdAt > 110_000) {
    saved = { ...saved, command: groupCommand() }; pendingStop = saved;
    await SecureStore.setItemAsync(KEY, JSON.stringify(saved), options);
  }
  try { await roomClient.sharing(saved.roomId, saved.command, false); }
  catch (error) {
    if (!(error instanceof GroupRequestError) || !['UNAUTHORIZED', 'ROOM_UNAVAILABLE'].includes(error.code)) throw error;
  }
  if (pendingStop === saved) {
    await SecureStore.deleteItemAsync(KEY, options); pendingStop = null;
    update({ error: '' });
  }
}
export async function restoreGroupLive() {
  if (initialized) return initialized;
  initialized = (async () => {
    if (!roomClient) return;
    const raw = await SecureStore.getItemAsync(KEY, options);
    const saved = raw ? JSON.parse(raw) as SavedSharing : null;
    if (!accountSession.state().account && !accountSession.state().logoutPending) await accountSession.restore();
    const account = accountSession.state().account;
    if (!account || accountSession.state().logoutPending) return;
    const lobby = await readLobby();
    if (lobby?.roomId) update({ room: await roomClient.read(lobby.roomId) });
    if (!saved || saved.accountId !== account.id || saved.endpoint !== roomClient.baseUrl) return;
    if (saved.kind === 'stop') { pendingStop = saved; await retryStop(); return; }
    // A process restart interrupts sharing. Require an explicit new start rather
    // than resetting an old sequence or taking over another device's epoch.
    await SecureStore.deleteItemAsync(KEY, options);
    if (saved.kind === 'active') update({ error: 'Location sharing paused after restarting the app. Tap Share my location to resume.' });

  })().catch(() => { update({ error: 'Group connection interrupted. Open Group ride to reconnect.' }); });
  return initialized;
}
export async function refreshGroupLive() {
  await restoreGroupLive();
  if (polling || !roomClient) return;
  polling = true;
  const expected = revision;
  try {
    await retryStop();
    const account = accountSession.state().account;
    const lobby = await readLobby();
    if (!account || !lobby?.roomId) { if (active) halt(); update({ room: null }); return; }
    const room = await roomClient.read(lobby.roomId);
    if (expected !== revision || accountSession.state().account?.id !== account.id) return;
    update({ room });
    if (active && (room.state !== 'riding' || room.expiresAt <= Date.now() || !room.members.some(m => m.userId === account.id && m.sharing))) {
      halt('Group sharing has ended.'); await SecureStore.deleteItemAsync(KEY, options);
    }
    if (Date.now() - clockAt > 30_000 || !serverTimeBounds(state.clock, reading())) await calibrate();
  } catch (error) {
    if (error instanceof GroupRequestError && [401, 403, 404].includes(error.status)) { halt('Your group session has ended.'); update({ room: null }); if (!pendingStop) await SecureStore.deleteItemAsync(KEY, options); }
    else update({ error: 'Group connection interrupted. Locations may be out of date.' });
  } finally { polling = false; }
}
export async function enableGroupSharing() {
  if (controlling) return;
  controlling = true;
  try {
    await restoreGroupLive(); await retryStop();
    if (pendingStop) throw new Error('Reconnect to finish stopping your previous sharing session first.');
    const account = accountSession.state().account;
    const lobby = await readLobby();
    if (!account || !roomClient || !lobby?.roomId) throw new Error('Join a group before sharing.');
    const room = await roomClient.read(lobby.roomId);
    if (!(await getBackgroundPermissionsAsync()).granted) throw new Error('Enable Always location access before sharing.');
    if (room.state !== 'riding') throw new Error('The host needs to start the group ride first.');
    await calibrate();
    const expected = revision;
    const result = await roomClient.sharing(room.id, groupCommand(), true);
    if (!result.lease) throw new Error('Sharing could not start.');
    if (expected !== revision || accountSession.state().account?.id !== account.id) throw new Error('Your session changed.');
    const saved: SavedSharing & { kind: 'active' } = { kind: 'active', accountId: account.id, endpoint: roomClient.baseUrl, roomId: room.id, lease: result.lease };
    // Persist only consent/lease metadata, never coordinates or a fix backlog.
    try { await SecureStore.setItemAsync(KEY, JSON.stringify(saved), options); }
    catch {
      try { await roomClient.sharing(room.id, groupCommand(), false); } catch {}
      throw new Error('Sharing could not be saved on this phone. Please try again.');
    }
    if (expected !== revision || accountSession.state().account?.id !== account.id) { await SecureStore.deleteItemAsync(KEY, options); throw new Error('Your session changed.'); }
    active = saved; uploader.start(result.lease);
    update({ room: result.room, sharing: true, error: '', lastUploadAt: null });
    try { await startSharingLocationUpdates(); }
    catch (error) { await stopGroupSharing(); throw error; }
  } finally { controlling = false; }
}
export async function stopGroupSharing() {
  const saved = active ?? pendingStop;
  halt();
  if (!saved) return;
  pendingStop = { kind: 'stop', accountId: saved.accountId, endpoint: saved.endpoint, roomId: saved.roomId, command: groupCommand() };
  await SecureStore.setItemAsync(KEY, JSON.stringify(pendingStop), options);
  try { await retryStop(); }
  catch { update({ error: 'Sharing is off on this phone. Reconnect to finish stopping it for the group.' }); }
}
async function locations(samples: LocationObject[], error?: { message: string } | null) {
  await restoreGroupLive();
  const expected = revision, session = active;
  if (!session) return;
  if (error || session.lease.expiresAt <= Date.now()) { void stopGroupSharing().catch(() => {}); return; }
  try {
    if (Date.now() - clockAt > 30_000 || !serverTimeBounds(state.clock, reading())) await calibrate();
    if (expected !== revision || active !== session) return;
    const result = await uploader.upload(samples);
    if (expected === revision && result === 'sent') update({ lastUploadAt: Date.now(), error: '' });
    else if (expected === revision && result === 'failed') update({ error: 'Location sharing interrupted. Waiting for a connection.' });
  } catch { update({ error: 'Location sharing interrupted. Waiting for a fresh fix and connection.' }); }
}
registerSharingConsumer({ active: () => !!active, locations });
let knownAccountId = accountSession.state().account?.id;
accountSession.subscribe(value => {
  const changed = value.account?.id !== knownAccountId || value.logoutPending;
  if (!changed) return;
  ++revision; knownAccountId = value.account?.id;
  if (active) {
    halt();
    void SecureStore.deleteItemAsync(KEY, options).catch(() => {});
  }
  // Viewing a group also holds private peer points. Clear them on account
  // changes even when this phone was not publishing its own location.
  update({ room: null, clock: null, sharing: false, lastUploadAt: null, error: '' });
});

export async function resumeGroupLocationUpdates() {
  await restoreGroupLive();
  if (active) await startSharingLocationUpdates();
  else await stopSharingLocationUpdates();
}

export function clearGroupLiveRoom() { halt(); update({ room: null, clock: null }); }
