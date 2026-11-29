import * as FileSystem from 'expo-file-system/legacy';
import * as Device from 'expo-device';
/*
 * The legacy entry, deliberately.
 *
 * SDK 57 rewrote this module: an `Asset` is now an object of getters
 * (`getCreationTime`, `getMediaType`) rather than plain fields, and `SortBy`
 * has gone from the main export. That is a migration of its own — the backup
 * engine and the device grid both read these fields all over — and it does not
 * belong in the middle of a navigation migration. `expo-file-system` is
 * imported the same way here for the same reason.
 */
import * as MediaLibrary from 'expo-media-library/legacy';
import * as Network from 'expo-network';
import { Platform } from 'react-native';
import { libraryChanged, request } from './api';
import { ensureFreshToken, refreshToken, sessionGeneration, storedToken } from './auth';
import { cellularAllowed } from './preferences';
import { getItem, removeItem, setItem } from './storage';
import { STORAGE_KEYS } from './storageKeys';

const DONE_KEY = STORAGE_KEYS.legacyUploaded;
const DEVICE_KEY = STORAGE_KEYS.deviceId;

/**
 * The upload log lives in a file, not the keychain.
 *
 * It used to go through `SecureStore`, which is the platform keychain: iOS
 * warns above 2KB per value and neither platform intends it for bulk data. A
 * phone with ten thousand photos produces a JSON array of ten thousand UUIDs,
 * and it is not a secret in any case — it is bookkeeping about which of your
 * own photos you have already sent to your own server.
 */
const DONE_FILE = `${FileSystem.documentDirectory ?? ''}uploaded.json`;

const EXCLUSIONS_FILE = `${FileSystem.documentDirectory ?? ''}backup-exclusions.json`;
interface ExclusionScope {
  baseUrl: string;
  deviceId: string;
  accountId: string;
  ids: string[];
}
let exclusionCache: ExclusionScope[] | null = null;
let exclusionWrites: Promise<void> = Promise.resolve();

/** Decode only for cache partitioning; the server verifies authentication. */
function cacheAccountId(token: string | null): string | null {
  try {
    const payload = token?.split('.')[1];
    if (!payload) return null;
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
    let value = 0, bits = 0, decoded = '';
    for (const character of payload.replace(/=+$/, '')) {
      const digit = alphabet.indexOf(character);
      if (digit < 0) return null;
      value = (value << 6) | digit;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        decoded += String.fromCharCode(value >> bits);
        value &= (1 << bits) - 1;
      }
    }
    const { sub } = JSON.parse(decoded);
    return typeof sub === 'string' && sub.length > 0 ? sub : null;
  } catch {
    return null;
  }
}

/** Non-secret bookkeeping; serialize every read/modify/write across servers. */
async function updateExclusions(
  baseUrl: string,
  deviceId: string,
  accountId: string | null,
  update: (ids: Set<string>) => void,
): Promise<Set<string>> {
  if (!accountId) {
    const ids = new Set<string>();
    update(ids);
    return ids;
  }
  const operation = exclusionWrites.then(async () => {
    if (exclusionCache === null) {
      try {
        const saved: unknown = JSON.parse(await FileSystem.readAsStringAsync(EXCLUSIONS_FILE));
        exclusionCache = Array.isArray(saved) ? saved.filter((scope): scope is ExclusionScope =>
          scope !== null && typeof scope === 'object' && typeof scope.baseUrl === 'string'
          && typeof scope.deviceId === 'string' && typeof scope.accountId === 'string' && Array.isArray(scope.ids)
          && scope.ids.every((id: unknown) => typeof id === 'string')) : [];
      } catch {
        exclusionCache = [];
      }
    }
    const index = exclusionCache.findIndex(scope => scope.baseUrl === baseUrl && scope.deviceId === deviceId && scope.accountId === accountId);
    const previous = exclusionCache[index]?.ids ?? [];
    const ids = new Set(previous);
    update(ids);
    if (previous.length !== ids.size || previous.some(id => !ids.has(id))) {
      const next = { baseUrl, deviceId, accountId, ids: [...ids] };
      if (index >= 0) {
        if (ids.size) exclusionCache[index] = next;
        else exclusionCache.splice(index, 1);
      } else if (ids.size) exclusionCache.push(next);
      try {
        await FileSystem.writeAsStringAsync(EXCLUSIONS_FILE, JSON.stringify(exclusionCache));
      } catch {
        // Keep the in-memory answer. A cache failure must not turn a successful
        // upload or an intentional Trash skip into a failed media item.
      }
    }
    return ids;
  });
  exclusionWrites = operation.then(() => undefined, () => undefined);
  return operation;
}

