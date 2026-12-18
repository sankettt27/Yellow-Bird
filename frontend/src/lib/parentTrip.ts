/** Parent-facing fields from the bus feed and its referenced trip document. */
export interface TripSummary {
  status: 'in_progress' | 'completed';
  startedAt: string | null;
  endedAt: string | null;
}

export function readTripSummary(busId: string, tripId: string, data: Record<string, unknown>): TripSummary | null {
  if (data.bus_id !== busId || (data.id != null && data.id !== tripId)) return null;
  if (data.status !== 'in_progress' && data.status !== 'completed') return null;
  const date = (value: unknown) =>
    typeof value === 'string' && Number.isFinite(Date.parse(value)) ? value : null;
  return {
    status: data.status,
    startedAt: date(data.started_at),
    endedAt: data.status === 'completed' ? date(data.ended_at) : null,
  };
}

export type TripPanelState =
  | { kind: 'loading' | 'empty' | 'offline' | 'error' }
  | { kind: 'trip'; summary: TripSummary; reported: boolean; cached: boolean };

type Listen = (
  collection: 'live_buses' | 'trips', id: string,
  next: (data: Record<string, unknown> | undefined, cached: boolean) => void,
  failed: () => void
) => () => void;

export function observeBusTrip(busId: string, listen: Listen, setState: (state: TripPanelState) => void) {
  let closed = false;
  let stopTrip: (() => void) | undefined;
  let selectedId: string | null = null;
  let detail: TripSummary | null = null;
  let report: TripSummary | null = null;
  let busCached = false;
  let tripCached = false;
  const display = () => {
    if (closed) return;
    const summary = detail ?? report;
    setState(summary ? { kind: 'trip', summary, reported: !detail, cached: busCached || (!!detail && tripCached) } : { kind: 'error' });
  };
  const stopBus = listen('live_buses', busId, (bus, cached) => {
    if (closed) return;
    busCached = cached;
    const id = typeof bus?.trip_id === 'string' && bus.trip_id && !bus.trip_id.includes('/') ? bus.trip_id : null;
    report = bus && (!bus.bus_id || bus.bus_id === busId) && (bus.status === 'in_progress' || bus.status === 'completed')
      ? { status: bus.status, startedAt: null, endedAt: null } : null;
    const nextId = report ? id : null;
    if (nextId !== selectedId) {
      stopTrip?.();
      selectedId = nextId;
      detail = null;
      if (nextId) {
        stopTrip = listen('trips', nextId, (trip, cached) => {
          if (closed || selectedId !== nextId) return;
          tripCached = cached;
          detail = readTripSummary(busId, nextId, trip ?? {});
          display();
        }, () => {
          if (closed || selectedId !== nextId) return;
          detail = null;
          display();
        });
      }
    }
    if (!bus) setState({ kind: busCached ? 'offline' : 'empty' });
    else display();
  }, () => {
    stopTrip?.();
    selectedId = null;
    if (!closed) setState({ kind: 'error' });
  });
  return () => { closed = true; stopTrip?.(); stopBus(); };
}
