import { Platform } from 'react-native';
import { transitions } from './schedule';

const LEAD_MS = 30 * 60000;
const MAX_PENDING = 60; // iOS keeps at most 64 pending local notifications.
let lastSignature = null;

// Loaded defensively: an installed binary built before expo-notifications was added would throw on import,
// and OTA updates can't add native modules. In that case reminders are simply unavailable.
let Notifications = null;
if (Platform.OS === 'ios') {
  try {
    Notifications = require('expo-notifications');
  } catch (error) {
    console.warn('expo-notifications is not available in this build', error);
  }
}

if (Notifications) {
  Notifications.setNotificationHandler({
    handleNotification: async () => ({ shouldShowBanner: true, shouldShowList: true, shouldPlaySound: true, shouldSetBadge: false }),
  });
}

async function ensurePermission() {
  const current = await Notifications.getPermissionsAsync();
  if (current.granted) return true;
  if (!current.canAskAgain) return false;
  return (await Notifications.requestPermissionsAsync()).granted;
}

// Local-only reminders (no push, no Apple Developer account needed): "light goes off/on in 30 minutes"
// for the favorite group. Rescheduled whenever the schedule or favorite changes while the app is open.
export async function syncReminders(days, group) {
  if (!Notifications) return;
  try {
    const now = Date.now();
    const upcoming = group && days
      ? transitions(days, group).map(item => ({ ...item, remindAt: item.at - LEAD_MS })).filter(item => item.remindAt > now + 5000).slice(0, MAX_PENDING)
      : [];
    const signature = JSON.stringify([group, upcoming.map(item => [item.remindAt, item.state])]);
    if (signature === lastSignature) return;
    if (upcoming.length > 0 && !(await ensurePermission())) return;
    await Notifications.cancelAllScheduledNotificationsAsync();
    for (const item of upcoming) {
      await Notifications.scheduleNotificationAsync({
        content: {
          title: 'Нагадування про графік',
          body: `Через 30 хвилин світло ${item.state === 'off' ? 'вимкнуть' : 'увімкнуть'} (група ${group}).`,
        },
        trigger: { type: Notifications.SchedulableTriggerInputTypes.DATE, date: new Date(item.remindAt) },
      });
    }
    lastSignature = signature;
  } catch (error) {
    console.warn('Could not schedule reminders', error);
  }
}
