import { create } from 'zustand';
import { persist } from 'zustand/middleware';
import toast from 'react-hot-toast';
import { submitCoordinatorRoute } from '@/lib/firebaseMobile';

interface LiveStop { id: string; lat: number; lng: number; name: string }
interface Draft {
  scope: string; submissionId: string; liveStops: LiveStop[]; name: string;
}
interface Builder extends Draft {
  isLiveBuilderOpen: boolean; isSubmitting: boolean;
  openLiveBuilder: (uid: string, busId: string) => void;
  closeLiveBuilder: () => void;
  setName: (value: string) => void;
  addLiveStop: (lat: number, lng: number, name: string) => void;
  editStop: (id: string, name: string) => void;
  removeLiveStop: (id: string) => void;
  moveStop: (i: number, delta: number) => void;
  submitLiveRoute: (uid: string, busId: string) => Promise<void>;
}
const empty: Draft = { scope: '', submissionId: '', liveStops: [], name: '' };
function newId() {
  // getRandomValues also works in the HTTP mobile development preview.
  return Array.from(crypto.getRandomValues(new Uint8Array(16)), n => n.toString(16).padStart(2, '0')).join('');
}

export const useRouteBuilderStore = create<Builder>()(persist((set, get) => ({
  ...empty, isLiveBuilderOpen: false, isSubmitting: false,
  openLiveBuilder: (uid, busId) => {
    const scope = uid + ':' + busId;
    if (get().scope !== scope) set({ ...empty, scope, submissionId: newId() });
    set({ isLiveBuilderOpen: true });
  },
  closeLiveBuilder: () => set({ isLiveBuilderOpen: false }),
  setName: name => set({ name }),
  addLiveStop: (lat, lng, name) => set(s => ({ liveStops: [...s.liveStops, { id: newId(), lat, lng, name }] })),
  removeLiveStop: id => set(s => ({ liveStops: s.liveStops.filter(stop => stop.id !== id) })),
  editStop: (id, name) => set(s => ({ liveStops: s.liveStops.map(stop => stop.id === id ? { ...stop, name } : stop) })),
  moveStop: (i, delta) => set(s => {
    const stops = [...s.liveStops];
    const j = i + delta;
    if (j < 0 || j >= stops.length) return {};
    [stops[i], stops[j]] = [stops[j], stops[i]];
    return { liveStops: stops };
  }),
  submitLiveRoute: async (uid, busId) => {
    const { scope, submissionId, liveStops, name, isSubmitting } = get();
    if (scope !== uid + ':' + busId || isSubmitting || !name.trim() || !liveStops.length) return;
    set({ isSubmitting: true });
    try {
      await submitCoordinatorRoute(uid, busId, submissionId, name.trim(),
        liveStops.map(s => ({ latitude: s.lat, longitude: s.lng, name: s.name.trim() })));
      if (get().submissionId === submissionId) set({ ...empty, isLiveBuilderOpen: false });
      toast.success('Route sent to the school admin for review.');
    } catch {
      toast.error('Could not submit. Your draft is saved on this device.');
    } finally {
      set({ isSubmitting: false });
    }
  },
}), {
  name: 'yb_coordinator_route_draft',
  partialize: ({ scope, submissionId, name, liveStops }) => ({ scope, submissionId, name, liveStops }),
}));
