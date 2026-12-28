/**
 * Shared React Context matching Flutter `RiderController` (`rider_controller.dart`)
 * so Home, Tracking, Alerts, and Profile share live trips, route geometry,
 * stop timeline progression, and unread alerts without dropping subscriptions on tab switch.
 */

import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useRef,
  useState,
  type ReactNode,
} from 'react';
import toast from 'react-hot-toast';
import { Bus, CheckCircle2, Navigation } from 'lucide-react';
import { useAuthStore } from '@/stores/authStore';
import {
  buildInitialTimeline,
  ensureRiderServiceWorker,
  fetchCampusOverview,
  fetchCampusRoutes,
  fetchDirectionalGeometry,
  fetchNotificationsFromBackend,
  fetchRiderProfile,
  fetchRouteById,
  fetchSchoolActiveTripsFromBackend,
  markAllRiderNotificationsRead,
  markRiderNotificationRead,
  refreshCampusDirectoryFromBackend,
  registerWebPushTokenIfSupported,
  showBrowserPopupNotification,
  watchBusTelemetry,
  watchCampusBuses,
  watchCampusRoutes,
  watchRiderNotifications,
  watchSchoolActiveTrips,
  watchTripStopTimeline,
  type ActiveTripSummary,
  type BusStopItem,
  type BusTelemetrySnapshot,
  type CampusBusOverview,
  type RiderNotificationItem,
  type RiderProfile,
  type RouteSummary,
  type StopProgressItem,
  type TripDirection,
} from '@/lib/riderFirebase';

export interface VisibleBusPoint {
  latitude: number;
  longitude: number;
  speedKmh: number;
  heading: number;
}

interface RiderPortalContextValue {
  userId: string;
  userRole: string;
  isLoading: boolean;
  loadError: string | null;
  searchQuery: string;
  setSearchQuery: (q: string) => void;
  refreshAll: () => Promise<void>;

  profile: RiderProfile | null;
  assignedRoute: RouteSummary | null;
  campusBuses: CampusBusOverview[];
  campusRoutes: RouteSummary[];
  activeTrips: ActiveTripSummary[];
  recentlyEndedTrips: ActiveTripSummary[];
  recentlyEndedForBus: (busId?: string | null) => ActiveTripSummary | null;

  filteredActiveTrips: ActiveTripSummary[];
  filteredCampusBuses: CampusBusOverview[];
  filteredCampusRoutes: RouteSummary[];

  selectedTrip: ActiveTripSummary | null;
  selectedTripRoute: RouteSummary | null;
  previewedBus: CampusBusOverview | null;
  routePolyline: [number, number][];
  liveTelemetry: BusTelemetrySnapshot | null;
  timeline: StopProgressItem[];
  hasLiveStopTimeline: boolean;
  hasVisibleLiveBusPosition: boolean;
  visibleBusPoint: VisibleBusPoint | null;

  assignedStopId: string | null;
  manualSelectedStopId: string | null;
  highlightedStopId: string | null;
  selectedStopDetail: StopProgressItem | null;
  nextStopItem: StopProgressItem | null;

  selectTrip: (trip: ActiveTripSummary) => Promise<void>;
  previewCampusBusRoute: (bus: CampusBusOverview) => Promise<void>;
  previewRoute: (route: RouteSummary) => Promise<void>;
  previewAssignedRouteBeforeTrip: () => Promise<void>;
  selectStopManually: (stopId: string | null) => void;
  clearManualStopSelection: () => void;

  notifications: RiderNotificationItem[];
  unreadNotificationCount: number;
  markNotificationRead: (id: string) => Promise<void>;
  markAllNotificationsRead: () => Promise<void>;
  openTripById: (tripId: string) => boolean;
}

const RiderPortalContext = createContext<RiderPortalContextValue | null>(null);

const HEARTBEAT_TIMEOUT_MS = 45_000;
const GPS_STALE_TIMEOUT_MS = 120_000;

function pickFresherRoute(existing: RouteSummary | undefined, candidate: RouteSummary): RouteSummary {
  if (!existing) return candidate;
  if (candidate.version > existing.version) return candidate;
  if (candidate.version < existing.version) return existing;
  if (candidate.stops.length >= existing.stops.length) return candidate;
  return existing;
}

function mergeCampusRoutes(
  buses: CampusBusOverview[],
  directRoutes: RouteSummary[],
): RouteSummary[] {
  const byId = new Map<string, RouteSummary>();
  for (const bus of buses) {
    if (bus.assignedRouteId && bus.stops.length > 0) {
      const summary: RouteSummary = {
        id: bus.assignedRouteId,
        name: bus.assignedRouteName || 'Route',
        version: bus.routeVersion,
        stops: bus.stops,
        isActive: true,
      };
      byId.set(summary.id, pickFresherRoute(byId.get(summary.id), summary));
    }
  }
  for (const route of directRoutes) {
    if (route.id && route.isActive) {
      byId.set(route.id, pickFresherRoute(byId.get(route.id), route));
    }
  }
  return Array.from(byId.values()).sort((a, b) =>
    a.name.toLowerCase().localeCompare(b.name.toLowerCase()),
  );
}

