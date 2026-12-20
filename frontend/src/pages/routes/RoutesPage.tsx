/**
 * Routes & Bus Stops Management Page.
 */

import { RouteReviewQueue } from './RouteReviewQueue';
import { useState } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import {
  Route as RouteIcon, MapPin, Plus, Trash2, Clock, Navigation, X,
  ArrowUp, ArrowDown, ChevronDown, ChevronUp,
} from 'lucide-react';
import toast from 'react-hot-toast';
import api from '@/lib/api';
import { useAuthStore } from '@/stores/authStore';
import type { Route as RouteType, BusStop, PaginatedResponse, RouteStop } from '@/types';
import { NASHIK_DEFAULT_CENTER } from '@/lib/nashikLandmarks';
import { type ManualStopDraft, NashikMapStopPicker } from '@/components/routes/NashikMapStopPicker';

export function RoutesPage() {
  const { user } = useAuthStore();
  const queryClient = useQueryClient();

  const [activeTab, setActiveTab] = useState<'routes' | 'stops'>('routes');
  const [showCreateRoute, setShowCreateRoute] = useState(false);
  const [showCreateStop, setShowCreateStop] = useState(false);

  const { data: routesData, isLoading: loadingRoutes } = useQuery<PaginatedResponse<RouteType>>({
    queryKey: ['routes'],
    queryFn: async () => {
      const res = await api.get('/routes');
      return res.data;
    },
  });

  const { data: stopsData, isLoading: loadingStops } = useQuery<BusStop[]>({
    queryKey: ['stops-all'],
    queryFn: async () => {
      const res = await api.get('/routes/stops/all');
      return res.data;
    },
  });

  const createRoute = useMutation({
    mutationFn: (formData: any) => {
      if (Array.isArray(formData?.stops) && formData.stops.length > 0) {
        return api.post('/routes/with-stops', { ...formData, school_id: user?.school_id });
      }
      return api.post('/routes', { ...formData, school_id: user?.school_id });
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['routes'] });
      queryClient.invalidateQueries({ queryKey: ['stops-all'] });
      setShowCreateRoute(false);
      toast.success('Route created successfully');
    },
    onError: (err: any) => toast.error(err.response?.data?.detail || 'Failed to create route'),
  });

  const createStop = useMutation({
    mutationFn: (formData: any) =>
      api.post('/routes/stops', { ...formData, school_id: user?.school_id }),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['stops-all'] });
      setShowCreateStop(false);
      toast.success('Bus stop added');
    },
    onError: (err: any) => toast.error(err.response?.data?.detail || 'Failed to add stop'),
  });

  const deleteRoute = useMutation({
    mutationFn: (id: string) => api.delete(`/routes/${id}`),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['routes'] });
      toast.success('Route deleted successfully');
    },
    onError: (err: any) => toast.error(err.response?.data?.detail || 'Failed to delete route'),
  });

  const routes = routesData?.items ?? [];
  const stops = stopsData ?? [];

  return (
    <div className="p-6 space-y-6">
      <div className="flex items-start justify-between">
        <div>
          <h1 className="text-2xl font-bold text-gray-900 dark:text-white">Routes & Bus Stops</h1>
          <p className="text-sm text-gray-500 dark:text-gray-400 mt-1">
            Design school transportation routes and configure bus pickup/drop stops
          </p>
        </div>
        <div className="flex items-center gap-2">
          {activeTab === 'routes' ? (
            <button
              onClick={() => setShowCreateRoute(true)}
              className="flex items-center gap-2 px-4 py-2.5 bg-brand-500 hover:bg-brand-600 text-white rounded-xl text-sm font-medium shadow-sm transition-colors"
            >
              <Plus className="w-4 h-4" />
              Add Route
            </button>
          ) : (
            <button
              onClick={() => setShowCreateStop(true)}
              className="flex items-center gap-2 px-4 py-2.5 bg-brand-500 hover:bg-brand-600 text-white rounded-xl text-sm font-medium shadow-sm transition-colors"
            >
              <Plus className="w-4 h-4" />
              Add Bus Stop
            </button>
          )}
        </div>
      </div>

      <RouteReviewQueue />

      {/* Tabs */}
      <div className="flex border-b border-gray-200 dark:border-gray-700">
        <button
          onClick={() => setActiveTab('routes')}
          className={`flex items-center gap-2 px-5 py-3 border-b-2 font-medium text-sm transition-all ${
            activeTab === 'routes'
              ? 'border-brand-500 text-brand-600 dark:text-brand-400'
              : 'border-transparent text-gray-500 hover:text-gray-700 dark:hover:text-gray-300'
          }`}
        >
          <RouteIcon className="w-4 h-4" />
          Routes ({routes.length})
        </button>
        <button
          onClick={() => setActiveTab('stops')}
          className={`flex items-center gap-2 px-5 py-3 border-b-2 font-medium text-sm transition-all ${
            activeTab === 'stops'
              ? 'border-brand-500 text-brand-600 dark:text-brand-400'
              : 'border-transparent text-gray-500 hover:text-gray-700 dark:hover:text-gray-300'
          }`}
        >
          <MapPin className="w-4 h-4" />
          Bus Stops ({stops.length})
        </button>
      </div>

      {activeTab === 'routes' ? (
        loadingRoutes ? (
          <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
            {Array.from({ length: 4 }).map((_, i) => (
              <div key={i} className="h-36 bg-gray-100 dark:bg-gray-800 rounded-2xl animate-pulse" />
            ))}
          </div>
        ) : routes.length === 0 ? (
          <div className="text-center py-16 bg-white dark:bg-gray-800 rounded-2xl border border-gray-100 dark:border-gray-700">
            <RouteIcon className="w-12 h-12 text-gray-300 mx-auto mb-3" />
            <p className="text-gray-500 dark:text-gray-400 font-medium">No routes configured</p>
          </div>
        ) : (
          <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
            {routes.map((route) => (
              <AdminRouteCard
                key={route.id}
                route={route}
                onDelete={() => deleteRoute.mutate(route.id)}
              />
            ))}
          </div>
        )
      ) : (
        loadingStops ? (
          <div className="space-y-3">
            {Array.from({ length: 4 }).map((_, i) => (
              <div key={i} className="h-14 bg-gray-100 dark:bg-gray-800 rounded-xl animate-pulse" />
            ))}
          </div>
        ) : stops.length === 0 ? (
          <div className="text-center py-16 bg-white dark:bg-gray-800 rounded-2xl border border-gray-100 dark:border-gray-700">
            <MapPin className="w-12 h-12 text-gray-300 mx-auto mb-3" />
            <p className="text-gray-500 dark:text-gray-400 font-medium">No bus stops added</p>
          </div>
        ) : (
          <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-4">
            {stops.map((stop) => (
              <div
                key={stop.id}
                className="bg-white dark:bg-gray-800 rounded-2xl border border-gray-100 dark:border-gray-700 p-4 space-y-2"
              >
                <div className="flex items-center gap-3">
                  <div className="w-8 h-8 rounded-full bg-emerald-50 dark:bg-emerald-900/30 flex items-center justify-center text-emerald-600 dark:text-emerald-400">
                    <MapPin className="w-4 h-4" />
                  </div>
                  <div>
                    <h4 className="font-semibold text-sm text-gray-900 dark:text-white">{stop.name}</h4>
                    <p className="text-xs text-gray-400">
                      {stop.latitude.toFixed(4)}, {stop.longitude.toFixed(4)}
                    </p>
                  </div>
                </div>
              </div>
            ))}
          </div>
        )
      )}

      {showCreateRoute && (
        <CreateRouteModal
          savedStops={stops}
          isSubmitting={createRoute.isPending}
          onClose={() => setShowCreateRoute(false)}
          onSubmit={(data) => createRoute.mutate(data)}
        />
      )}

      {showCreateStop && (
        <CreateStopModal
          onClose={() => setShowCreateStop(false)}
          onSubmit={(data) => createStop.mutate(data)}
        />
      )}
    </div>
  );
}

