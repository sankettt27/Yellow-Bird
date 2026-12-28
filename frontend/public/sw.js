// SKH Transit Service Worker — Student & Staff Web App (PWA) notifications

self.addEventListener('install', () => {
  self.skipWaiting();
});

self.addEventListener('activate', (event) => {
  event.waitUntil(self.clients.claim());
});

// Handle direct foreground/background popup messages sent by the live web app
self.addEventListener('message', (event) => {
  if (event.data && event.data.type === 'SHOW_NOTIFICATION') {
    const { title, body, tag, icon, url } = event.data;
    event.waitUntil(
      self.registration.showNotification(title || 'SKH Transit', {
        body: body || '',
        icon: icon || '/bus-icon-192.png',
        badge: '/bus-icon.png',
        tag: tag || 'skh-transit-alert',
        renotify: true,
        vibrate: [200, 100, 200],
        data: { url: url || '/rider/tracking' },
      })
    );
  }
});

// Handle background Web Push messages (when browser / PWA tab is closed)
self.addEventListener('push', (event) => {
  if (!event.data) return;
  let payload = {};
  try {
    payload = event.data.json() || {};
  } catch {
    payload = { notification: { title: 'SKH Transit', body: event.data.text() } };
  }

  const notif = payload.notification || {};
  const data = payload.data || {};
  const title = notif.title || data.title || 'SKH Transit';
  const body = notif.body || data.body || data.message || '';
  if (!title && !body) return;

  const tripId = data.trip_id || '';
  const tag = tripId ? `${tripId}_${title}` : 'skh-transit-push';

  event.waitUntil(
    self.registration.showNotification(title, {
      body,
      icon: '/bus-icon-192.png',
      badge: '/bus-icon.png',
      tag,
      renotify: true,
      vibrate: [200, 100, 200],
      data: { url: '/rider/tracking', trip_id: tripId },
    })
  );
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const targetUrl =
    (event.notification.data && event.notification.data.url) || '/rider/tracking';

  event.waitUntil(
    self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((clientList) => {
      for (const client of clientList) {
        if (client.url.includes(self.location.origin) && 'focus' in client) {
          if (typeof client.navigate === 'function') {
            void client.navigate(targetUrl);
          }
          return client.focus();
        }
      }
      return self.clients.openWindow(targetUrl);
    })
  );
});