function orderedStops(stops: BusStopItem[], dir: TripDirection): BusStopItem[] {
  const sorted = [...stops].sort((a, b) => a.sequenceOrder - b.sequenceOrder);
  return dir === 'COLLEGE_TO_HOME' ? sorted.reverse() : sorted;
}

function timelineMatchesRoute(
  timeline: StopProgressItem[],
  route: RouteSummary,
  dir: TripDirection,
): boolean {
  const ordered = orderedStops(route.stops, dir);
  if (timeline.length !== ordered.length) return false;
  for (let i = 0; i < timeline.length; i++) {
    const a = timeline[i].stop;
    const b = ordered[i];
    if (
      a.name.trim() !== b.name.trim() ||
      Math.abs(a.latitude - b.latitude) > 1e-5 ||
      Math.abs(a.longitude - b.longitude) > 1e-5
    ) {
      return false;
    }
  }
  return true;
}

function routesDiffer(a: RouteSummary | null, b: RouteSummary): boolean {
  if (!a) return true;
  if (a.name !== b.name || a.isActive !== b.isActive || a.stops.length !== b.stops.length) {
    return true;
  }
  for (let i = 0; i < a.stops.length; i++) {
    const sa = a.stops[i];
    const sb = b.stops[i];
    if (
      sa.stopId !== sb.stopId ||
      Math.abs(sa.latitude - sb.latitude) > 1e-5 ||
      Math.abs(sa.longitude - sb.longitude) > 1e-5
    ) {
      return true;
    }
  }
  return false;
}