function AdminRouteCard({ route, onDelete }: { route: RouteType; onDelete: () => void }) {
  const [expanded, setExpanded] = useState(false);
  const { data: routeStops = [], isLoading } = useQuery<RouteStop[]>({
    queryKey: ['route-stops', route.id],
    enabled: expanded,
    queryFn: async () => (await api.get(`/routes/${route.id}/stops`)).data,
  });

  return (
    <div className="bg-white dark:bg-gray-800 rounded-2xl border border-gray-100 dark:border-gray-700 p-5 space-y-3">
      <div className="flex items-start justify-between">
        <div className="flex items-center gap-3">
          <div className="w-10 h-10 rounded-xl bg-indigo-50 dark:bg-indigo-900/30 flex items-center justify-center text-indigo-600 dark:text-indigo-400">
            <RouteIcon className="w-5 h-5" />
          </div>
          <div>
            <h3 className="font-bold text-gray-900 dark:text-white">{route.name}</h3>
            <p className="text-xs text-gray-400">{route.description || 'No description'}</p>
          </div>
        </div>
        <button
          onClick={onDelete}
          className="p-1.5 rounded-lg text-gray-400 hover:text-red-600"
        >
          <Trash2 className="w-4 h-4" />
        </button>
      </div>
      <div className="flex items-center justify-between text-xs text-gray-500 border-t border-gray-50 dark:border-gray-700/50 pt-3">
        <div className="flex items-center gap-4">
          <div className="flex items-center gap-1">
            <Clock className="w-3.5 h-3.5 text-gray-400" />
            <span>Est. {route.estimated_duration_mins || 45} mins</span>
          </div>
          <div className="flex items-center gap-1">
            <Navigation className="w-3.5 h-3.5 text-gray-400" />
            <span>{route.estimated_distance_km || 12.5} km</span>
          </div>
        </div>
        <button
          type="button"
          onClick={() => setExpanded((v) => !v)}
          className="inline-flex items-center gap-1 text-brand-600 dark:text-brand-400 font-semibold"
        >
          <MapPin className="w-3.5 h-3.5" />
          {expanded ? 'Hide Stops' : 'View Stops'}
          {expanded ? <ChevronUp className="w-3.5 h-3.5" /> : <ChevronDown className="w-3.5 h-3.5" />}
        </button>
      </div>
      {expanded && (
        <div className="pt-2 border-t border-gray-100 dark:border-gray-700/50 text-xs space-y-1">
          {isLoading ? (
            <p className="text-gray-400">Loading route stops...</p>
          ) : routeStops.length === 0 ? (
            <p className="text-gray-400">No stops linked to this route yet.</p>
          ) : (
            <ol className="space-y-1">
              {routeStops.map((rs) => (
                <li key={rs.id} className="flex items-center justify-between text-gray-700 dark:text-gray-200">
                  <span>
                    <span className="font-bold text-amber-600 mr-1.5">{rs.sequence_order}.</span>
                    {rs.stop?.name || 'Stop'}
                  </span>
                  {rs.stop && (
                    <span className="font-mono text-[11px] text-gray-400">
                      {rs.stop.latitude.toFixed(4)}, {rs.stop.longitude.toFixed(4)}
                    </span>
                  )}
                </li>
              ))}
            </ol>
          )}
        </div>
      )}
    </div>
  );
}