async function knownExclusions(
  baseUrl: string,
  deviceId: string,
  done: Set<string>,
  signal?: AbortSignal,
  required = false,
): Promise<Set<string>> {
  const generation = sessionGeneration();
  const accountId = cacheAccountId(await storedToken());
  let serverIds: string[] = [];
  try {
    serverIds = await request<string[]>(baseUrl,
      `/assets/backup-exclusions?deviceId=${encodeURIComponent(deviceId)}`, { signal });
  } catch (cause) {
    if (required || signal?.aborted || generation !== sessionGeneration()) throw cause;
    // Library rendering can still hide known Trash while the server is offline.
  }
  if (generation !== sessionGeneration()) throw new Error('The selected session changed.');
  return updateExclusions(baseUrl, deviceId, accountId, ids => {
    serverIds.forEach(id => ids.add(id));
    done.forEach(id => ids.delete(id));
  });
}

/** Read local Trash bookkeeping without contacting the server. */
export async function cachedExcludedBackupIds(baseUrl: string): Promise<Set<string>> {
  const generation = sessionGeneration();
  const accountId = cacheAccountId(await storedToken());
  const deviceId = await currentDeviceId();
  const ids = await updateExclusions(baseUrl, deviceId, accountId, () => undefined);
  if (generation !== sessionGeneration()) throw new Error('The selected session changed.');
  return ids;
}

/** Deleted server backups stay hidden until they are explicitly backed up again. */
export async function excludedBackupIds(baseUrl: string, signal?: AbortSignal): Promise<Set<string>> {
  const generation = sessionGeneration();
  const done = await uploadedIds(baseUrl, signal);
  const deviceId = await currentDeviceId();
  if (generation !== sessionGeneration()) throw new Error('The selected session changed.');
  const ids = await abortable(knownExclusions(baseUrl, deviceId, done, signal), signal);
  if (generation !== sessionGeneration()) throw new Error('The selected session changed.');
  return ids;
}

/**
 * Which device assets have already reached the server.
 *
 * Held locally so a backup run does not have to ask the server about every
 * photo on the phone before it can start. The server still deduplicates by
 * sha1, so this list being wrong costs bandwidth, never correctness — losing it
 * re-uploads, it does not duplicate.
 */
async function loadDone(): Promise<Set<string>> {
  const parse = (raw: string) => {
    try {
      return new Set(JSON.parse(raw) as string[]);
    } catch {
      return null;
    }
  };

  try {
    const info = await FileSystem.getInfoAsync(DONE_FILE);
    if (info.exists) {
      const parsed = parse(await FileSystem.readAsStringAsync(DONE_FILE));
      if (parsed) return parsed;
    }
  } catch {
    // Unreadable file: fall through and treat it as an empty log.
  }

  // Anything written by an older build is still in the keychain. Carry it over
  // once so an upgrade does not re-send the whole camera roll, then let go of it.
  const legacy = await getItem(DONE_KEY);
  if (legacy) {
    const parsed = parse(legacy) ?? new Set<string>();
    await saveDone(parsed);
    await removeItem(DONE_KEY);
    return parsed;
  }

  return new Set();
}

