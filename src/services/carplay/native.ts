import { requireOptionalNativeModule } from 'expo';
import { Platform } from 'react-native';
import type { CarPlayRequest } from './search';
import type { CarPlayRoute } from './routes';

export type CarPlayState = {
  connected: boolean;
  groupConnectionId?: string;
  groupRevision?: number;
  request?: CarPlayRequest;
  revision: number;
  command: 'none' | 'start' | 'pause' | 'resume' | 'end' | 'discard' | 'voice';
  route?: CarPlayRoute;
  paused: boolean;
  voice: boolean;
};
export const carPlay = Platform.OS === 'ios' || Platform.OS === 'android' ? requireOptionalNativeModule<{
  startRecordingService?(): Promise<void>;
  stopRecordingService?(): Promise<void>;
  setLibrary(json: string): Promise<void>;
  setGroup?(json: string): Promise<void>;
  getState(): Promise<string>;
  syncRide(json: string, revision: number): Promise<void>;
  completeRequest(id: string, json: string): Promise<void>;
  reportError(message: string): Promise<void>;
  addListener(event: 'stateChanged', listener: () => void): { remove(): void };
}>(Platform.OS === 'android' ? 'BendboundAndroidAuto' : 'BendboundCarPlay') : null;

let connected = false;
const listeners = new Set<() => void>();
export function setCarPlayConnected(value: boolean) {
  if (connected === value) return;
  connected = value;
  listeners.forEach((listener) => listener());
}
export const carPlayConnection = {
  subscribe(listener: () => void) { listeners.add(listener); return () => { listeners.delete(listener); }; },
  getSnapshot: () => connected,
};
