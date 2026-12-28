import { useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { motion } from 'framer-motion';
import {
  ArrowRight,
  Bus,
  ChevronRight,
  LocateOff,
  RefreshCw,
  Route as RouteIcon,
  Search,
  X,
} from 'lucide-react';
import { useRiderPortal } from '@/hooks/useRiderPortal';
import {
  formatDirectionLabel,
  type ActiveTripSummary,
  type CampusBusOverview,
  type RouteSummary,
} from '@/lib/riderFirebase';
import { ROLES } from '@/lib/constants';
import { cn } from '@/lib/utils';

type HomeSection = 'all' | 'liveOnly' | 'routesOnly';

export function RiderHomeTab() {
  const navigate = useNavigate();
  const {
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
    selectTrip,
    previewCampusBusRoute,
    previewRoute,
    previewAssignedRouteBeforeTrip,
  } = useRiderPortal();

  const [section, setSection] = useState<HomeSection>('all');
  const [refreshing, setRefreshing] = useState(false);

  const isSearching = searchQuery.trim().length > 0;
  const totalRoutesCount = campusRoutes.length > 0 ? campusRoutes.length : campusBuses.length;

  const assignedLiveTrip =
    activeTrips.find(
      (trip) =>
        (profile?.assignedBusId && trip.busId === profile.assignedBusId) ||
        (profile?.assignedBusNumber && trip.busNumber === profile.assignedBusNumber) ||
        (profile?.assignedRouteId && trip.routeId === profile.assignedRouteId),
    ) || null;

  const hasAssignment = Boolean(
    profile && (profile.assignedBusId || profile.assignedBusNumber || assignedRoute),
  );

  const handleOpenTrip = (trip: ActiveTripSummary) => {
    void selectTrip(trip);
    navigate('/rider/tracking');
  };

  const handlePreviewAssigned = () => {
    void previewAssignedRouteBeforeTrip();
    navigate('/rider/tracking');
  };

  const handleOpenCampusBus = (bus: CampusBusOverview) => {
    void previewCampusBusRoute(bus);
    navigate('/rider/tracking');
  };

  const handleOpenRoute = (route: RouteSummary) => {
    void previewRoute(route);
    navigate('/rider/tracking');
  };

  const handleRefresh = async () => {
    setRefreshing(true);
    await refreshAll();
    setRefreshing(false);
  };

  const renderAssignedHero = () => {
    if (!profile) return null;
    const endedTrip = !assignedLiveTrip ? recentlyEndedForBus(profile.assignedBusId) : null;
    const busNum =
      assignedLiveTrip?.busNumber ||
      endedTrip?.busNumber ||
      profile.assignedBusNumber ||
      'Assigned bus';
    const routeName =
      assignedLiveTrip?.routeName ||
      endedTrip?.routeName ||
      assignedRoute?.name ||
      profile.assignedRouteName ||
      'Configured route';
    const stopName = profile.pickupStopName || profile.dropStopName;
    const subtitle = endedTrip
      ? 'Trip ended'
      : stopName
        ? `Your stop · ${stopName}`
        : null;

    let badgeEl: React.ReactNode;
    if (assignedLiveTrip) {
      const isPaused =
        assignedLiveTrip.health === 'interrupted' || assignedLiveTrip.health === 'offline';
      badgeEl = isPaused ? (
        <span className="inline-flex items-center gap-1 rounded-full bg-[#FFF0E5] px-2.5 py-1 text-[11px] font-bold text-[#853312]">
          <LocateOff className="h-3 w-3" />
          GPS paused
        </span>
      ) : (
        <span className="inline-flex items-center gap-1.5 rounded-full bg-[#E3F3EB] px-2.5 py-1 text-[11px] font-bold text-[#126548]">
          <span className="h-2 w-2 rounded-full bg-[#126548]" />
          Live
        </span>
      );
    } else if (endedTrip) {
      badgeEl = (
        <span className="inline-flex items-center rounded-full bg-white/15 px-2.5 py-1 text-[11px] font-bold text-white">
          Ended
        </span>
      );
    } else {
      badgeEl = (
        <span className="inline-flex items-center rounded-full bg-white/15 px-2.5 py-1 text-[11px] font-bold text-white">
          Route preview
        </span>
      );
    }

    const canAct = Boolean(assignedLiveTrip || assignedRoute);

    return (
      <div className="overflow-hidden rounded-[20px] bg-[#162F2B] text-white shadow-sm">
        <div className="px-5 pt-5">
          <div className="flex items-center justify-between gap-2">
            <span className="text-[11px] font-bold uppercase tracking-[0.14em] text-[#F7C948]">
              YOUR BUS
            </span>
            {badgeEl}
          </div>
          <h2 className="mt-1.5 text-[22px] font-extrabold leading-snug tracking-tight text-white">
            {busNum} &middot; {routeName}
          </h2>
          {subtitle && <p className="mt-1 text-[13px] text-[#D5E3DF]">{subtitle}</p>}
          {canAct && (
            <button
              type="button"
              onClick={assignedLiveTrip ? () => handleOpenTrip(assignedLiveTrip) : handlePreviewAssigned}
              className="mt-3.5 flex w-full items-center justify-center gap-2 rounded-xl bg-[#F7C948] px-4 py-3 text-sm font-extrabold text-[#162F2B] transition hover:bg-[#fbd56a] active:scale-[0.99]"
            >
              <span>{assignedLiveTrip ? 'Track bus' : 'View assigned route'}</span>
              <ArrowRight className="h-4 w-4" />
            </button>
          )}
        </div>

        {/* Minimal YellowBird Bus Artwork matching Flutter _YbHeroArtPainter */}
        <svg viewBox="0 0 350 76" className="mt-2 block h-[72px] w-full" preserveAspectRatio="none">
          <circle cx="285" cy="40" r="30" fill="#FFDE78" />
          <path d="M0 60 L64 22 L105 40 L179 8 L240 42 L286 28 L350 48 L350 76 L0 76 Z" fill="#416458" />
          <path d="M0 42 L85 60 L146 43 L226 62 L350 28 L350 76 L0 76 Z" fill="#779780" />
          <rect x="0" y="63" width="350" height="13" fill="#263E36" />
          <line x1="10" y1="69" x2="340" y2="69" stroke="#FFF5D6" strokeWidth="2" strokeDasharray="16 14" />
          <g transform="translate(86, 20)">
            <rect x="0" y="2" width="160" height="39" rx="8" fill="#F7C948" />
            <rect x="8" y="8" width="114" height="17" rx="3" fill="#182E2A" />
            <rect x="130" y="8" width="22" height="17" rx="3" fill="#182E2A" />
            <circle cx="28" cy="41" r="7" fill="#B6BFB5" stroke="#101F1C" strokeWidth="4" />
            <circle cx="132" cy="41" r="7" fill="#B6BFB5" stroke="#101F1C" strokeWidth="4" />
          </g>
        </svg>
      </div>
    );
  };

  const renderBusRow = (
    key: string,
    badgeText: string | null,
    title: string,
    subtitle: string,
    trailingTag: string | null,
    trailingBadge: React.ReactNode,
    onTap?: () => void,
  ) => (
    <button
      key={key}
      type="button"
      onClick={onTap}
      disabled={!onTap}
      className={cn(
        'flex min-h-[64px] w-full items-center gap-3 border-b border-[#DFE4DE] py-3 text-left transition-all duration-150 last:border-b-0',
        onTap ? 'hover:bg-[#F3F5F2]/60 active:scale-[0.985] active:bg-[#EDF1ED]' : 'opacity-60 cursor-default',
      )}
    >
      {badgeText ? (
        <div className="flex h-[42px] min-w-[52px] shrink-0 items-center justify-center rounded-xl bg-[#FFF5D6] px-2 text-sm font-extrabold text-[#162F2B]">
          {badgeText}
        </div>
      ) : (
        <div className="flex h-[42px] w-[42px] shrink-0 items-center justify-center rounded-xl bg-[#EDF1ED] text-[#162F2B]">
          <RouteIcon className="h-5 w-5" />
        </div>
      )}
      <div className="min-w-0 flex-1">
        <p className="truncate text-[15px] font-bold text-[#162F2B]">{title}</p>
        <p className="truncate text-[12.5px] text-[#52645F]">{subtitle}</p>
      </div>
      {trailingTag && (
        <span className="shrink-0 text-xs font-bold text-[#A63F1C]">{trailingTag}</span>
      )}
      {trailingBadge && <span className="shrink-0">{trailingBadge}</span>}
      <ChevronRight className="h-4 w-4 shrink-0 text-[#52645F]" />
    </button>
  );

  const liveBadgePill = (label: string, tone: 'success' | 'warning' | 'neutral') => {
    if (tone === 'success') {
      return (
        <span className="inline-flex items-center gap-1 rounded-full bg-[#E3F3EB] px-2.5 py-0.5 text-[11px] font-bold text-[#126548]">
          <span className="h-1.5 w-1.5 rounded-full bg-[#126548]" />
          {label}
        </span>
      );
    }
    if (tone === 'warning') {
      return (
        <span className="inline-flex items-center rounded-full bg-[#FFF0E5] px-2.5 py-0.5 text-[11px] font-bold text-[#853312]">
          {label}
        </span>
      );
    }
    return (
      <span className="inline-flex items-center rounded-full bg-[#EDF1ED] px-2.5 py-0.5 text-[11px] font-bold text-[#52645F]">
        {label}
      </span>
    );
  };

  const renderTripRows = (trips: ActiveTripSummary[]) =>
    trips.map((trip) => {
      const isYours =
        (profile?.assignedBusId && profile.assignedBusId === trip.busId) ||
        (profile?.assignedRouteId && profile.assignedRouteId === trip.routeId);
      const sub = `${formatDirectionLabel(trip.direction)} • ${
        trip.upcomingStopName ? `Next · ${trip.upcomingStopName}` : 'In progress'
      }`;
      return renderBusRow(
        `trip-${trip.tripId}`,
        trip.busNumber,
        trip.routeName,
        sub,
        isYours ? 'Yours' : null,
        liveBadgePill('Live', 'success'),
        () => handleOpenTrip(trip),
      );
    });

  const renderCampusBusRows = (buses: CampusBusOverview[]) =>
    buses.map((bus) => {
      const liveTrip = activeTrips.find((t) => t.busId === bus.busId) || null;
      const endedTrip = !liveTrip ? recentlyEndedForBus(bus.busId) : null;
      const isYours = profile?.assignedBusId === bus.busId;
      const routeTitle = bus.assignedRouteName?.trim() || 'No route assigned';
      const isActiveVehicle = !bus.status || ['active', 'on_trip'].includes(bus.status.toLowerCase());

      let badge: React.ReactNode;
      if (liveTrip) {
        badge =
          liveTrip.health === 'interrupted' || liveTrip.health === 'offline'
            ? liveBadgePill('GPS paused', 'warning')
            : liveBadgePill('Live', 'success');
      } else if (endedTrip) {
        badge = liveBadgePill('Ended', 'neutral');
      } else if (!isActiveVehicle) {
        badge = liveBadgePill('Inactive', 'neutral');
      } else {
        badge = liveBadgePill('Ready', 'neutral');
      }

      return renderBusRow(
        `bus-${bus.busId}`,
        bus.busNumber,
        routeTitle,
        `${bus.stops.length} stops`,
        isYours ? 'Yours' : null,
        badge,
        bus.stops.length > 0 || liveTrip
          ? () => (liveTrip ? handleOpenTrip(liveTrip) : handleOpenCampusBus(bus))
          : undefined,
      );
    });

  const renderRouteRows = (routes: RouteSummary[]) =>
    routes.map((route) => {
      const liveTrip = activeTrips.find((t) => t.routeId === route.id) || null;
      const isYours = profile?.assignedRouteId === route.id;
      const busNames = campusBuses
        .filter((b) => b.assignedRouteId === route.id)
        .map((b) => b.busNumber);
      const sub =
        busNames.length > 0
          ? `${route.stops.length} stops · ${busNames.join(', ')}`
          : `${route.stops.length} stops`;
      const badge = liveTrip
        ? liveBadgePill('Live', 'success')
        : liveBadgePill(`v${route.version}`, 'neutral');

      return renderBusRow(
        `route-${route.id}`,
        null,
        route.name,
        sub,
        isYours ? 'Yours' : null,
        badge,
        () => (liveTrip ? handleOpenTrip(liveTrip) : handleOpenRoute(route)),
      );
    });

  const liveCount = activeTrips.length;
  const endedCount = recentlyEndedTrips.length;

  return (
    <div className="space-y-3.5 px-4 py-4">
      {/* Header Row */}
      <div className="flex items-center justify-between gap-2">
        <h1 className="text-[26px] font-extrabold tracking-tight text-[#162F2B]">
          Campus buses
        </h1>
        <div className="flex items-center gap-2">
          <button
            type="button"
            onClick={handleRefresh}
            disabled={refreshing}
            className="flex h-8 w-8 items-center justify-center rounded-full border border-[#DFE4DE] bg-white text-[#162F2B] hover:bg-[#F3F5F2] disabled:opacity-50"
            title="Refresh buses and routes"
            aria-label="Refresh buses and routes"
          >
            <RefreshCw className={cn('h-3.5 w-3.5', refreshing && 'animate-spin')} />
          </button>
          <span className="rounded-full bg-[#E3F3EB] px-2.5 py-1 text-[11px] font-bold uppercase tracking-wide text-[#126548]">
            {userRole === ROLES.STAFF ? 'STAFF' : 'STUDENT'}
          </span>
        </div>
      </div>

      {hasAssignment && renderAssignedHero()}

      {/* Search Bar */}
      <div className="flex items-center rounded-[13px] bg-[#F3F5F2] px-3">
        <Search className="h-5 w-5 shrink-0 text-[#162F2B]" />
        <input
          type="text"
          value={searchQuery}
          onChange={(e) => setSearchQuery(e.target.value)}
          placeholder="Search bus number or route name"
          className="w-full bg-transparent px-2.5 py-3 text-sm text-[#162F2B] placeholder:text-[#52645F] outline-none"
        />
        {searchQuery && (
          <button
            type="button"
            onClick={() => setSearchQuery('')}
            aria-label="Clear search"
            className="rounded-full p-1 text-[#162F2B] hover:bg-black/5"
          >
            <X className="h-4 w-4" />
          </button>
        )}
      </div>

      {/* Segmented Switch with smooth animated pill */}
      <div className="grid grid-cols-3 rounded-[13px] bg-[#EEF1ED] p-1">
        {(
          [
            { id: 'all', label: 'All' },
            { id: 'liveOnly', label: `Live (${liveCount})` },
            { id: 'routesOnly', label: `Routes (${totalRoutesCount})` },
          ] as const
        ).map((tab) => {
          const active = section === tab.id;
          return (
            <button
              key={tab.id}
              type="button"
              onClick={() => setSection(tab.id)}
              className={cn(
                'relative min-h-[40px] rounded-[10px] px-2 text-[13px] transition-colors duration-150',
                active ? 'font-bold text-[#162F2B]' : 'font-semibold text-[#52645F]',
              )}
            >
              {active && (
                <motion.span
                  layoutId="skh-home-segment-pill"
                  className="absolute inset-0 rounded-[10px] bg-white shadow-sm"
                  transition={{ type: 'spring', stiffness: 500, damping: 36 }}
                />
              )}
              <span className="relative z-10">{tab.label}</span>
            </button>
          );
        })}
      </div>

      {/* Content */}
      {isLoading && liveCount === 0 && campusBuses.length === 0 && campusRoutes.length === 0 ? (
        <div className="space-y-3 animate-pulse">
          <div className="h-44 rounded-[20px] bg-[#E8ECE8]" />
          <div className="h-16 rounded-xl bg-[#F3F5F2]" />
          <div className="h-16 rounded-xl bg-[#F3F5F2]" />
        </div>
      ) : loadError && liveCount === 0 && campusBuses.length === 0 && campusRoutes.length === 0 ? (
        <div className="rounded-2xl border border-red-200 bg-red-50 px-4 py-8 text-center">
          <p className="text-sm font-bold text-red-800">Unable to Load Buses</p>
          <p className="mt-1 text-xs text-red-700">{loadError}</p>
          <button
            type="button"
            onClick={handleRefresh}
            className="mt-4 rounded-xl bg-[#162F2B] px-4 py-2 text-xs font-bold text-white"
          >
            Retry
          </button>
        </div>
      ) : section === 'all' && !isSearching ? (
        <div>
          <button
            type="button"
            onClick={() => setSection('liveOnly')}
            className="flex min-h-[65px] w-full items-center gap-3 border-b border-[#DFE4DE] py-3 text-left"
          >
            <div className="flex h-[42px] w-[42px] shrink-0 items-center justify-center rounded-xl bg-[#EDF1ED] text-[#162F2B]">
              <Bus className="h-5 w-5" />
            </div>
            <div className="min-w-0 flex-1">
              <p className="text-[15.5px] font-bold text-[#162F2B]">Live buses</p>
              <p className="text-[13px] text-[#52645F]">
                {liveCount > 0
                  ? `${liveCount} live`
                  : endedCount > 0
                    ? `${endedCount} recently ended`
                    : 'None active'}
              </p>
            </div>
            {liveCount > 0
              ? liveBadgePill(`${liveCount} live`, 'success')
              : endedCount > 0
                ? liveBadgePill('Ended', 'neutral')
                : null}
            <ChevronRight className="h-4 w-4 text-[#52645F]" />
          </button>

          <button
            type="button"
            onClick={() => setSection('routesOnly')}
            className="flex min-h-[65px] w-full items-center gap-3 py-3 text-left"
          >
            <div className="flex h-[42px] w-[42px] shrink-0 items-center justify-center rounded-xl bg-[#EDF1ED] text-[#162F2B]">
              <RouteIcon className="h-5 w-5" />
            </div>
            <div className="min-w-0 flex-1">
              <p className="text-[15.5px] font-bold text-[#162F2B]">Campus routes</p>
              <p className="text-[13px] text-[#52645F]">
                {totalRoutesCount} routes &middot; {campusBuses.length} buses
              </p>
            </div>
            <ChevronRight className="h-4 w-4 text-[#52645F]" />
          </button>
        </div>
      ) : section === 'all' && isSearching ? (
        <div className="space-y-4">
          {filteredActiveTrips.length === 0 &&
          filteredCampusBuses.length === 0 &&
          filteredCampusRoutes.length === 0 ? (
            <div className="rounded-2xl border border-[#DFE4DE] py-10 text-center">
              <p className="text-sm font-bold text-[#162F2B]">No Matching Buses</p>
              <p className="mt-1 text-xs text-[#52645F]">
                Try a different bus number or route name.
              </p>
            </div>
          ) : (
            <>
              {filteredActiveTrips.length > 0 && (
                <div>
                  <div className="mb-1 flex items-center justify-between">
                    <h2 className="text-[17px] font-bold text-[#162F2B]">Active Campus Buses</h2>
                    {liveBadgePill(`${filteredActiveTrips.length} live`, 'success')}
                  </div>
                  {renderTripRows(filteredActiveTrips)}
                </div>
              )}
              {filteredCampusBuses.length > 0 && (
                <div>
                  <div className="mb-1 flex items-center justify-between">
                    <h2 className="text-[17px] font-bold text-[#162F2B]">
                      Campus Buses &amp; Routes
                    </h2>
                    {liveBadgePill(`${filteredCampusBuses.length} buses`, 'success')}
                  </div>
                  {renderCampusBusRows(filteredCampusBuses)}
                </div>
              )}
              {filteredCampusRoutes.length > 0 && (
                <div>
                  <div className="mb-1 flex items-center justify-between">
                    <h2 className="text-[17px] font-bold text-[#162F2B]">All Campus Routes</h2>
                    {liveBadgePill(`${filteredCampusRoutes.length} routes`, 'neutral')}
                  </div>
                  {renderRouteRows(filteredCampusRoutes)}
                </div>
              )}
            </>
          )}
        </div>
      ) : section === 'liveOnly' ? (
        <div className="space-y-4">
          {filteredActiveTrips.length === 0 && recentlyEndedTrips.length === 0 ? (
            <div className="rounded-2xl border border-[#DFE4DE] bg-[#F3F5F2]/50 px-4 py-10 text-center">
              <p className="text-sm font-bold text-[#162F2B]">
                {isSearching ? 'No Matching Active Buses' : 'No Active Trips Right Now'}
              </p>
              <p className="mt-1 text-xs text-[#52645F]">
                {isSearching
                  ? 'Try another bus number or route name.'
                  : 'Buses appear here as soon as a driver starts a daily trip.'}
              </p>
              {assignedRoute && (
                <button
                  type="button"
                  onClick={handlePreviewAssigned}
                  className="mt-4 rounded-xl bg-[#F7C948] px-4 py-2 text-xs font-extrabold text-[#162F2B]"
                >
                  View Assigned Route Stops
                </button>
              )}
            </div>
          ) : (
            <>
              {filteredActiveTrips.length > 0 && (
                <div>
                  <div className="mb-1 flex items-center justify-between">
                    <h2 className="text-[17px] font-bold text-[#162F2B]">Live Buses</h2>
                    {liveBadgePill(`${liveCount} live`, 'success')}
                  </div>
                  {renderTripRows(filteredActiveTrips)}
                </div>
              )}
              {recentlyEndedTrips.length > 0 && (
                <div>
                  <div className="mb-1 flex items-center justify-between">
                    <h2 className="text-[17px] font-bold text-[#162F2B]">Ended</h2>
                    {liveBadgePill(`${recentlyEndedTrips.length} ended`, 'neutral')}
                  </div>
                  {recentlyEndedTrips.map((ended) =>
                    renderBusRow(
                      `ended-${ended.tripId}`,
                      ended.busNumber,
                      ended.routeName,
                      `${formatDirectionLabel(ended.direction)} • Trip ended`,
                      null,
                      liveBadgePill('Ended', 'neutral'),
                      () => handleOpenTrip(ended),
                    ),
                  )}
                </div>
              )}
            </>
          )}
        </div>
      ) : (
        <div className="space-y-4">
          {filteredCampusBuses.length === 0 && filteredCampusRoutes.length === 0 ? (
            <div className="rounded-2xl border border-[#DFE4DE] py-10 text-center">
              <p className="text-sm font-bold text-[#162F2B]">No Matching Routes</p>
              <p className="mt-1 text-xs text-[#52645F]">
                Try another bus number, route name, or stop name.
              </p>
            </div>
          ) : (
            <>
              {filteredCampusBuses.length > 0 && (
                <div>
                  <div className="mb-1 flex items-center justify-between">
                    <h2 className="text-[17px] font-bold text-[#162F2B]">
                      Campus Buses &amp; Routes
                    </h2>
                    {liveBadgePill(`${filteredCampusBuses.length} buses`, 'success')}
                  </div>
                  {renderCampusBusRows(filteredCampusBuses)}
                </div>
              )}
              {filteredCampusRoutes.length > 0 && (
                <div>
                  <div className="mb-1 flex items-center justify-between">
                    <h2 className="text-[17px] font-bold text-[#162F2B]">All Campus Routes</h2>
                    {liveBadgePill(`${filteredCampusRoutes.length} routes`, 'neutral')}
                  </div>
                  {renderRouteRows(filteredCampusRoutes)}
                </div>
              )}
            </>
          )}
        </div>
      )}
    </div>
  );
}