async function saveDone(done: Set<string>) {
  await FileSystem.writeAsStringAsync(DONE_FILE, JSON.stringify([...done]));
}

/**
 * Which of this phone's assets are already on the server.
 *
 * The grid marks these, so "is this one safe yet" is answerable per photo
 * rather than only as a count in the header.
 */
export async function uploadedIds(baseUrl?: string, signal?: AbortSignal): Promise<Set<string>> {
  const done = await loadDone();
  if (!baseUrl) return done;
  return (await syncDone(baseUrl, done, signal)) ?? done;
}

/**
 * Reconciles the local upload log against what the server actually holds.
 *
 * The log alone is a per-install file: reinstall the app, or run a second build
 * beside the first, and it starts empty on a phone whose pictures are all
 * already backed up — so everything is offered for upload again. The server
 * knows better, and the photo ids it stores come from the OS rather than from
 * any one install, so they still line up.
 *
 * The server answer replaces the local log. A successful upload records its
 * device relation before answering the phone, so anything missing from this
 * list was deleted or belongs to a removed device and must become pending
 * again. A failure here is silent — the last local answer remains useful while
 * the server is unreachable.
 */
async function syncDone(
  baseUrl: string,
  done: Set<string>,
  signal?: AbortSignal,
): Promise<Set<string> | null> {
  try {
    const id = await currentDeviceId();
    const ids = await request<string[]>(
      baseUrl,
      `/assets/backed-up?deviceId=${encodeURIComponent(id)}`,
      { signal },
    );
    const serverDone = new Set(ids);
    const changed = serverDone.size !== done.size || [...serverDone].some((assetId) => !done.has(assetId));
    if (changed) await saveDone(serverDone);

    return serverDone;
  } catch (cause) {
    if (signal?.aborted) throw cause;
    return null;
  }
}

/** Identifies this phone to the server, so several devices stay distinguishable. */
export async function currentDeviceId(): Promise<string> {
  const existing = await getItem(DEVICE_KEY);
  if (existing) return existing;
  const fresh = `mobile-${Math.random().toString(36).slice(2, 10)}`;
  await setItem(DEVICE_KEY, fresh);
  return fresh;
}

/** Name shown for this library in Devices. */
function deviceName(): string {
  const detected = Device.deviceName?.trim();
  if (detected) return detected;
  if (Platform.OS === 'ios') return 'iPhone';
  if (Platform.OS === 'android') return 'Android device';
  return 'Mobile device';
}

/**
 * Every format the server will take, by extension.
 *
 * The uploader used to label everything `video/mp4` or `image/jpeg` whatever it
 * actually was, so a HEIC arrived claiming to be a JPEG and a MOV claiming to
 * be an MP4. The server survives that — it reads the extension first — but the
 * wrong type is then stored and sent back on download, and anything that trusts
 * the header rather than the name gets a file that is not what it says.
 */
const MIME: Record<string, string> = {
  // Images
  '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.png': 'image/png', '.gif': 'image/gif',
  '.webp': 'image/webp', '.avif': 'image/avif', '.heic': 'image/heic', '.heif': 'image/heif',
  '.tif': 'image/tiff', '.tiff': 'image/tiff', '.bmp': 'image/bmp', '.svg': 'image/svg+xml',
  '.jxl': 'image/jxl',
  // Raw
  '.dng': 'image/x-adobe-dng', '.cr2': 'image/x-canon-cr2', '.cr3': 'image/x-canon-cr3',
  '.nef': 'image/x-nikon-nef', '.arw': 'image/x-sony-arw', '.raf': 'image/x-fuji-raf',
  '.orf': 'image/x-olympus-orf', '.rw2': 'image/x-panasonic-rw2', '.pef': 'image/x-pentax-pef',
  '.srw': 'image/x-samsung-srw', '.raw': 'image/x-dcraw',
  // Video
  '.mp4': 'video/mp4', '.mov': 'video/quicktime', '.avi': 'video/x-msvideo',
  '.mkv': 'video/x-matroska', '.webm': 'video/webm', '.m4v': 'video/x-m4v',
  '.3gp': 'video/3gpp', '.mpg': 'video/mpeg', '.mpeg': 'video/mpeg',
  '.wmv': 'video/x-ms-wmv', '.flv': 'video/x-flv', '.mts': 'video/mp2t',
  '.m2ts': 'video/mp2t', '.insv': 'video/mp4',
};

