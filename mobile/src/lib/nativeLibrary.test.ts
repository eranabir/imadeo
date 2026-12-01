import { beforeEach, describe, expect, it, vi } from 'vitest';
const state = vi.hoisted(() => ({ listeners: new Map<string, (event: any) => void>(), generation: 1,
  appState: null as null | ((state: string) => void), open: vi.fn(), complete: vi.fn(), progress: vi.fn(), dismiss: vi.fn(), find: vi.fn(), run: vi.fn(), cancel: vi.fn(),
  uploaded: vi.fn(), excluded: vi.fn(), inFlight: false, expired: null as null | (() => void), available: true }));
vi.mock('react-native', () => ({ Platform: { OS: 'ios' }, AppState: { addEventListener: (_: string, callback: (state: string) => void) => { state.appState = callback; return { remove: () => { state.appState = null; } }; } } }));
vi.mock('expo-modules-core', () => ({ requireOptionalNativeModule: () => state.available ? {
  open: state.open, complete: state.complete, progress: state.progress, dismiss: state.dismiss,
  addListener: (name: string, handler: (event: any) => void) => { state.listeners.set(name, handler); return { remove: () => state.listeners.delete(name) }; },
} : null }));
vi.mock('./backup', () => ({ uploadedIds: state.uploaded, cachedExcludedBackupIds: state.excluded,
  runBackup: state.run, cancelBackup: state.cancel, backupInFlight: () => state.inFlight }));
vi.mock('./auth', () => ({ sessionGeneration: () => state.generation,
  onSessionExpired: (listener: () => void) => { state.expired = listener; return () => { state.expired = null; }; } }));
vi.mock('./preferences', () => ({ autoplayVideos: () => false, currentAppearance: () => 'dark' }));
vi.mock('./server', () => ({ findReachable: state.find }));
const server = { id: 'nas', name: 'Home', url: 'http://old-lan', externalUrl: 'https://home', ssids: [], version: '1', connectedVia: 'internal' as const };
beforeEach(() => {
  vi.resetModules(); vi.resetAllMocks(); state.listeners.clear(); state.generation = 1; state.inFlight = false; state.available = true;
  state.open.mockResolvedValue(undefined); state.complete.mockResolvedValue(undefined); state.progress.mockResolvedValue(undefined);
  state.dismiss.mockResolvedValue(undefined); state.cancel.mockResolvedValue(undefined);
  state.uploaded.mockResolvedValue(new Set(['safe'])); state.excluded.mockResolvedValue(new Set(['trashed']));
  state.find.mockResolvedValue('https://home');
  state.run.mockImplementation(async (_url, progress) => { progress({ done: 1, total: 1 }); return { sent: ['photo'], failed: 0, held: 0, failures: [] }; });
});
async function open() { const lib = await import('./nativeLibrary'); await lib.openNativeLibrary(server); return lib; }
describe('native Library backup adapter', () => {
  it('opens from local bookkeeping without waiting for any server request', async () => {
    await open();
    expect(state.uploaded).toHaveBeenCalledWith(); expect(state.find).not.toHaveBeenCalled();
    expect(state.open).toHaveBeenCalledWith({ uploadedIDs: ['safe'], excludedIDs: ['trashed'], serverName: 'Home', appearance: 'dark', autoplayVideos: false });
  });
  it('resolves the reachable address before sending the selected original and returns progress', async () => {
    await open(); state.listeners.get('onBackupRequested')!({ requestID: 'run', ids: ['photo'] });
    await vi.waitFor(() => expect(state.complete).toHaveBeenCalledWith('run', ['photo'], 0, 0, [], null));
    expect(state.run).toHaveBeenCalledWith('https://home', expect.any(Function), expect.any(Function), ['photo']);
    expect(state.progress).toHaveBeenCalledWith('run', 1, 1);
  });
  it('shows a Wi-Fi hold instead of a silent no-op', async () => {
    state.run.mockResolvedValue({ sent: [], failed: 0, held: 1, failures: [] });
    await open(); state.listeners.get('onBackupRequested')!({ requestID: 'held', ids: ['photo'] });
    await vi.waitFor(() => expect(state.complete).toHaveBeenCalledWith('held', [], 0, 1, [], null));
  });
  it('reports an unreachable server inside the native viewer', async () => {
    state.find.mockResolvedValue(null); await open(); state.listeners.get('onBackupRequested')!({ requestID: 'offline' });
    await vi.waitFor(() => expect(state.complete).toHaveBeenCalledWith('offline', [], 0, 0, [], expect.stringContaining('Could not reach')));
    expect(state.run).not.toHaveBeenCalled();
  });
  it('does not cancel a different run when the native Library closes during address discovery', async () => {
    let reachable!: (url: string) => void;
    state.find.mockImplementation(() => new Promise(resolve => { reachable = resolve; }));
    await open(); state.listeners.get('onBackupRequested')!({ requestID: 'pending' });
    state.listeners.get('onLibraryClosed')!({}); reachable('https://home');
    await vi.waitFor(() => expect(state.listeners.size).toBe(0));
    expect(state.cancel).not.toHaveBeenCalled(); expect(state.run).not.toHaveBeenCalled();
  });
  it('does not take ownership of a foreground backup started during address discovery', async () => {
    state.find.mockImplementation(async () => { state.inFlight = true; return 'https://home'; });
    await open(); state.listeners.get('onBackupRequested')!({ requestID: 'busy' });
    await vi.waitFor(() => expect(state.complete).toHaveBeenCalledWith('busy', [], 0, 0, [], 'A backup is already running.'));
    state.listeners.get('onLibraryClosed')!({});
    expect(state.run).not.toHaveBeenCalled(); expect(state.cancel).not.toHaveBeenCalled();
  });
  it('dismisses on background so the native modal cannot cover the biometric lock', async () => {
    await open();
    state.appState!('inactive'); expect(state.dismiss).not.toHaveBeenCalled();
    state.appState!('background');
    expect(state.dismiss).toHaveBeenCalledOnce(); expect(state.listeners.size).toBe(0);
    expect(state.appState).toBeNull();
  });
  it('rejects a different account selected while local caches are loading', async () => {
    state.uploaded.mockImplementation(async () => { state.generation++; return new Set(); });
    await expect(open()).rejects.toThrow('selected session changed'); expect(state.open).not.toHaveBeenCalled();
  });
});
