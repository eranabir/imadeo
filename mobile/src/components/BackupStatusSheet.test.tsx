import React from 'react';
import { act, create, type ReactTestRenderer } from 'react-test-renderer';
import { afterEach, expect, it, vi } from 'vitest';
vi.mock('react-native', () => ({ Platform: { OS: 'ios' }, ActivityIndicator: 'Spinner', Text: 'Text', View: 'View' }));
vi.mock('./ui', () => ({ Sheet: 'Sheet', Button: 'Button' }));
import { BackupStatusSheet } from './BackupStatusSheet';
(globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
let tree: ReactTestRenderer;
afterEach(async () => { await act(async () => tree?.unmount()); });
it('acknowledges preparing and then shows a network-policy hold in the photo viewer', async () => {
  const props = { open: true, running: true, progress: null, error: null, onClose: vi.fn(), onStop: vi.fn() };
  await act(async () => { tree = create(<BackupStatusSheet {...props} />); });
  expect(JSON.stringify(tree.toJSON())).toContain('Preparing backup');
  tree.root.findByType('Button' as any).props.onPress(); expect(props.onStop).toHaveBeenCalledOnce();
  await act(async () => { tree.update(<BackupStatusSheet {...props} running={false} progress={{ done: 0, total: 0, held: 1, failed: 0, at: -1, queue: [], failures: [], sent: [] }} />); });
  expect(JSON.stringify(tree.toJSON())).toContain('Wi-Fi');
  expect(tree.root.findAllByType('Spinner' as any)).toHaveLength(0);
});
it('shows preflight errors without requiring the viewer to close', async () => {
  await act(async () => { tree = create(<BackupStatusSheet open running={false} progress={null} error="Could not reach your server" onClose={() => {}} onStop={() => {}} />); });
  expect(JSON.stringify(tree.toJSON())).toContain('Could not reach your server');
});