/** The real type of a file, from its name. Falls back to what the kind implies. */
export function mimeOf(filename: string, kind: MediaLibrary.MediaTypeValue): string {
  const dot = filename.lastIndexOf('.');
  const extension = dot === -1 ? '' : filename.slice(dot).toLowerCase();
  return MIME[extension] ?? (kind === 'video' ? 'video/mp4' : 'image/jpeg');
}

/** Which of the two settings an asset answers to. */
function kindOf(asset: MediaLibrary.Asset): 'photos' | 'videos' {
  return asset.mediaType === MediaLibrary.MediaType.video ? 'videos' : 'photos';
}

const DEVICE_LIBRARY_PAGE = 500;

/**
 * Reads the complete device library without relying on a platform page-size
 * ceiling. A fixed `first: 10000` looked generous until a real library crossed
 * it; everything after that point was invisible to backup and to its pending
 * count. Following the cursor is the only API contract that means "all".
 */
async function allDeviceAssets(signal?: AbortSignal): Promise<MediaLibrary.Asset[]> {
  const assets: MediaLibrary.Asset[] = [];
  const cursors = new Set<string>();
  let after: string | undefined;

  while (true) {
    const page = await abortable(
      MediaLibrary.getAssetsAsync({
        first: DEVICE_LIBRARY_PAGE,
        after,
        mediaType: ['photo', 'video'],
        sortBy: [MediaLibrary.SortBy.creationTime],
      }),
      signal,
    );
    assets.push(...page.assets);

    if (!page.hasNextPage) return assets;
    if (!page.endCursor || cursors.has(page.endCursor)) {
      throw new Error('The phone stopped while reading the complete photo library.');
    }
    cursors.add(page.endCursor);
    after = page.endCursor;
  }
}

/**
 * What the connection underfoot is allowed to send.
 *
 * Only `CELLULAR` counts as metered. Wi-Fi, ethernet and a VPN riding on top of
 * one are not, and neither is a type the platform cannot name — treating
 * `UNKNOWN` as mobile data would stop backups on connections that cost nothing,
 * which is a worse failure than the one this is guarding against.
 *
 * Offline holds everything: there is no point starting a run that cannot reach
 * the server, and the count tells the screen why nothing moved.
 */
async function allowedNow(): Promise<(kind: 'photos' | 'videos') => boolean> {
  let state: Network.NetworkState | null = null;
  try {
    state = await Network.getNetworkStateAsync();
  } catch {
    // No answer from the platform. Assume the connection is free rather than
    // silently refusing to back anything up.
    return () => true;
  }

  if (state.isConnected === false) return () => false;
  if (state.type !== Network.NetworkStateType.CELLULAR) return () => true;

  const cellular = cellularAllowed();
  return (kind) => cellular[kind];
}

/** One item's outcome, as far as the run has got. */
export interface Attempt {
  id: string;
  filename: string;
  /** Why it failed. Absent while waiting, sending, or once it has landed. */
  reason?: string;
}

export interface Progress {
  done: number;
  total: number;
  failed: number;
  /**
   * Held back because this connection is not allowed to carry them.
   *
   * Counted rather than queued: they are not waiting their turn, they are
   * waiting for a different network, and a progress bar that includes them
   * would never finish. The screen says so instead.
   */
  held: number;
  /**
   * The queue, in the order it will be sent, and where the run has reached.
   *
   * A count alone answers "how much is left" and nothing else — not which
   * photo is going up, not which ones did not make it, not why. This is what
   * the progress screen reads.
   */
  queue: Attempt[];
  /** Index into `queue` of the item being sent right now, or -1 between items. */
  at: number;
  /** Ids that have landed on the server during this run. */
  sent: string[];
  /** The ones that did not, each with the reason it gave. */
  failures: Attempt[];
}