function CreateRouteModal({
  savedStops,
  isSubmitting,
  onClose,
  onSubmit,
}: {
  savedStops: BusStop[];
  isSubmitting: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
}) {
  const [name, setName] = useState('');
  const [description, setDescription] = useState('');
  const [duration, setDuration] = useState('45');
  const [distance, setDistance] = useState('12.5');
  const [pinLat, setPinLat] = useState(NASHIK_DEFAULT_CENTER.latitude);
  const [pinLng, setPinLng] = useState(NASHIK_DEFAULT_CENTER.longitude);
  const [stopDraftName, setStopDraftName] = useState('');
  const [manualStops, setManualStops] = useState<ManualStopDraft[]>([]);

  const handleAddManualPin = () => {
    const clean = stopDraftName.trim();
    if (!clean) {
      toast.error('Search a Nashik landmark or enter a stop name before adding.');
      return;
    }
    setManualStops((prev) => [
      ...prev,
      {
        id: `${Date.now()}-${prev.length}`,
        name: clean,
        latitude: pinLat,
        longitude: pinLng,
      },
    ]);
    setStopDraftName('');
  };

  const handlePickSavedStop = (stopId: string) => {
    const found = savedStops.find((s) => s.id === stopId);
    if (!found) return;
    setManualStops((prev) => [
      ...prev,
      {
        id: `${Date.now()}-${prev.length}`,
        name: found.name,
        latitude: found.latitude,
        longitude: found.longitude,
      },
    ]);
    setPinLat(found.latitude);
    setPinLng(found.longitude);
  };

  const moveStop = (index: number, delta: number) => {
    const target = index + delta;
    if (target < 0 || target >= manualStops.length) return;
    const next = [...manualStops];
    const tmp = next[index];
    next[index] = next[target];
    next[target] = tmp;
    setManualStops(next);
  };

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/50 backdrop-blur-sm">
      <div className="w-full max-w-2xl max-h-[90vh] overflow-y-auto bg-white dark:bg-gray-900 rounded-2xl p-6 space-y-4 border border-gray-100 dark:border-gray-800 shadow-2xl">
        <div className="flex items-center justify-between border-b border-gray-100 dark:border-gray-800 pb-3">
          <div>
            <h3 className="font-bold text-gray-900 dark:text-white">Create New Route (Manual Map Stops)</h3>
            <p className="text-xs text-gray-500 mt-0.5">Search Nashik landmarks or tap the map to configure ordered stops</p>
          </div>
          <button onClick={onClose} className="p-1 rounded-lg text-gray-400 hover:bg-gray-100 dark:hover:bg-gray-800">
            <X className="w-5 h-5" />
          </button>
        </div>

        <div className="space-y-4">
          <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
            <div>
              <label className="block text-xs font-semibold text-gray-600 dark:text-gray-300 mb-1">Route Name *</label>
              <input
                value={name}
                onChange={(e) => setName(e.target.value)}
                placeholder="e.g. Bardan Phata Corridor"
                className="w-full px-3 py-2 rounded-xl border border-gray-200 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-sm"
              />
            </div>
            <div>
              <label className="block text-xs font-semibold text-gray-600 dark:text-gray-300 mb-1">Description</label>
              <input
                value={description}
                onChange={(e) => setDescription(e.target.value)}
                placeholder="Home to Sapkal Knowledge Hub"
                className="w-full px-3 py-2 rounded-xl border border-gray-200 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-sm"
              />
            </div>
          </div>

          <div className="grid grid-cols-2 gap-3">
            <div>
              <label className="block text-xs font-semibold text-gray-600 dark:text-gray-300 mb-1">Est. Duration (mins)</label>
              <input
                value={duration}
                onChange={(e) => setDuration(e.target.value)}
                type="number"
                className="w-full px-3 py-2 rounded-xl border border-gray-200 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-sm"
              />
            </div>
            <div>
              <label className="block text-xs font-semibold text-gray-600 dark:text-gray-300 mb-1">Est. Distance (km)</label>
              <input
                value={distance}
                onChange={(e) => setDistance(e.target.value)}
                type="number"
                step="0.1"
                className="w-full px-3 py-2 rounded-xl border border-gray-200 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-sm"
              />
            </div>
          </div>

          <div className="rounded-xl border border-gray-200 dark:border-gray-700 p-3 space-y-3 bg-gray-50/50 dark:bg-gray-800/30">
            <div className="flex items-center justify-between gap-2">
              <span className="text-xs font-bold text-gray-800 dark:text-gray-100">
                Select Manual Bus Stops (Nashik Priority Map Search)
              </span>
              {savedStops.length > 0 && (
                <select
                  defaultValue=""
                  onChange={(e) => {
                    handlePickSavedStop(e.target.value);
                    e.target.value = '';
                  }}
                  className="px-2.5 py-1 rounded-lg border border-gray-200 dark:border-gray-700 bg-white dark:bg-gray-800 text-xs"
                >
                  <option value="">+ Add saved school stop</option>
                  {savedStops.map((s) => (
                    <option key={s.id} value={s.id}>{s.name}</option>
                  ))}
                </select>
              )}
            </div>

            <NashikMapStopPicker
              latitude={pinLat}
              longitude={pinLng}
              existingStops={manualStops}
              heightClassName="h-56"
              onSelectPoint={(pt) => {
                setPinLat(pt.latitude);
                setPinLng(pt.longitude);
                if (pt.suggestedName) {
                  setStopDraftName(pt.suggestedName);
                }
              }}
            />

            <div className="flex gap-2">
              <input
                value={stopDraftName}
                onChange={(e) => setStopDraftName(e.target.value)}
                placeholder="Manual stop name (auto-filled on landmark search or map click)"
                className="flex-1 px-3 py-2 rounded-xl border border-gray-200 dark:border-gray-700 bg-white dark:bg-gray-800 text-sm"
              />
              <button
                type="button"
                onClick={handleAddManualPin}
                className="px-4 py-2 rounded-xl bg-gray-900 dark:bg-brand-500 text-white text-xs font-bold whitespace-nowrap"
              >
                + Add Stop ({manualStops.length})
              </button>
            </div>

            {manualStops.length > 0 && (
              <div className="space-y-1.5 max-h-40 overflow-y-auto pt-1">
                {manualStops.map((s, idx) => (
                  <div
                    key={s.id}
                    className="flex items-center gap-2 bg-white dark:bg-gray-900 px-3 py-2 rounded-xl border border-gray-200 dark:border-gray-700 text-xs"
                  >
                    <span className="w-5 h-5 rounded-full bg-amber-100 text-amber-800 font-bold flex items-center justify-center shrink-0">
                      {idx + 1}
                    </span>
                    <input
                      value={s.name}
                      onChange={(e) => {
                        const val = e.target.value;
                        setManualStops((prev) =>
                          prev.map((item) => (item.id === s.id ? { ...item, name: val } : item))
                        );
                      }}
                      className="flex-1 bg-transparent font-semibold text-gray-900 dark:text-white focus:outline-none"
                    />
                    <span className="font-mono text-[11px] text-gray-400">
                      {s.latitude.toFixed(4)}, {s.longitude.toFixed(4)}
                    </span>
                    <button
                      type="button"
                      disabled={idx === 0}
                      onClick={() => moveStop(idx, -1)}
                      className="p-1 text-gray-400 hover:text-gray-700 disabled:opacity-30"
                      title="Move up"
                    >
                      <ArrowUp className="w-3.5 h-3.5" />
                    </button>
                    <button
                      type="button"
                      disabled={idx === manualStops.length - 1}
                      onClick={() => moveStop(idx, 1)}
                      className="p-1 text-gray-400 hover:text-gray-700 disabled:opacity-30"
                      title="Move down"
                    >
                      <ArrowDown className="w-3.5 h-3.5" />
                    </button>
                    <button
                      type="button"
                      onClick={() => setManualStops((prev) => prev.filter((item) => item.id !== s.id))}
                      className="p-1 text-red-400 hover:text-red-600"
                      title="Remove stop"
                    >
                      <Trash2 className="w-3.5 h-3.5" />
                    </button>
                  </div>
                ))}
              </div>
            )}
          </div>

          <div className="flex gap-3 pt-2">
            <button
              onClick={onClose}
              className="flex-1 py-2.5 rounded-xl border border-gray-200 text-sm font-medium text-gray-600 dark:text-gray-300"
            >
              Cancel
            </button>
            <button
              disabled={isSubmitting || name.trim().length < 2}
              onClick={() =>
                onSubmit({
                  name: name.trim(),
                  description,
                  estimated_duration_mins: parseFloat(duration) || 45,
                  estimated_distance_km: parseFloat(distance) || 12.5,
                  ...(manualStops.length > 0
                    ? {
                        stops: manualStops.map((s) => ({
                          name: s.name.trim(),
                          latitude: s.latitude,
                          longitude: s.longitude,
                        })),
                      }
                    : {}),
                })
              }
              className="flex-1 py-2.5 rounded-xl bg-brand-500 hover:bg-brand-600 text-white text-sm font-medium disabled:opacity-50"
            >
              {isSubmitting
                ? 'Creating...'
                : manualStops.length > 0
                  ? `Create Route (${manualStops.length} stops)`
                  : 'Create Route'}
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}

