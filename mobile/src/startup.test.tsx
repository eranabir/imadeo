import React from 'react';
import { act, create } from 'react-test-renderer';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
const state = vi.hoisted(() => ({ session: {} as any, reachability: 'checking', find: vi.fn() }));
vi.mock('react-native', () => ({ Platform: { OS: 'ios' }, StyleSheet: { create: (v: unknown) => v }, Text: 'Text', View: 'View', useColorScheme: () => 'dark' }));
vi.mock('expo-status-bar', () => ({ StatusBar: 'StatusBar' }));
vi.mock('expo-router', () => ({ DarkTheme: { colors: {} }, DefaultTheme: { colors: {} }, Stack: 'Stack', ThemeProvider: ({ children }: any) => children }));
vi.mock('react-native-safe-area-context', () => ({ SafeAreaProvider: ({ children }: any) => children }));
vi.mock('./components/NativeTabStack', async () => ({ NativeHeaderContext: (await import('react')).createContext(false) }));
vi.mock('./components/ui', () => ({ Button: 'Button' }));
vi.mock('./components/Loading', () => ({ Opening: 'Opening' }));
vi.mock('./lib/preferences', () => ({ resolvedDark: () => true, useAppearance: () => 'dark' }));
vi.mock('./screens/ConnectScreen', () => ({ ConnectScreen: 'ConnectScreen' }));
vi.mock('./screens/ServersScreen', () => ({ ServersScreen: 'ServersScreen' }));
vi.mock('./screens/SignInScreen', () => ({ SignInScreen: 'SignInScreen' }));
vi.mock('./lib/api', () => ({ beginServerCheck: vi.fn(), markServerReachable: vi.fn(), ping: vi.fn(), request: vi.fn(), useServerReachability: () => state.reachability }));
vi.mock('./lib/server', () => ({ findReachable: state.find }));
vi.mock('./selection', () => ({ SelectionProvider: ({ children }: any) => children }));
vi.mock('./session', () => ({ SessionProvider: ({ children }: any) => children, useSession: () => state.session }));
import RootLayout from '../app/_layout';
(globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
let tree: ReturnType<typeof create>;
beforeEach(() => {
  state.session = { server: { id: 'nas', url: 'https://nas' }, signedIn: true, restoring: false, biometrics: { loading: false, locked: false }, networkRevision: 0 };
  state.reachability = 'checking';
  state.find.mockImplementation(() => new Promise(() => {}));
});
afterEach(async () => { await act(async () => tree?.unmount()); });
async function render() { await act(async () => { tree = create(<RootLayout />); }); }
describe('local library startup', () => {
  it('mounts navigation before the server probe finishes', async () => {
    await render();
    expect(state.find).toHaveBeenCalled();
    expect(tree.root.findAllByType('Stack' as any)).toHaveLength(1);
    expect(tree.root.findAllByType('Opening' as any)).toHaveLength(0);
  });
  it('keeps navigation available when the server is unreachable', async () => {
    state.reachability = 'unreachable';
    await render();
    expect(tree.root.findAllByType('Stack' as any)).toHaveLength(1);
  });
  it.each(['restoring', 'locked', 'signedOut'])('preserves the %s session gate', async (gate) => {
    if (gate === 'restoring') state.session.restoring = true;
    if (gate === 'locked') state.session.biometrics.locked = true;
    if (gate === 'signedOut') state.session.signedIn = false;
    await render();
    expect(tree.root.findAllByType('Stack' as any)).toHaveLength(0);
    expect(tree.root.findAllByType((gate === 'restoring' ? 'Opening' : gate === 'signedOut' ? 'SignInScreen' : 'Button') as any).length).toBeGreaterThan(0);
  });
});
