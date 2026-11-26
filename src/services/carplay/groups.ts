import type { GroupRoom } from '@/services/groups/client';
type Context = { connected: boolean; groupConnectionId?: string; groupRevision?: number };
type Scope = { accountId?: string; logoutPending?: boolean; room: GroupRoom | null };
// Separate from the persisted route/style library: credentials and peer points
// must never enter UserDefaults. All consent/account UI belongs to the phone.
export function createCarPlayGroupBridge(deps: {
  endpoint?: string; sessionEndpoint?: string;
  state: () => Scope; token: () => Promise<string>; refresh: () => Promise<void>;
  send: (json: string) => Promise<void>;
}) {
  let context: Context = { connected: false }, sequence = 0, epoch = 0;
  let scopeKey = '', lastPayload = '', busy = false, disposed = false, refreshedAt = -Infinity;
  function scope() {
    const value = deps.state(), room = value.room;
    if (!context.connected || !context.groupConnectionId || !deps.endpoint || !deps.sessionEndpoint
      || !value.accountId || value.logoutPending || !room || room.state !== 'riding' || room.expiresAt <= Date.now()
      || !room.members.some(member => member.userId === value.accountId)) return null;
    return { ownId: value.accountId, roomId: room.id, roomRevision: room.revision,
      endpoint: deps.endpoint, sessionEndpoint: deps.sessionEndpoint };
  }
  function publish(access: object | null) {
    if (!context.groupConnectionId) return;
    const raw = JSON.stringify(access);
    if (raw === lastPayload) return;
    lastPayload = raw;
    void deps.send(JSON.stringify({ connectionId: context.groupConnectionId, revision: ++sequence, access })).catch(() => { lastPayload = ''; });
  }
  async function update() {
    if (disposed) return;
    const current = scope(), key = JSON.stringify([context.groupConnectionId, current]);
    if (key !== scopeKey) { scopeKey = key; ++epoch; }
    if (!current) { publish(null); return; } // Clear immediately, even during refresh.
    if (busy) return;
    const expected = epoch;
    busy = true;
    try {
      if (Date.now() - refreshedAt >= 30_000) { refreshedAt = Date.now(); await deps.refresh(); }
      const latest = scope();
      if (!latest) { publish(null); return; }
      const token = await deps.token();
      if (disposed || expected !== epoch || JSON.stringify(scope()) !== JSON.stringify(latest)) return;
      publish({ ...latest, accessToken: token });
    } catch { publish(null); }
    finally {
      busy = false;
      if (!disposed && expected !== epoch) void update();
    }
  }
  return {
    update,
    context(value: Context) {
      if (value.groupConnectionId !== context.groupConnectionId) { ++epoch; lastPayload = ''; }
      context = value; sequence = Math.max(sequence, value.groupRevision ?? 0);
      void update();
    },
    dispose() { ++epoch; publish(null); disposed = true; },
  };
}
