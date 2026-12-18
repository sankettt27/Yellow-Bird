import test from 'node:test';
import assert from 'node:assert/strict';
import { observeBusTrip } from '../src/lib/parentTrip.ts';

function open() {
  const feeds = new Map();
  const states = [];
  const close = observeBusTrip('A', (collection, id, next, fail) => {
    const key = collection + '/' + id;
    feeds.set(key, { next, fail });
    return () => feeds.delete(key);
  }, state => states.push(state));
  const bus = feeds.get('live_buses/A');
  return { feeds, states, bus, close, latest: () => states.at(-1) };
}

test('distinguishes offline, empty and denied bus data', () => {
  const { bus, latest } = open();
  bus.next(undefined, true);
  assert.equal(latest().kind, 'offline');
  bus.next(undefined, false);
  assert.equal(latest().kind, 'empty');
  bus.fail();
  assert.equal(latest().kind, 'error');
});

test('shows actual start and completion from the assigned trip', () => {
  const { feeds, bus, latest } = open();
  bus.next({ bus_id: 'A', trip_id: 'one', status: 'in_progress' }, false);
  const trip = feeds.get('trips/one');
  const record = { id: 'one', bus_id: 'A', started_at: '2026-12-18T03:00:00Z', status: 'in_progress' };
  trip.next(record, false);
  assert.equal(latest().summary.startedAt, record.started_at);
  assert.equal(latest().reported, false);
  trip.next({ ...record, status: 'completed', ended_at: '2026-12-18T04:00:00Z' }, false);
  assert.equal(latest().summary.status, 'completed');
  assert.equal(latest().summary.endedAt, '2026-12-18T04:00:00Z');
});

test('never shows timestamps from another bus or a replaced trip', () => {
  const { feeds, bus, states, latest, close } = open();
  bus.next({ bus_id: 'A', trip_id: 'old', status: 'completed' }, true);
  const old = feeds.get('trips/old');
  old.next({ bus_id: 'B', status: 'completed', ended_at: '2026-10-02' }, false);
  assert.equal(latest().summary.endedAt, null);
  assert.equal(latest().cached, true);
  bus.next({ bus_id: 'A', trip_id: 'new', status: 'in_progress' }, false);
  assert.equal(feeds.has('trips/old'), false);
  old.next({ bus_id: 'A', status: 'completed' }, false);
  assert.equal(latest().summary.status, 'in_progress');
  feeds.get('trips/new').fail();
  assert.equal(latest().reported, true);
  close();
  const count = states.length;
  bus.next(undefined, false);
  assert.equal(states.length, count);
  assert.equal(feeds.size, 0);
});