/**
 * Uploads everything the phone has that this device has not sent before.
 *
 * Sequential rather than parallel: a phone on home Wi-Fi uploading full-size
 * video will saturate the link either way, and one at a time keeps the progress
 * count honest and the failure of one item from taking others with it.
 */
/**
 * Whether a run is already in flight, anywhere in the app.
 *
 * There are three things that can start one now — the button, the app coming to
 * the front, and the system waking the background task — and two of them can
 * fire within a second of each other when a phone is unlocked. Two runs would
 * read the same pending list and send everything twice; the server would refuse
 * the duplicates, but the phone would still have uploaded them.
 *
 * Module-level rather than React state because the background task runs with no
 * component mounted at all.
 */
let inFlight = false;
let activeUpload: FileSystem.UploadTask | null = null;
let activeRun: AbortController | null = null;
let activeRunFinished: Promise<void> | null = null;

class BackupCancelled extends Error {
  constructor() {
    super('Backup stopped');
    this.name = 'BackupCancelled';
  }
}

/** Lets APIs without native cancellation stop holding the backup UI open. */
function abortable<T>(operation: Promise<T>, signal?: AbortSignal): Promise<T> {
  if (!signal) return operation;
  if (signal.aborted) return Promise.reject(new BackupCancelled());

  return new Promise<T>((resolve, reject) => {
    const cancel = () => reject(new BackupCancelled());
    signal.addEventListener('abort', cancel, { once: true });
    operation.then(resolve, reject).finally(() => signal.removeEventListener('abort', cancel));
  });
}

/** Whether something is uploading right now. */
export const backupInFlight = () => inFlight;

/**
 * Stops the file that is being streamed right now.
 *
 * The loop's `shouldStop` callback prevents the next item from starting, but a
 * large video can spend minutes inside the native uploader. Cancelling that
 * task is what makes the visible Stop button mean "stop now" rather than
 * "stop after this file eventually finishes".
 */
export async function cancelBackup(): Promise<void> {
  activeRun?.abort();
  const upload = activeUpload;
  if (upload) {
    try {
      await upload.cancelAsync();
    } catch {
      // The task may have completed between the tap and the native cancellation.
      // The stop flag still prevents the next item from starting.
    }
  }

  // Device removal must not race the stream it is removing. Without waiting,
  // the in-flight upload can register this installation again immediately
  // after DELETE /devices/:id completed, leaving a one-item device behind.
  await activeRunFinished;
}

export async function runBackup(
  baseUrl: string,
  onProgress: (p: Progress) => void,
  shouldStop: () => boolean,
  /**
   * Restricts the run to these device asset ids. Omitted, everything this phone
   * has not sent goes. Anything already uploaded is skipped either way, so
   * picking a photo that is already safe costs nothing.
   */
  only?: string[],
): Promise<Progress> {
  if (inFlight) throw new Error('A backup is already running.');
  inFlight = true;
  const controller = new AbortController();
  activeRun = controller;
  const operation = send(
      baseUrl,
      onProgress,
      () => shouldStop() || controller.signal.aborted,
      only,
      controller.signal,
    );
  activeRunFinished = operation.then(
    () => undefined,
    () => undefined,
  );
  try {
    return await operation;
  } finally {
    if (activeRun === controller) activeRun = null;
    if (activeRunFinished) activeRunFinished = null;
    inFlight = false;
  }
}