export function RiderPortalProvider({ children }: { children: ReactNode }) {
  const { user } = useAuthStore();
  const userId = user?.id || '';
  const userRole = user?.role || 'student';

  const [isLoading, setIsLoading] = useState(true);
  const [loadError, setLoadError] = useState<string | null>(null);
  const [searchQuery, setSearchQuery] = useState('');

  const [profile, setProfile] = useState<RiderProfile | null>(null);
  const [assignedRoute, setAssignedRoute] = useState<RouteSummary | null>(null);
  const [campusBuses, setCampusBuses] = useState<CampusBusOverview[]>([]);
  const [campusRoutes, setCampusRoutes] = useState<RouteSummary[]>([]);
  const [previewedBus, setPreviewedBus] = useState<CampusBusOverview | null>(null);

  const [activeTrips, setActiveTrips] = useState<ActiveTripSummary[]>([]);
  const [recentlyEndedByBus, setRecentlyEndedByBus] = useState<Record<string, ActiveTripSummary>>({});
  const [notifications, setNotifications] = useState<RiderNotificationItem[]>([]);

  const [selectedTrip, setSelectedTrip] = useState<ActiveTripSummary | null>(null);
  const [selectedTripRoute, setSelectedTripRoute] = useState<RouteSummary | null>(null);
  const [streamedTimeline, setStreamedTimeline] = useState<StopProgressItem[]>([]);
  const [routePolyline, setRoutePolyline] = useState<[number, number][]>([]);
  const [liveTelemetry, setLiveTelemetry] = useState<BusTelemetrySnapshot | null>(null);
  const [manualSelectedStopId, setManualSelectedStopId] = useState<string | null>(null);

  const endedTripIdsRef = useRef<Set<string>>(new Set());
  const seenAlertIdsRef = useRef<Set<string>>(new Set());
  const sessionStartedMsRef = useRef<number>(Date.now());
  const fsTripsRef = useRef<ActiveTripSummary[]>([]);
  const backendTripsRef = useRef<ActiveTripSummary[]>([]);
  const timelineUnsubRef = useRef<(() => void) | null>(null);
  const telemetryUnsubRef = useRef<(() => void) | null>(null);
  const selectedTripRef = useRef<ActiveTripSummary | null>(null);
  const selectedTripRouteRef = useRef<RouteSummary | null>(null);
  const previewedBusRef = useRef<CampusBusOverview | null>(null);
  const assignedRouteRef = useRef<RouteSummary | null>(null);
  const campusBusesRef = useRef<CampusBusOverview[]>([]);
  const campusRoutesRef = useRef<RouteSummary[]>([]);
  const profileRef = useRef<RiderProfile | null>(null);
  const liveTelemetryRef = useRef<BusTelemetrySnapshot | null>(null);

  selectedTripRef.current = selectedTrip;
  selectedTripRouteRef.current = selectedTripRoute;
  previewedBusRef.current = previewedBus;
  assignedRouteRef.current = assignedRoute;
  campusBusesRef.current = campusBuses;
  campusRoutesRef.current = campusRoutes;
  profileRef.current = profile;
  liveTelemetryRef.current = liveTelemetry;

  const loadGeometryFor = useCallback(
    async (route: RouteSummary, direction: TripDirection, forceReload = false) => {
      const stopCoords: [number, number][] = orderedStops(route.stops, direction)
        .filter((s) => !(s.latitude === 0 && s.longitude === 0))
        .map((s) => [s.latitude, s.longitude]);
      if (stopCoords.length >= 2) {
        setRoutePolyline((prev) => (prev.length === 0 || forceReload ? stopCoords : prev));
      }
      const roadPoints = await fetchDirectionalGeometry(route, direction, forceReload);
      if (roadPoints.length >= 2) {
        setRoutePolyline(roadPoints);
      }
    },
    [],
  );

  const ingestNotifications = useCallback((items: RiderNotificationItem[]) => {
    const freshCutoff = sessionStartedMsRef.current - 120_000;
    for (const item of items) {
      if (seenAlertIdsRef.current.has(item.id)) continue;
      seenAlertIdsRef.current.add(item.id);
      if (!item.isRead && item.createdAt.getTime() >= freshCutoff) {
        const isStart = item.type === 'trip_started';
        const isEnd = item.type === 'trip_ended';
        toast.custom(
          (t) => (
            <div
              className={`${
                t.visible ? 'animate-in fade-in slide-in-from-top-2' : 'opacity-0'
              } pointer-events-auto flex w-full max-w-sm items-start gap-3 rounded-2xl border border-[#F9D66F] bg-[#FFF9E8] p-3.5 shadow-lg transition-all`}
            >
              <div
                className={`flex h-9 w-9 shrink-0 items-center justify-center rounded-xl ${
                  isStart
                    ? 'bg-[#DCFCE7] text-[#15803D]'
                    : isEnd
                      ? 'bg-[#E9EFE6] text-[#162F2B]'
                      : 'bg-[#FEF3C7] text-[#B45309]'
                }`}
              >
                {isStart ? (
                  <Navigation className="h-4 w-4" />
                ) : isEnd ? (
                  <CheckCircle2 className="h-4 w-4" />
                ) : (
                  <Bus className="h-4 w-4" />
                )}
              </div>
              <div className="min-w-0 flex-1">
                <p className="text-[13px] font-extrabold text-[#162F2B] leading-snug">
                  {item.title}
                </p>
                {item.message && (
                  <p className="mt-0.5 text-xs leading-relaxed text-[#52645F]">
                    {item.message}
                  </p>
                )}
              </div>
              <button
                type="button"
                onClick={() => {
                  toast.dismiss(t.id);
                  void markRiderNotificationRead(item.id);
                }}
                className="shrink-0 rounded-lg px-2 py-1 text-[11px] font-bold text-[#126548] hover:bg-white/70"
              >
                OK
              </button>
            </div>
          ),
          {
            id: `yb-alert-${item.id}`,
            duration: 6500,
          },
        );
        void showBrowserPopupNotification(
          item.title,
          item.message,
          item.tripId ? `${item.tripId}_${item.title}` : item.id,
        );
      }
    }
    setNotifications(items);
  }, []);

  const applyFreshCampusData = useCallback(
    (freshBuses?: CampusBusOverview[], freshRoutes?: RouteSummary[]) => {
      const nextBuses = freshBuses ?? campusBusesRef.current;
      const mergedRoutes = mergeCampusRoutes(nextBuses, freshRoutes ?? campusRoutesRef.current);
      const routesById = new Map(mergedRoutes.map((r) => [r.id, r]));

      const syncedBuses = nextBuses.map((bus) => {
        const rid = bus.assignedRouteId;
        if (!rid) return bus;
        const synced = routesById.get(rid);
        if (!synced || synced.version < bus.routeVersion) return bus;
        return {
          ...bus,
          assignedRouteName: synced.name,
          routeVersion: synced.version,
          stops: synced.stops,
        };
      });

      setCampusBuses(syncedBuses);
      setCampusRoutes(mergedRoutes);

      const curProfile = profileRef.current;
      const assignedRouteId = curProfile?.assignedRouteId;
      let nextAssigned: RouteSummary | null = assignedRouteRef.current;

      if (assignedRouteId && routesById.has(assignedRouteId)) {
        const candidate = routesById.get(assignedRouteId)!;
        if (routesDiffer(nextAssigned, candidate)) {
          nextAssigned = candidate;
          setAssignedRoute(candidate);
          if (!selectedTripRef.current && !previewedBusRef.current) {
            void loadGeometryFor(candidate, 'HOME_TO_COLLEGE', true);
          }
        }
      } else {
        const assignedBus = syncedBuses.find(
          (b) =>
            (assignedRouteId && b.assignedRouteId === assignedRouteId) ||
            (curProfile?.assignedBusId && b.busId === curProfile.assignedBusId),
        );
        if (assignedBus?.assignedRouteId && assignedBus.stops.length > 0) {
          const candidate: RouteSummary = {
            id: assignedBus.assignedRouteId,
            name: assignedBus.assignedRouteName || 'Assigned Route',
            version: assignedBus.routeVersion,
            stops: assignedBus.stops,
            isActive: true,
          };
          if (!nextAssigned || (routesDiffer(nextAssigned, candidate) && candidate.version >= nextAssigned.version)) {
            setAssignedRoute(candidate);
            if (!selectedTripRef.current && !previewedBusRef.current) {
              void loadGeometryFor(candidate, 'HOME_TO_COLLEGE', true);
            }
          }
        }
      }

      if (previewedBusRef.current) {
        const match = syncedBuses.find((b) => b.busId === previewedBusRef.current?.busId);
        if (match) {
          setPreviewedBus(match);
          const pr =
            (match.assignedRouteId ? routesById.get(match.assignedRouteId) : undefined) ||
            (match.assignedRouteId
              ? {
                  id: match.assignedRouteId,
                  name: match.assignedRouteName || 'Route',
                  version: match.routeVersion,
                  stops: match.stops,
                  isActive: true,
                }
              : null);
          if (!selectedTripRef.current && pr && routesDiffer(selectedTripRouteRef.current, pr)) {
            setSelectedTripRoute(pr);
            void loadGeometryFor(pr, 'HOME_TO_COLLEGE', true);
          }
        }
      } else if (!selectedTripRef.current && selectedTripRouteRef.current) {
        const freshPrev = routesById.get(selectedTripRouteRef.current.id);
        if (freshPrev && routesDiffer(selectedTripRouteRef.current, freshPrev)) {
          setSelectedTripRoute(freshPrev);
          void loadGeometryFor(freshPrev, 'HOME_TO_COLLEGE', true);
        }
      }

      if (selectedTripRef.current) {
        const freshActive = routesById.get(selectedTripRef.current.routeId);
        if (freshActive && routesDiffer(selectedTripRouteRef.current, freshActive)) {
          setSelectedTripRoute(freshActive);
          void loadGeometryFor(freshActive, selectedTripRef.current.direction, true);
        }
      }
    },
    [loadGeometryFor],
  );

  const selectTrip = useCallback(
    async (trip: ActiveTripSummary) => {
      const isNew = selectedTripRef.current?.tripId !== trip.tripId;
      setSelectedTrip(trip);
      if (isNew) {
        setManualSelectedStopId(null);
        setLiveTelemetry(null);
        setStreamedTimeline([]);
        setSelectedTripRoute(null);
        setRoutePolyline([]);
      }

      timelineUnsubRef.current?.();
      telemetryUnsubRef.current?.();
      timelineUnsubRef.current = null;
      telemetryUnsubRef.current = null;

      let matchedRoute =
        campusRoutesRef.current.find((r) => r.id === trip.routeId) || null;
      if (!matchedRoute) {
        const busMatch = campusBusesRef.current.find((b) => b.assignedRouteId === trip.routeId);
        if (busMatch && busMatch.stops.length > 0) {
          matchedRoute = {
            id: trip.routeId,
            name: busMatch.assignedRouteName || trip.routeName,
            version: busMatch.routeVersion,
            stops: busMatch.stops,
            isActive: true,
          };
        }
      }
      if (matchedRoute) {
        setSelectedTripRoute(matchedRoute);
        void loadGeometryFor(matchedRoute, trip.direction);
      }

      timelineUnsubRef.current = watchTripStopTimeline(trip.tripId, (items) => {
        if (selectedTripRef.current?.tripId !== trip.tripId) return;
        setStreamedTimeline(items);
        if (items.length >= 2) {
          setRoutePolyline((prev) =>
            prev.length === 0 ? items.map((s) => [s.stop.latitude, s.stop.longitude]) : prev,
          );
        }
      });

      if (trip.busId) {
        telemetryUnsubRef.current = watchBusTelemetry(trip.busId, (snapshot) => {
          if (selectedTripRef.current?.busId !== trip.busId) return;
          setLiveTelemetry(snapshot);
          if (snapshot.health === 'ended' && selectedTripRef.current) {
            endedTripIdsRef.current.add(selectedTripRef.current.tripId);
            const ended: ActiveTripSummary = {
              ...selectedTripRef.current,
              health: 'ended',
              upcomingStopName: null,
              speedKmh: 0,
            };
            setSelectedTrip(ended);
            setRecentlyEndedByBus((prev) => ({ ...prev, [ended.busId]: ended }));
            setActiveTrips((prev) => prev.filter((t) => t.tripId !== ended.tripId));
          }
        });
      }

      if (!matchedRoute && trip.routeId) {
        const fetched = await fetchRouteById(trip.routeId);
        if (fetched && selectedTripRef.current?.tripId === trip.tripId) {
          setSelectedTripRoute(fetched);
          void loadGeometryFor(fetched, trip.direction);
        }
      }
    },
    [loadGeometryFor],
  );

  const reconcileActiveTrips = useCallback(() => {
    const byBus = new Map<string, ActiveTripSummary>();
    for (const t of backendTripsRef.current) {
      if (!endedTripIdsRef.current.has(t.tripId) && t.busId) byBus.set(t.busId, t);
    }
    for (const t of fsTripsRef.current) {
      if (!endedTripIdsRef.current.has(t.tripId) && t.busId) byBus.set(t.busId, t);
    }
    const merged = Array.from(byBus.values()).sort(
      (a, b) => (b.startedAt?.getTime() ?? 0) - (a.startedAt?.getTime() ?? 0),
    );

    const nextIds = new Set(merged.map((t) => t.tripId));
    const nextBusIds = new Set(merged.map((t) => t.busId));

    setActiveTrips((prev) => {
      const newlyEnded: Record<string, ActiveTripSummary> = {};
      for (const old of prev) {
        if (!nextIds.has(old.tripId) && !nextBusIds.has(old.busId)) {
          endedTripIdsRef.current.add(old.tripId);
          newlyEnded[old.busId] = {
            ...old,
            health: 'ended',
            upcomingStopName: null,
            speedKmh: 0,
          };
        }
      }
      if (Object.keys(newlyEnded).length > 0 || merged.length > 0) {
        setRecentlyEndedByBus((prevEnded) => {
          const copy = { ...prevEnded, ...newlyEnded };
          for (const t of merged) delete copy[t.busId];
          return copy;
        });
      }
      return merged;
    });

    const curSelected = selectedTripRef.current;
    if (curSelected) {
      const updated = merged.find((t) => t.tripId === curSelected.tripId);
      const replacement = merged.find((t) => t.busId === curSelected.busId);
      if (updated) {
        setSelectedTrip(updated);
      } else if (curSelected.health === 'ended' && replacement) {
        void selectTrip(replacement);
      } else if (curSelected.health !== 'ended') {
        endedTripIdsRef.current.add(curSelected.tripId);
        const ended: ActiveTripSummary = {
          ...curSelected,
          health: 'ended',
          upcomingStopName: null,
          speedKmh: 0,
        };
        setSelectedTrip(ended);
        setRecentlyEndedByBus((prev) => ({ ...prev, [ended.busId]: ended }));
        setLiveTelemetry((prev) =>
          prev && prev.health !== 'ended' ? { ...prev, health: 'ended', speedKmh: 0 } : prev,
        );
      }
    }

    void fetchNotificationsFromBackend().then((items) => {
      if (items.length > 0) {
        ingestNotifications(items);
      }
    });
  }, [ingestNotifications, selectTrip]);

  const refreshAll = useCallback(async () => {
    if (!user) return;
    setIsLoading(true);
    setLoadError(null);
    try {
      const initialSchoolId = user.school_id || '';
      const loadedProfile = await fetchRiderProfile(user);
      setProfile(loadedProfile);
      const schoolId = loadedProfile.schoolId || initialSchoolId;

      const [buses, routes, backendTrips] = await Promise.all([
        fetchCampusOverview(schoolId),
        fetchCampusRoutes(schoolId),
        schoolId ? fetchSchoolActiveTripsFromBackend(schoolId) : Promise.resolve(null),
      ]);

      applyFreshCampusData(buses, routes);
      if (backendTrips) {
        backendTripsRef.current = backendTrips;
        reconcileActiveTrips();
      }

      if (!assignedRouteRef.current && loadedProfile.assignedRouteId) {
        const fetchedRoute = await fetchRouteById(loadedProfile.assignedRouteId);
        if (fetchedRoute) {
          setAssignedRoute(fetchedRoute);
          if (!selectedTripRef.current) {
            void loadGeometryFor(fetchedRoute, 'HOME_TO_COLLEGE');
          }
        }
      }

      if (schoolId) {
        void refreshCampusDirectoryFromBackend(schoolId).then((dir) => {
          if (dir) applyFreshCampusData(dir.buses, dir.routes);
        });
      }
    } catch (err: any) {
      setLoadError(err?.message || 'Unable to load campus transit data.');
    } finally {
      setIsLoading(false);
    }
  }, [user, applyFreshCampusData, loadGeometryFor, reconcileActiveTrips]);

  const resolvedSchoolId = profile?.schoolId || user?.school_id || '';

  // Initial load & service worker registration once per signed-in user
  useEffect(() => {
    if (!user?.id) return;
    void refreshAll();
    void ensureRiderServiceWorker().then(() => {
      if (typeof window !== 'undefined' && 'Notification' in window && Notification.permission === 'granted') {
        void registerWebPushTokenIfSupported(user.id);
      }
    });
  }, [user?.id, refreshAll]);

  // Firestore & RTDB listeners + 15s GPS staleness check
  useEffect(() => {
    if (!user?.id) return;

    const unsubNotifs = watchRiderNotifications(user.id, ingestNotifications);
    const unsubTrips = watchSchoolActiveTrips(resolvedSchoolId, (trips) => {
      fsTripsRef.current = trips;
      reconcileActiveTrips();
    });
    const unsubBuses = watchCampusBuses(resolvedSchoolId, (buses) => {
      applyFreshCampusData(buses, undefined);
    });
    const unsubRoutes = watchCampusRoutes(resolvedSchoolId, (routes) => {
      applyFreshCampusData(undefined, routes);
    });

    const stalenessInterval = window.setInterval(() => {
      const tel = liveTelemetryRef.current;
      const trip = selectedTripRef.current;
      if (
        !trip ||
        trip.health === 'ended' ||
        !tel ||
        tel.health === 'ended' ||
        !tel.recordedAt
      ) {
        return;
      }
      const ageMs = Date.now() - tel.recordedAt.getTime();
      if (ageMs > HEARTBEAT_TIMEOUT_MS) {
        const nextHealth =
          !tel.internetOnline && ageMs < GPS_STALE_TIMEOUT_MS ? 'offline' : 'interrupted';
        if (tel.health !== nextHealth) {
          setLiveTelemetry((prev) =>
            prev ? { ...prev, health: nextHealth, speedKmh: 0 } : prev,
          );
        }
      }
    }, 15_000);

    return () => {
      unsubNotifs();
      unsubTrips();
      unsubBuses();
      unsubRoutes();
      window.clearInterval(stalenessInterval);
    };
  }, [
    user?.id,
    resolvedSchoolId,
    ingestNotifications,
    reconcileActiveTrips,
    applyFreshCampusData,
  ]);

  useEffect(() => {
    return () => {
      timelineUnsubRef.current?.();
      telemetryUnsubRef.current?.();
    };
  }, []);

  const previewCampusBusRoute = useCallback(
    async (bus: CampusBusOverview) => {
      const live = activeTrips.find((t) => t.busId === bus.busId);
      if (live) {
        await selectTrip(live);
        return;
      }
      timelineUnsubRef.current?.();
      telemetryUnsubRef.current?.();
      setSelectedTrip(null);
      setPreviewedBus(bus);
      setManualSelectedStopId(null);
      setLiveTelemetry(null);
      setStreamedTimeline([]);
      const summary: RouteSummary | null = bus.assignedRouteId
        ? {
            id: bus.assignedRouteId,
            name: bus.assignedRouteName || 'Route',
            version: bus.routeVersion,
            stops: bus.stops,
            isActive: true,
          }
        : null;
      setSelectedTripRoute(summary);
      setRoutePolyline([]);
      if (summary) {
        void loadGeometryFor(summary, 'HOME_TO_COLLEGE');
      }
    },
    [activeTrips, loadGeometryFor, selectTrip],
  );

  const previewRoute = useCallback(
    async (route: RouteSummary) => {
      const live = activeTrips.find((t) => t.routeId === route.id);
      if (live) {
        await selectTrip(live);
        return;
      }
      const matchBus = campusBuses.find((b) => b.assignedRouteId === route.id) || null;
      timelineUnsubRef.current?.();
      telemetryUnsubRef.current?.();
      setSelectedTrip(null);
      setPreviewedBus(matchBus);
      setManualSelectedStopId(null);
      setLiveTelemetry(null);
      setStreamedTimeline([]);
      setSelectedTripRoute(route);
      setRoutePolyline(
        route.stops
          .filter((s) => !(s.latitude === 0 && s.longitude === 0))
          .map((s) => [s.latitude, s.longitude]),
      );
      void loadGeometryFor(route, 'HOME_TO_COLLEGE');
    },
    [activeTrips, campusBuses, loadGeometryFor, selectTrip],
  );

  const previewAssignedRouteBeforeTrip = useCallback(async () => {
    timelineUnsubRef.current?.();
    telemetryUnsubRef.current?.();
    setSelectedTrip(null);
    setPreviewedBus(null);
    setSelectedTripRoute(null);
    setManualSelectedStopId(null);
    setLiveTelemetry(null);
    setStreamedTimeline([]);
    setRoutePolyline([]);
    if (assignedRoute) {
      void loadGeometryFor(assignedRoute, 'HOME_TO_COLLEGE');
    }
  }, [assignedRoute, loadGeometryFor]);

  const resolvedAssignedStopId = useMemo(() => {
    if (!profile) return null;
    const dir = selectedTrip?.direction || 'HOME_TO_COLLEGE';
    const candidateId =
      dir === 'COLLEGE_TO_HOME'
        ? profile.dropStopId || profile.pickupStopId
        : profile.pickupStopId || profile.dropStopId;
    const candidateName =
      dir === 'COLLEGE_TO_HOME'
        ? profile.dropStopName || profile.pickupStopName
        : profile.pickupStopName || profile.dropStopName;

    const stopsSource =
      streamedTimeline.length > 0
        ? streamedTimeline.map((s) => s.stop)
        : (selectedTripRoute?.stops || assignedRoute?.stops || []);

    if (candidateId && stopsSource.some((s) => s.stopId === candidateId)) {
      return candidateId;
    }
    if (candidateName?.trim()) {
      const lower = candidateName.trim().toLowerCase();
      const matched = stopsSource.find((s) => s.name.trim().toLowerCase() === lower);
      if (matched) return matched.stopId;
    }
    return null;
  }, [profile, selectedTrip?.direction, streamedTimeline, selectedTripRoute, assignedRoute]);

  const timeline = useMemo<StopProgressItem[]>(() => {
    const trip = selectedTrip;
    let base: StopProgressItem[] = [];
    if (streamedTimeline.length > 0) {
      if (trip && selectedTripRoute && !timelineMatchesRoute(streamedTimeline, selectedTripRoute, trip.direction)) {
        const ordered = orderedStops(selectedTripRoute.stops, trip.direction);
        const byId = new Map(streamedTimeline.map((s) => [s.stop.stopId, s]));
        base = ordered.map((stop, idx) => {
          const prev = byId.get(stop.stopId);
          return {
            stop,
            travelSequence: idx + 1,
            status: prev?.status || (idx === ordered.length - 1 ? 'DESTINATION' : 'UPCOMING'),
            actualArrivalAt: prev?.actualArrivalAt ?? null,
            actualDepartureAt: prev?.actualDepartureAt ?? null,
          };
        });
      } else {
        base = streamedTimeline;
      }
    } else if (trip && selectedTripRoute) {
      base = buildInitialTimeline(selectedTripRoute.stops, trip.direction, resolvedAssignedStopId);
    } else if (!trip && (selectedTripRoute || assignedRoute)) {
      const r = (selectedTripRoute || assignedRoute)!;
      base = buildInitialTimeline(r.stops, 'HOME_TO_COLLEGE', resolvedAssignedStopId);
    }

    if (!resolvedAssignedStopId) return base;
    return base.map((item) =>
      item.stop.stopId === resolvedAssignedStopId
        ? { ...item, isAssignedStop: true }
        : item,
    );
  }, [selectedTrip, streamedTimeline, selectedTripRoute, assignedRoute, resolvedAssignedStopId]);

  const highlightedStopId = manualSelectedStopId ?? resolvedAssignedStopId;
  const selectedStopDetail = useMemo(
    () => timeline.find((i) => i.stop.stopId === highlightedStopId) || null,
    [timeline, highlightedStopId],
  );
  const nextStopItem = useMemo(
    () =>
      timeline.find(
        (i) => i.status === 'ARRIVING' || i.status === 'UPCOMING' || i.status === 'DESTINATION',
      ) || null,
    [timeline],
  );

  const hasVisibleLiveBusPosition = useMemo(() => {
    if (!selectedTrip || selectedTrip.health === 'ended') return false;
    if (liveTelemetry) {
      const valid =
        Number.isFinite(liveTelemetry.latitude) &&
        Number.isFinite(liveTelemetry.longitude) &&
        !(liveTelemetry.latitude === 0 && liveTelemetry.longitude === 0);
      if (!valid || liveTelemetry.health === 'ended') return false;
      if (liveTelemetry.recordedAt && Date.now() - liveTelemetry.recordedAt.getTime() > GPS_STALE_TIMEOUT_MS) {
        return false;
      }
      return true;
    }
    return Boolean(
      selectedTrip.initialLatitude &&
        selectedTrip.initialLongitude &&
        !(selectedTrip.initialLatitude === 0 && selectedTrip.initialLongitude === 0),
    );
  }, [selectedTrip, liveTelemetry]);

  const visibleBusPoint = useMemo<VisibleBusPoint | null>(() => {
    if (!hasVisibleLiveBusPosition || !selectedTrip) return null;
    if (
      liveTelemetry &&
      liveTelemetry.health !== 'ended' &&
      !(liveTelemetry.latitude === 0 && liveTelemetry.longitude === 0)
    ) {
      return {
        latitude: liveTelemetry.latitude,
        longitude: liveTelemetry.longitude,
        speedKmh: liveTelemetry.speedKmh,
        heading: liveTelemetry.heading,
      };
    }
    if (selectedTrip.initialLatitude && selectedTrip.initialLongitude) {
      return {
        latitude: selectedTrip.initialLatitude,
        longitude: selectedTrip.initialLongitude,
        speedKmh: selectedTrip.speedKmh,
        heading: 0,
      };
    }
    return null;
  }, [hasVisibleLiveBusPosition, selectedTrip, liveTelemetry]);

  const recentlyEndedForBus = useCallback(
    (busId?: string | null) => {
      if (!busId || activeTrips.some((t) => t.busId === busId)) return null;
      return recentlyEndedByBus[busId] || null;
    },
    [activeTrips, recentlyEndedByBus],
  );

  const q = searchQuery.trim().toLowerCase();
  const filteredActiveTrips = useMemo(
    () =>
      !q
        ? activeTrips
        : activeTrips.filter(
            (t) =>
              t.busNumber.toLowerCase().includes(q) || t.routeName.toLowerCase().includes(q),
          ),
    [activeTrips, q],
  );
  const filteredCampusBuses = useMemo(
    () =>
      !q
        ? campusBuses
        : campusBuses.filter(
            (b) =>
              b.busNumber.toLowerCase().includes(q) ||
              (b.assignedRouteName || '').toLowerCase().includes(q) ||
              b.stops.some((s) => s.name.toLowerCase().includes(q)),
          ),
    [campusBuses, q],
  );
  const filteredCampusRoutes = useMemo(
    () =>
      !q
        ? campusRoutes
        : campusRoutes.filter(
            (r) =>
              r.name.toLowerCase().includes(q) ||
              r.stops.some((s) => s.name.toLowerCase().includes(q)),
          ),
    [campusRoutes, q],
  );
  const recentlyEndedTrips = useMemo(() => {
    const liveBusIds = new Set(activeTrips.map((t) => t.busId));
    return Object.values(recentlyEndedByBus)
      .filter((t) => !liveBusIds.has(t.busId))
      .filter(
        (t) => !q || t.busNumber.toLowerCase().includes(q) || t.routeName.toLowerCase().includes(q),
      );
  }, [activeTrips, recentlyEndedByBus, q]);

  const openTripById = useCallback(
    (tripId: string) => {
      const found = activeTrips.find((t) => t.tripId === tripId);
      if (found) {
        void selectTrip(found);
        return true;
      }
      return false;
    },
    [activeTrips, selectTrip],
  );

  const value: RiderPortalContextValue = {
    userId,
    userRole,
    isLoading,
    loadError,
    searchQuery,
    setSearchQuery,
    refreshAll,
    profile,
    assignedRoute,
    campusBuses,
    campusRoutes,
    activeTrips,
    recentlyEndedTrips,
    recentlyEndedForBus,
    filteredActiveTrips,
    filteredCampusBuses,
    filteredCampusRoutes,
    selectedTrip,
    selectedTripRoute,
    previewedBus,
    routePolyline,
    liveTelemetry,
    timeline,
    hasLiveStopTimeline: streamedTimeline.length > 0,
    hasVisibleLiveBusPosition,
    visibleBusPoint,
    assignedStopId: resolvedAssignedStopId,
    manualSelectedStopId,
    highlightedStopId,
    selectedStopDetail,
    nextStopItem,
    selectTrip,
    previewCampusBusRoute,
    previewRoute,
    previewAssignedRouteBeforeTrip,
    selectStopManually: (stopId) => setManualSelectedStopId(stopId),
    clearManualStopSelection: () => setManualSelectedStopId(null),
    notifications,
    unreadNotificationCount: notifications.filter((n) => !n.isRead).length,
    markNotificationRead: markRiderNotificationRead,
    markAllNotificationsRead: () => markAllRiderNotificationsRead(userId),
    openTripById,
  };

  return <RiderPortalContext.Provider value={value}>{children}</RiderPortalContext.Provider>;
}

export function useRiderPortal(): RiderPortalContextValue {
  const ctx = useContext(RiderPortalContext);
  if (!ctx) {
    throw new Error('useRiderPortal must be used inside RiderPortalProvider');
  }
  return ctx;
}
