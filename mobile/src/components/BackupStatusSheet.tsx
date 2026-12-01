import { ActivityIndicator, Text, View } from 'react-native';
import type { Progress } from '../lib/backup';
import { colors } from '../theme';
import { Button, Sheet } from './ui';

/** A viewer backup must acknowledge the tap, even before the upload queue exists. */
export function BackupStatusSheet({ open, running, progress, error, onClose, onStop }: {
  open: boolean; running: boolean; progress: Progress | null; error: string | null;
  onClose: () => void; onStop: () => void;
}) {
  const message = error ?? (progress?.failures.length ? progress.failures.map(item => `${item.filename}: ${item.reason ?? 'Upload failed'}`).join('\n')
    : running ? progress && progress.total > 0 ? `${progress.done} of ${progress.total} backed up` : 'Preparing backup…'
    : progress?.held ? `${progress.held} items are waiting for an allowed network. Connect to Wi-Fi or check your mobile-data backup settings.`
    : progress?.done ? `${progress.done} items backed up.` : 'No new items were sent.');
  return <Sheet open={open} title="Backup" onClose={onClose}>
    <View style={{ gap: 16, paddingVertical: 12 }}>
      {running && <ActivityIndicator color={colors.primary} />}
      <Text accessibilityLiveRegion="polite" style={{ color: error || progress?.failed ? colors.danger : colors.text, lineHeight: 22 }}>{message}</Text>
      {running && <Button label="Stop backup" variant="secondary" onPress={onStop} />}
    </View>
  </Sheet>;
}
