import { AppState, Platform } from 'react-native';
import { requireOptionalNativeModule } from 'expo-modules-core';
import { cachedExcludedBackupIds, uploadedIds, runBackup, cancelBackup, backupInFlight } from './backup';
import { onSessionExpired, sessionGeneration } from './auth';
import { autoplayVideos, currentAppearance } from './preferences';
import { findReachable, type ServerInfo } from './server';

interface Subscription { remove(): void }
interface NativeLibrary {
  open(options: { uploadedIDs: string[]; excludedIDs: string[]; autoplayVideos: boolean; serverName: string; appearance: string }): Promise<void>;
  progress(requestID: string, done: number, total: number): Promise<void>;
  complete(requestID: string, sent: string[], failed: number, held: number, messages: string[], error: string | null): Promise<void>;
  dismiss(): Promise<void>;
  addListener(event: 'onBackupRequested', handler: (event: { requestID: string; ids?: string[] }) => void): Subscription;
  addListener(event: 'onBackupCancelled' | 'onLibraryClosed', handler: (event: { requestID?: string }) => void): Subscription;
}
const native = () => Platform.OS === 'ios' ? requireOptionalNativeModule<NativeLibrary>('ImadeoNativeLibrary') : null;
export const nativeLibraryAvailable = () => Boolean(native());
let opening = false;

/** Only backup crosses the adapter; UIKit owns photo rendering, navigation and gestures. */
export async function openNativeLibrary(server: ServerInfo): Promise<void> {
  const module = native();
  if (!module) throw new Error('This build does not include the native Library. Install the latest TestFlight build.');
  if (opening) throw new Error('The Library is already open.');
  opening = true;
  const generation = sessionGeneration();
  const subscriptions: Subscription[] = [];
  let expired = () => {};
  let closed = false;
  let operation: { requestID: string; stopped: boolean; ownsRun: boolean } | null = null;
  const cleanup = () => {
    if (closed) return;
    closed = true; opening = false;
    if (operation) {
      operation.stopped = true;
      if (operation.ownsRun) void cancelBackup();
    }
    subscriptions.forEach(subscription => subscription.remove()); expired();
  };
  try {
    // Local bookkeeping only: opening this screen must never wait for a server.
    const [uploaded, excluded] = await Promise.all([uploadedIds(), cachedExcludedBackupIds(server.url)]);
    if (generation !== sessionGeneration()) throw new Error('The selected session changed.');
    subscriptions.push(module.addListener('onBackupRequested', event => {
      const run = { requestID: event.requestID, stopped: false, ownsRun: false };
      if (closed || operation) return;
      operation = run;
      void (async () => {
        try {
          if (generation !== sessionGeneration()) throw new Error('The selected session changed.');
          if (backupInFlight()) throw new Error('A backup is already running.');
          const address = await findReachable(server);
          if (run.stopped || closed) throw new Error('Backup stopped.');
          if (generation !== sessionGeneration()) throw new Error('The selected session changed.');
          if (!address) throw new Error('Could not reach your server. Your photos remain on this phone.');
          if (backupInFlight()) throw new Error('A backup is already running.');
          run.ownsRun = true;
          const result = await runBackup(address, progress => {
            if (!closed) void module.progress(event.requestID, progress.done, progress.total).catch(() => undefined);
          }, () => run.stopped || generation !== sessionGeneration(), event.ids);
          run.ownsRun = false;
          if (run.stopped) throw new Error('Backup stopped. Unsent photos stay on this phone.');
          if (!closed) await module.complete(event.requestID, result.sent, result.failed, result.held,
            result.failures.map(item => `${item.filename}: ${item.reason ?? 'Upload failed'}`), null);
        } catch (cause) {
          run.ownsRun = false;
          if (!closed) await module.complete(event.requestID, [], 0, 0, [], cause instanceof Error ? cause.message : 'Backup failed.').catch(() => undefined);
        } finally { if (operation === run) operation = null; }
      })();
    }));
    subscriptions.push(module.addListener('onBackupCancelled', event => {
      if (operation?.requestID !== event.requestID || !operation) return;
      operation.stopped = true;
      if (operation.ownsRun) void cancelBackup();
    }));
    subscriptions.push(module.addListener('onLibraryClosed', cleanup));
    subscriptions.push(AppState.addEventListener('change', state => {
      // A UIKit modal must never survive above the restored biometric gate.
      if (state === 'background') { void module.dismiss().catch(() => undefined); cleanup(); }
    }));
    expired = onSessionExpired(() => { void module.dismiss().catch(() => undefined); cleanup(); });
    await module.open({ uploadedIDs: [...uploaded], excludedIDs: [...excluded], autoplayVideos: autoplayVideos(),
      serverName: server.name, appearance: currentAppearance() });
  } catch (cause) { cleanup(); throw cause; }
}