async function send(
  baseUrl: string,
  onProgress: (p: Progress) => void,
  shouldStop: () => boolean,
  only?: string[],
  signal?: AbortSignal,
): Promise<Progress> {
  let token = await storedToken();
  if (!token) throw new Error('Not signed in.');

  const id = await currentDeviceId();
  // Reconciled first, so a run started on a fresh install does not re-send the
  // whole camera roll before it works out that the server already has it.
  const done = await uploadedIds(baseUrl, signal);

  const assets = await allDeviceAssets(signal);

  const wanted = only ? new Set(only) : null;
  // Deleted items are not backed up, but must not return automatically.
  const excluded = wanted ? new Set<string>() : await abortable(
    knownExclusions(baseUrl, id, done, signal, true), signal,
  );
  const unsent = assets.filter(
    (asset) => !done.has(asset.id) && !excluded.has(asset.id) && (wanted === null || wanted.has(asset.id)),
  );

  /*
   * What this connection is allowed to carry.
   *
   * Read once, at the start. A run that re-checked between every item would
   * stop halfway through a video the moment a phone left the house, and the
   * partial upload would be wasted either way — the next run picks the rest up.
   */
  const allowed = await abortable(allowedNow(), signal);
  const pending = unsent.filter((asset) => allowed(kindOf(asset)));

  const progress: Progress = {
    done: 0,
    total: pending.length,
    failed: 0,
    held: unsent.length - pending.length,
    queue: pending.map((asset) => ({ id: asset.id, filename: asset.filename })),
    at: -1,
    sent: [],
    failures: [],
  };
  onProgress({ ...progress });

  for (const asset of pending) {
    if (shouldStop()) break;

    // Published before the upload starts, so the screen can say which photo is
    // in flight rather than only how many have been.
    progress.at = progress.queue.findIndex(item => item.id === asset.id);
    onProgress({ ...progress });

    try {
      // On iOS `asset.uri` is a ph:// reference into the Photos database.
      // Networking cannot read those — handing one to fetch throws "No
      // suitable URL request handler found for ph://" and takes down the
      // screen. Only a real file:// path from getAssetInfoAsync will do.
      //
      // shouldDownloadFromNetwork pulls the original back for photos that
      // iCloud has offloaded; without it those resolve to nothing on a phone
      // using Optimise Storage, which is most of them.
      const info = await abortable(
        MediaLibrary.getAssetInfoAsync(asset, {
          shouldDownloadFromNetwork: true,
        }),
        signal,
      );
      const uri = info.localUri;
      if (!uri || uri.startsWith('ph://')) {
        throw new Error(`No local file for ${asset.filename}`);
      }

      // Authentication is checked before the native HTTP stack streams the
      // body. Refresh first so a multi-gigabyte video never gets rejected
      // after spending minutes crossing the network.
      token = await abortable(ensureFreshToken(baseUrl), signal);

      /**
       * Streamed from disk rather than assembled in memory.
       *
       * `fetch` with a `FormData` holding a file URI reads the whole file into
       * the JS heap before sending a byte of it. One 400MB video is enough to
       * kill the app outright, which is what a backup of eighty items was doing
       * partway through — and doing again on the next attempt, because it
       * stopped at the same file every time.
       *
       * `uploadAsync` hands the path to the platform's own HTTP stack, which
       * reads it off disk as it goes. Memory then does not depend on how big
       * the video is.
       */
      const upload = async (accessToken: string) => {
        const task = FileSystem.createUploadTask(`${baseUrl}/api/assets/upload`, uri, {
          httpMethod: 'POST',
          uploadType: FileSystem.FileSystemUploadType.MULTIPART,
          fieldName: 'assetData',
          mimeType: mimeOf(asset.filename, asset.mediaType),
          headers: { Authorization: `Bearer ${accessToken}`, 'x-imadeo-client': 'native' },
          parameters: {
            deviceAssetId: asset.id,
            restoreDeletedBackup: wanted ? 'true' : 'false',
            deviceId: id,
            deviceName: deviceName(),
            devicePlatform: Platform.OS,
            fileCreatedAt: new Date(asset.creationTime).toISOString(),
            fileModifiedAt: new Date(asset.modificationTime).toISOString(),
          },
        });
        activeUpload = task;
        try {
          const response = await task.uploadAsync();
          if (!response) throw new Error('Backup stopped');
          return response;
        } finally {
          if (activeUpload === task) activeUpload = null;
        }
      };

      let response = await upload(token);
      if (response.status === 401) {
        if (shouldStop()) break;
        token = await abortable(refreshToken(baseUrl), signal);
        response = await upload(token);
      }

      if (response.status < 200 || response.status >= 300) {
        let excludedByServer = false;
        try { excludedByServer = response.status === 409 && JSON.parse(response.body).code === 'BACKUP_EXCLUDED'; } catch { /* normal error below */ }
        if (excludedByServer) {
          await updateExclusions(baseUrl, id, cacheAccountId(token), ids => ids.add(asset.id));
          // This was discovered by checksum after preflight. Remove it from
          // the visible queue without calling it a Wi-Fi hold or a failure.
          progress.queue = progress.queue.filter(item => item.id !== asset.id);
          progress.total = progress.queue.length;
          progress.at = -1;
          onProgress({ ...progress });
          continue;
        }
        // The status alone ends up in front of someone as the reason a photo
        // is missing, and "413" is not a reason. The server's own message is
        // used when it sends one — `uploadAsync` hands back the body as text,
        // not as something with `.json()` on it.
        let said: string | undefined;
        try {
          const body = JSON.parse(response.body) as { message?: string | string[] };
          said = Array.isArray(body.message) ? body.message[0] : body.message;
        } catch {
          // Not JSON — a proxy's HTML error page, most likely.
        }
        throw new Error(
          said ??
            (response.status === 413
              ? 'Too large for this server'
              : response.status === 401
                ? 'Signed out — sign in again'
                : `Server answered ${response.status}`),
        );
      }

      done.add(asset.id);
      progress.done += 1;
      progress.sent.push(asset.id);
      /**
       * Recorded after every single upload, not every tenth.
       *
       * Batching assumed the run ends by returning. It does not have to — the
       * app can be killed by the system mid-backup, and everything since the
       * last multiple of ten is then sent again on the next attempt. A local
       * file write costs nothing next to having just uploaded a video.
       */
      await saveDone(done);
      // Explicit restores must become visible again, even if this server still
      // has a stale exclusion row. Reported backed-up ids also clear the cache.
      if (wanted) await updateExclusions(baseUrl, id, cacheAccountId(token), ids => ids.delete(asset.id));
    } catch (e) {
      // Cancellation is a user choice, not a failed media item. Leave this and
      // everything after it pending so the next run resumes cleanly.
      if (shouldStop()) break;
      progress.failed += 1;
      /**
       * Kept, rather than only counted.
       *
       * "3 could not be sent" is not something anyone can act on. A name and
       * the reason is: a video too large for the server's limit and a photo
       * iCloud never handed over are different problems with different fixes.
       */
      progress.failures.push({
        id: asset.id,
        filename: asset.filename,
        reason: e instanceof Error ? e.message : 'Upload failed',
      });
    }

    onProgress({ ...progress });
  }

  progress.at = -1;
  await saveDone(done);

  // Only when something actually landed. A run that found nothing to send left
  // the library exactly as it was, and waking every screen to refetch the same
  // answer is the sort of thing that makes a photo app feel busy for nothing.
  if (progress.sent.length > 0) libraryChanged();

  onProgress({ ...progress });
  return progress;
}

/** How many device items have not been sent from this phone yet. */
export async function pendingCount(baseUrl?: string): Promise<number> {
  const done = await uploadedIds(baseUrl);
  const excluded = baseUrl
    ? await knownExclusions(baseUrl, await currentDeviceId(), done)
    : new Set<string>();
  const assets = await allDeviceAssets();
  return assets.filter((asset) => !done.has(asset.id) && !excluded.has(asset.id)).length;
}