function CreateStopModal({ onClose, onSubmit }: { onClose: () => void; onSubmit: (data: any) => void }) {
  const [name, setName] = useState('');
  const [latitude, setLatitude] = useState(String(NASHIK_DEFAULT_CENTER.latitude));
  const [longitude, setLongitude] = useState(String(NASHIK_DEFAULT_CENTER.longitude));

  const parsedLat = parseFloat(latitude) || NASHIK_DEFAULT_CENTER.latitude;
  const parsedLng = parseFloat(longitude) || NASHIK_DEFAULT_CENTER.longitude;

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/50 backdrop-blur-sm">
      <div className="w-full max-w-xl max-h-[90vh] overflow-y-auto bg-white dark:bg-gray-900 rounded-2xl p-6 space-y-4 border border-gray-100 dark:border-gray-800 shadow-2xl">
        <div className="flex items-center justify-between border-b border-gray-100 dark:border-gray-800 pb-3">
          <div>
            <h3 className="font-bold text-gray-900 dark:text-white">Create Bus Stop on Map</h3>
            <p className="text-xs text-gray-500 mt-0.5">Search a Nashik landmark or click anywhere on the map</p>
          </div>
          <button onClick={onClose} className="p-1 rounded-lg text-gray-400 hover:bg-gray-100 dark:hover:bg-gray-800">
            <X className="w-5 h-5" />
          </button>
        </div>

        <NashikMapStopPicker
          latitude={parsedLat}
          longitude={parsedLng}
          heightClassName="h-60"
          onSelectPoint={(pt) => {
            setLatitude(pt.latitude.toFixed(6));
            setLongitude(pt.longitude.toFixed(6));
            if (pt.suggestedName) {
              setName(pt.suggestedName);
            }
          }}
        />

        <div className="space-y-4">
          <div>
            <label className="block text-xs font-semibold text-gray-600 dark:text-gray-300 mb-1">Stop Name *</label>
            <input
              value={name}
              onChange={(e) => setName(e.target.value)}
              placeholder="e.g. Bardan Phata, CBS Nashik, Sinnar Stand"
              className="w-full px-3 py-2 rounded-xl border border-gray-200 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-sm"
            />
          </div>

          <div className="grid grid-cols-2 gap-3">
            <div>
              <label className="block text-xs font-semibold text-gray-600 dark:text-gray-300 mb-1">Latitude</label>
              <input
                value={latitude}
                onChange={(e) => setLatitude(e.target.value)}
                type="number"
                step="0.0001"
                className="w-full px-3 py-2 rounded-xl border border-gray-200 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-sm"
              />
            </div>
            <div>
              <label className="block text-xs font-semibold text-gray-600 dark:text-gray-300 mb-1">Longitude</label>
              <input
                value={longitude}
                onChange={(e) => setLongitude(e.target.value)}
                type="number"
                step="0.0001"
                className="w-full px-3 py-2 rounded-xl border border-gray-200 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-sm"
              />
            </div>
          </div>

          <div className="flex gap-3 pt-2">
            <button
              onClick={onClose}
              className="flex-1 py-2.5 rounded-xl border border-gray-200 text-sm font-medium text-gray-600 dark:text-gray-300"
            >
              Cancel
            </button>
            <button
              disabled={name.trim().length < 2}
              onClick={() =>
                onSubmit({
                  name: name.trim(),
                  latitude: parsedLat,
                  longitude: parsedLng,
                })
              }
              className="flex-1 py-2.5 rounded-xl bg-brand-500 hover:bg-brand-600 text-white text-sm font-medium disabled:opacity-50"
            >
              Add Stop
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}
