import { useEffect, useMemo, useRef, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { motion } from 'framer-motion';
import { MapContainer, Marker, Polyline, TileLayer, useMap } from 'react-leaflet';
import L from 'leaflet';
import 'leaflet/dist/leaflet.css';
import { Crosshair, Eye, Flag, LocateOff, MapPin } from 'lucide-react';
import { useRiderPortal } from '@/hooks/useRiderPortal';
import {
  computeStopRailStates,
  formatDirectionLabel,
  isCollegeStopName,
  type StopStatus,
} from '@/lib/riderFirebase';
import {
  collegeLogoIcon,
  DEFAULT_COLLEGE_COORDS,
} from '@/lib/collegeMarker';
import { cn } from '@/lib/utils';

type DetailTab = 'map' | 'stops';

function MapCameraSync({
  center,
  recenterSignal,
  followLive,
}: {
  center: [number, number];
  recenterSignal: number;
  followLive: boolean;
}) {
  const map = useMap();
  const initializedRef = useRef(false);
  const lastCenterRef = useRef<string>('');

  useEffect(() => {
    const key = `${center[0].toFixed(5)},${center[1].toFixed(5)}`;
    if (!initializedRef.current) {
      initializedRef.current = true;
      lastCenterRef.current = key;
      map.setView(center, 14.5);
      return;
    }
    if (recenterSignal > 0) {
      lastCenterRef.current = key;
      map.flyTo(center, 15.5, { animate: true, duration: 0.7 });
      return;
    }
    if (followLive && key !== lastCenterRef.current) {
      lastCenterRef.current = key;
      map.panTo(center, { animate: true, duration: 0.85, easeLinearity: 0.25 });
    }
  }, [map, center, recenterSignal, followLive]);

  return null;
}

function createStopDivIcon(
  seq: number,
  options: { isAssigned: boolean; isSelected: boolean; isFirst: boolean; isLast: boolean; isNext: boolean },
) {
  let fill = '#ffffff';
  if (options.isAssigned || options.isSelected) fill = '#A63F1C';
  else if (options.isLast) fill = '#D49B24';
  else if (options.isFirst) fill = '#162F2B';
  else if (options.isNext) fill = '#F7C948';

  const fg = fill === '#ffffff' || fill === '#F7C948' ? '#162F2B' : '#ffffff';
  const size = options.isSelected ? 34 : 28;
  const border = options.isSelected ? '3px solid #F7C948' : '2px solid #162F2B';

  return L.divIcon({
    html: `<div style="width:${size}px;height:${size}px;border-radius:999px;background:${fill};border:${border};color:${fg};font-size:11px;font-weight:800;display:flex;align-items:center;justify-content:center;box-shadow:0 2px 6px rgba(0,0,0,0.22);">${seq}</div>`,
    className: 'skh-stop-pin',
    iconSize: [size, size],
    iconAnchor: [size / 2, size / 2],
  });
}

function createBusSymbolIcon(busNumber: string, heading: number, isMoving: boolean) {
  const arrow = isMoving
    ? `<div style="position:absolute;top:-6px;left:50%;transform:translateX(-50%) rotate(${heading}deg);width:12px;height:12px;display:flex;align-items:center;justify-content:center;"><div style="width:0;height:0;border-left:5px solid transparent;border-right:5px solid transparent;border-bottom:8px solid #162F2B;"></div></div>`
    : '';
  const pulse = isMoving
    ? `<div style="position:absolute;inset:-4px;border-radius:999px;background:rgba(247,201,72,0.38);" class="animate-ping"></div>`
    : '';
  return L.divIcon({
    html: `
      <div style="display:flex;flex-direction:column;align-items:center;position:relative;">
        <div style="position:relative;width:44px;height:44px;border-radius:999px;background:rgba(247,201,72,0.28);display:flex;align-items:center;justify-content:center;">
          ${pulse}
          ${arrow}
          <div style="position:relative;z-index:2;width:36px;height:36px;border-radius:999px;background:#F7C948;border:2.5px solid #162F2B;padding:4px;box-shadow:0 3px 10px rgba(0,0,0,0.3);display:flex;align-items:center;justify-content:center;">
            <img src="/bus-icon.png" alt="Bus" style="width:100%;height:100%;object-fit:contain;" />
          </div>
        </div>
        <div style="margin-top:2px;background:#162F2B;color:#F7C948;border:1px solid #ffffff;border-radius:8px;padding:1px 6px;font-size:10px;font-weight:800;white-space:nowrap;">${busNumber}</div>
      </div>
    `,
    className: 'skh-live-bus-pin',
    iconSize: [86, 68],
    iconAnchor: [43, 24],
  });
}

function statusDisplayLabel(status: StopStatus): string {
  switch (status) {
    case 'COVERED':
      return 'Covered';
    case 'ARRIVING':
      return 'Next Stop';
    case 'AT_STOP':
      return 'At Stop';
    case 'MISSED':
      return 'Skipped';
    case 'DESTINATION':
      return 'College';
    default:
      return 'Upcoming';
  }
}

export function RiderTrackingTab() {
  const navigate = useNavigate();
  const {
    profile,
    assignedRoute,
    previewedBus,
    selectedTrip,
    routePolyline,
    liveTelemetry,
    timeline,
    hasLiveStopTimeline,
    hasVisibleLiveBusPosition,
    visibleBusPoint,
    highlightedStopId,
    manualSelectedStopId,
    selectedStopDetail,
    nextStopItem,
    selectStopManually,
    clearManualStopSelection,
  } = useRiderPortal();

  const [activeTab, setActiveTab] = useState<DetailTab>('map');
  const [recenterSignal, setRecenterSignal] = useState(0);

  const hasAnyRoute = Boolean(selectedTrip || timeline.length > 0);
  const isEnded = selectedTrip?.health === 'ended' || liveTelemetry?.health === 'ended';
  const showBus = hasVisibleLiveBusPosition;

  const title = selectedTrip
    ? `Bus ${selectedTrip.busNumber}`
    : previewedBus
      ? `Bus ${previewedBus.busNumber}`
      : assignedRoute?.name || 'Route preview';
  const subtitle = selectedTrip
    ? `${selectedTrip.routeName} • ${formatDirectionLabel(selectedTrip.direction)}`
    : previewedBus?.assignedRouteName || assignedRoute?.name || 'Route preview';

  const collegeCoords = useMemo<[number, number]>(() => {
    const collegeStop = timeline.find(
      (t) =>
        isCollegeStopName(t.stop.name) &&
        !(t.stop.latitude === 0 && t.stop.longitude === 0),
    );
    if (collegeStop) return [collegeStop.stop.latitude, collegeStop.stop.longitude];
    if (
      profile?.schoolLatitude &&
      profile?.schoolLongitude &&
      !(profile.schoolLatitude === 0 && profile.schoolLongitude === 0)
    ) {
      return [profile.schoolLatitude, profile.schoolLongitude];
    }
    return DEFAULT_COLLEGE_COORDS;
  }, [timeline, profile]);

  const collegeStopIdx = timeline.findIndex((t) => isCollegeStopName(t.stop.name));

  const mapCenter = useMemo<[number, number]>(() => {
    if (visibleBusPoint) {
      return [visibleBusPoint.latitude, visibleBusPoint.longitude];
    }
    if (selectedStopDetail && selectedStopDetail.stop.latitude !== 0) {
      return [selectedStopDetail.stop.latitude, selectedStopDetail.stop.longitude];
    }
    if (timeline.length > 0 && timeline[0].stop.latitude !== 0) {
      return [timeline[0].stop.latitude, timeline[0].stop.longitude];
    }
    if (routePolyline.length > 0) return routePolyline[0];
    return collegeCoords;
  }, [visibleBusPoint, selectedStopDetail, timeline, routePolyline, collegeCoords]);

  const polylinePositions = useMemo<[number, number][]>(() => {
    if (routePolyline.length >= 2) return routePolyline;
    return timeline
      .filter((i) => !(i.stop.latitude === 0 && i.stop.longitude === 0))
      .map((i) => [i.stop.latitude, i.stop.longitude]);
  }, [routePolyline, timeline]);

  const busIcon = useMemo(() => {
    if (!visibleBusPoint || !selectedTrip) return null;
    return createBusSymbolIcon(
      selectedTrip.busNumber,
      visibleBusPoint.heading,
      visibleBusPoint.speedKmh > 1,
    );
  }, [visibleBusPoint, selectedTrip]);

  if (!hasAnyRoute) {
    return (
      <div className="px-4 py-8">
        <div className="rounded-2xl border border-[#DFE4DE] bg-[#F3F5F2]/60 px-5 py-10 text-center">
          <MapPin className="mx-auto mb-3 h-9 w-9 text-[#52645F]" />
          <h2 className="text-base font-bold text-[#162F2B]">No Trip Selected</h2>
          <p className="mt-1 text-xs text-[#52645F]">
            Select a bus or route on Home to track live GPS and stop progress.
          </p>
          <button
            type="button"
            onClick={() => navigate('/rider')}
            className="mt-4 rounded-xl bg-[#F7C948] px-4 py-2 text-xs font-extrabold text-[#162F2B]"
          >
            Go to Home
          </button>
        </div>
      </div>
    );
  }

  let headerBadge: React.ReactNode;
  if (!selectedTrip) {
    headerBadge = (
      <span className="rounded-full bg-[#EDF1ED] px-2.5 py-1 text-[11px] font-bold text-[#52645F]">
        Route preview
      </span>
    );
  } else if (isEnded) {
    headerBadge = (
      <span className="inline-flex items-center gap-1 rounded-full bg-[#EDF1ED] px-2.5 py-1 text-[11px] font-bold text-[#52645F]">
        <Flag className="h-3 w-3" />
        Ended
      </span>
    );
  } else if (showBus) {
    const spd = Math.round(liveTelemetry?.speedKmh ?? selectedTrip.speedKmh);
    headerBadge = (
      <span className="inline-flex items-center gap-1.5 rounded-full bg-[#E3F3EB] px-2.5 py-1 text-[11px] font-bold text-[#126548]">
        <span className="h-2 w-2 rounded-full bg-[#126548]" />
        {spd} km/h &middot; Live
      </span>
    );
  } else {
    headerBadge = (
      <span className="inline-flex items-center gap-1 rounded-full bg-[#FFF0E5] px-2.5 py-1 text-[11px] font-bold text-[#853312]">
        <LocateOff className="h-3 w-3" />
        GPS paused
      </span>
    );
  }

  const nextStopLabel = isEnded
    ? 'Trip status'
    : !selectedTrip
      ? 'First stop'
      : (hasLiveStopTimeline
          ? nextStopItem?.stop.name
          : selectedTrip.upcomingStopName || nextStopItem?.stop.name)
        ? 'Next stop'
        : 'Current stop';

  const nextStopValue = isEnded
    ? 'Ended • Bus is inactive'
    : !selectedTrip
      ? timeline[0]?.stop.name || '—'
      : (hasLiveStopTimeline
          ? nextStopItem?.stop.name || selectedTrip.upcomingStopName
          : selectedTrip.upcomingStopName || nextStopItem?.stop.name) ||
        selectedTrip.currentStopName ||
        timeline[timeline.length - 1]?.stop.name ||
        '—';

  const assignedItem = timeline.find((t) => t.isAssignedStop) || null;
  const isLiveTrip = Boolean(selectedTrip && !isEnded);
  const railStates = computeStopRailStates(timeline, isLiveTrip);
  const isManual = Boolean(
    selectedStopDetail && manualSelectedStopId === selectedStopDetail.stop.stopId,
  );

  const fmtClock = (dt?: Date | null) => {
    if (!dt) return '';
    return dt.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', hour12: false });
  };

  return (
    <div className="space-y-3.5 px-4 py-4">
      {/* Header */}
      <div className="flex items-start justify-between gap-2">
        <div className="min-w-0">
          <h1 className="truncate text-[25px] font-extrabold leading-tight tracking-tight text-[#162F2B]">
            {title}
          </h1>
          <p className="mt-0.5 truncate text-[13px] text-[#52645F]">{subtitle}</p>
        </div>
        <div className="shrink-0 pt-1">{headerBadge}</div>
      </div>

      {/* Map | Stops Toggle with smooth spring pill */}
      <div className="grid grid-cols-2 rounded-[13px] bg-[#EEF1ED] p-1">
        <button
          type="button"
          onClick={() => setActiveTab('map')}
          className={cn(
            'relative min-h-[40px] rounded-[10px] text-[13.5px] transition-colors duration-150',
            activeTab === 'map' ? 'font-bold text-[#162F2B]' : 'font-semibold text-[#52645F]',
          )}
        >
          {activeTab === 'map' && (
            <motion.span
              layoutId="skh-tracking-segment-pill"
              className="absolute inset-0 rounded-[10px] bg-white shadow-sm"
              transition={{ type: 'spring', stiffness: 500, damping: 36 }}
            />
          )}
          <span className="relative z-10">Map</span>
        </button>
        <button
          type="button"
          onClick={() => setActiveTab('stops')}
          className={cn(
            'relative min-h-[40px] rounded-[10px] text-[13.5px] transition-colors duration-150',
            activeTab === 'stops' ? 'font-bold text-[#162F2B]' : 'font-semibold text-[#52645F]',
          )}
        >
          {activeTab === 'stops' && (
            <motion.span
              layoutId="skh-tracking-segment-pill"
              className="absolute inset-0 rounded-[10px] bg-white shadow-sm"
              transition={{ type: 'spring', stiffness: 500, damping: 36 }}
            />
          )}
          <span className="relative z-10">Stops ({timeline.length})</span>
        </button>
      </div>

      {activeTab === 'map' ? (
        <div className="space-y-3">
          {selectedTrip && !isEnded && !showBus && (
            <div className="flex items-center gap-2.5 rounded-xl bg-[#FFF0E5] px-3.5 py-2.5 text-xs font-semibold text-[#853312]">
              <LocateOff className="h-4 w-4 shrink-0" />
              <span>GPS paused — waiting for live signal.</span>
            </div>
          )}

          {/* Live Map */}
          <div className="relative h-[250px] sm:h-[310px] w-full overflow-hidden rounded-2xl border border-[#DFE4DE]">
            <MapContainer
              center={mapCenter}
              zoom={14.5}
              style={{ width: '100%', height: '100%' }}
              zoomControl={true}
            >
              <TileLayer
                url="https://mt1.google.com/vt/lyrs=m&x={x}&y={y}&z={z}"
                attribution="&copy; Google Maps"
              />
              <MapCameraSync
                center={mapCenter}
                recenterSignal={recenterSignal}
                followLive={Boolean(showBus && visibleBusPoint)}
              />

              {polylinePositions.length >= 2 && (
                <Polyline positions={polylinePositions} pathOptions={{ color: '#162F2B', weight: 5 }} />
              )}

              {timeline.map((item, idx) => {
                if (idx === collegeStopIdx) return null;
                if (item.stop.latitude === 0 && item.stop.longitude === 0) return null;
                return (
                  <Marker
                    key={`${item.stop.stopId}-${idx}`}
                    position={[item.stop.latitude, item.stop.longitude]}
                    icon={createStopDivIcon(item.travelSequence, {
                      isAssigned: Boolean(item.isAssignedStop),
                      isSelected: item.stop.stopId === highlightedStopId,
                      isFirst: idx === 0,
                      isLast: idx === timeline.length - 1,
                      isNext: item.stop.stopId === nextStopItem?.stop.stopId,
                    })}
                    eventHandlers={{
                      click: () => selectStopManually(item.stop.stopId),
                    }}
                  />
                );
              })}

              {/* Sapkal Campus Logo Marker */}
              <Marker
                position={collegeCoords}
                icon={collegeLogoIcon}
                eventHandlers={
                  collegeStopIdx >= 0
                    ? { click: () => selectStopManually(timeline[collegeStopIdx].stop.stopId) }
                    : undefined
                }
              />

              {/* Moving Bus Marker */}
              {showBus && visibleBusPoint && busIcon && (
                <Marker
                  position={[visibleBusPoint.latitude, visibleBusPoint.longitude]}
                  icon={busIcon}
                  zIndexOffset={500}
                />
              )}
            </MapContainer>

            <button
              type="button"
              onClick={() => setRecenterSignal((n) => n + 1)}
              className="absolute right-2.5 top-2.5 z-[400] flex h-9 w-9 items-center justify-center rounded-full bg-white text-[#162F2B] shadow-md hover:bg-[#F3F5F2]"
              title="Recenter map"
              aria-label="Recenter map"
            >
              <Crosshair className="h-4 w-4" />
            </button>
          </div>

          {/* Legend */}
          <div className="flex flex-wrap items-center gap-x-3 gap-y-1.5 text-[11px]">
            <span className="inline-flex items-center gap-1.5 font-bold text-[#162F2B]">
              <span className="flex h-4 w-4 items-center justify-center rounded-full border border-[#162F2B] bg-[#F7C948] p-0.5">
                <img src="/bus-icon.png" alt="" className="h-full w-full object-contain" />
              </span>
              Bus
            </span>
            <span className="inline-flex items-center gap-1 font-semibold text-[#52645F]">
              <span className="h-2.5 w-2.5 rounded-full bg-[#162F2B]" />
              Start
            </span>
            <span className="inline-flex items-center gap-1 font-semibold text-[#52645F]">
              <span className="h-2.5 w-2.5 rounded-full bg-[#F7C948]" />
              Next
            </span>
            <span className="inline-flex items-center gap-1 font-semibold text-[#52645F]">
              <span className="h-2.5 w-2.5 rounded-full bg-[#A63F1C]" />
              Your Stop
            </span>
            <span className="inline-flex items-center gap-1.5 font-bold text-[#162F2B]">
              <img
                src="/college-logo.png"
                alt=""
                className="h-4 w-4 rounded-full border border-[#126548] bg-white object-contain"
              />
              College
            </span>
          </div>

          {/* Next Stop Callout */}
          <div>
            <p className="text-sm font-bold text-[#52645F]">{nextStopLabel}</p>
            <p className="mt-0.5 text-[22px] font-extrabold leading-tight tracking-tight text-[#162F2B]">
              {nextStopValue}
            </p>
          </div>

          {assignedItem && (
            <div className="flex items-center gap-2 rounded-xl bg-[#EDF5F0] px-3.5 py-2.5 text-xs font-semibold text-[#20513E]">
              <MapPin className="h-4 w-4 shrink-0" />
              <span>Your Stop: {assignedItem.stop.name}</span>
            </div>
          )}
        </div>
      ) : (
        /* Vertical Stop Timeline Rail with Moving Bus Symbol */
        <div className="space-y-3">
          {selectedStopDetail && (
            <div className="flex items-center justify-between gap-2 rounded-xl bg-[#EDF5F0] px-3.5 py-2.5 text-xs font-semibold text-[#20513E]">
              <div className="flex items-center gap-2 min-w-0">
                {isManual ? (
                  <Eye className="h-4 w-4 shrink-0" />
                ) : (
                  <MapPin className="h-4 w-4 shrink-0" />
                )}
                <span className="truncate">
                  {isManual
                    ? `Selected Stop (View Only): ${selectedStopDetail.stop.name}`
                    : `Assigned Stop: ${selectedStopDetail.stop.name}`}
                </span>
              </div>
              {isManual && (
                <button
                  type="button"
                  onClick={clearManualStopSelection}
                  className="shrink-0 font-extrabold text-[#126548] underline"
                >
                  Reset
                </button>
              )}
            </div>
          )}

          {timeline.length === 0 ? (
            <p className="py-6 text-center text-sm text-[#52645F]">
              Stop progression will appear once the trip initializes.
            </p>
          ) : (
            <div className="space-y-1">
              {timeline.map((item, idx) => {
                const isFirst = idx === 0;
                const isLast = idx === timeline.length - 1;
                const rail = railStates[idx] || {
                  topLineActive: false,
                  bottomLineActive: false,
                  busAtNode: false,
                  busOnIncomingSegment: false,
                };
                const isHighlighted = highlightedStopId === item.stop.stopId;
                const isCovered = item.status === 'COVERED';
                const isNext = item.status === 'AT_STOP' || item.status === 'ARRIVING';
                const isMissed = item.status === 'MISSED';
                const isDest = item.status === 'DESTINATION';

                let dotColor = '#C1CDC7';
                if (item.isAssignedStop) dotColor = '#A63F1C';
                else if (isCovered) dotColor = '#126548';
                else if (isNext) dotColor = '#F7C948';
                else if (isMissed) dotColor = '#983414';
                else if (isDest) dotColor = '#162F2B';

                const arr = fmtClock(item.actualArrivalAt);
                const dep = fmtClock(item.actualDepartureAt);
                const times = [arr ? `Arrived ${arr}` : '', dep ? `Departed ${dep}` : '']
                  .filter(Boolean)
                  .join(' • ');
                const statusText = statusDisplayLabel(item.status);
                const subText = times ? `${statusText} • ${times}` : statusText;

                return (
                  <div key={`${item.stop.stopId}-${idx}`} className="flex items-stretch gap-2.5">
                    {/* Vertical Rail Column */}
                    <div className="flex w-8 shrink-0 flex-col items-center">
                      {/* Top segment (can hold moving bus icon between stops) */}
                      <div
                        className={cn(
                          'relative flex w-full items-center justify-center',
                          rail.busOnIncomingSegment && !isFirst ? 'min-h-[34px] flex-1' : 'flex-1',
                        )}
                      >
                        {!isFirst && rail.busOnIncomingSegment ? (
                          <>
                            <div className="flex h-full w-1 flex-col">
                              <div className="flex-1 bg-[#126548]" />
                              <div className="flex-1 bg-[#E8B638]" />
                            </div>
                            <div className="absolute z-10 flex h-7 w-7 items-center justify-center rounded-full border-2 border-[#162F2B] bg-[#F7C948] p-1 shadow-sm">
                              <img src="/bus-icon.png" alt="Bus moving" className="h-full w-full object-contain" />
                            </div>
                          </>
                        ) : (
                          <div
                            className={cn(
                              'h-full',
                              isFirst
                                ? 'w-0'
                                : rail.topLineActive
                                  ? 'w-1 bg-[#126548]'
                                  : 'w-[3px] bg-[#D7DFD7]',
                            )}
                          />
                        )}
                      </div>

                      {/* Stop Node or Bus At Node */}
                      {rail.busAtNode ? (
                        <div className="z-10 flex h-7 w-7 shrink-0 items-center justify-center rounded-full border-2 border-[#162F2B] bg-[#F7C948] p-1 shadow-sm">
                          <img src="/bus-icon.png" alt="Bus at stop" className="h-full w-full object-contain" />
                        </div>
                      ) : (
                        <div
                          className="z-10 h-5 w-5 shrink-0 rounded-full border-[4px] border-white shadow-sm"
                          style={{
                            backgroundColor: dotColor,
                            boxShadow:
                              isNext && !item.isAssignedStop
                                ? '0 0 0 2px #926610'
                                : '0 1px 3px rgba(0,0,0,0.15)',
                          }}
                        />
                      )}

                      {/* Bottom line */}
                      <div
                        className={cn(
                          'flex-1',
                          isLast
                            ? 'w-0'
                            : rail.bottomLineActive
                              ? 'w-1 bg-[#126548]'
                              : 'w-[3px] bg-[#D7DFD7]',
                        )}
                      />
                    </div>

                    {/* Stop Content Row */}
                    <button
                      type="button"
                      onClick={() => selectStopManually(item.stop.stopId)}
                      className={cn(
                        'mb-1.5 flex min-h-[58px] flex-1 items-center justify-between gap-2 rounded-xl px-3 py-2.5 text-left transition',
                        rail.busOnIncomingSegment && !isFirst && 'mt-4',
                        item.isAssignedStop
                          ? 'bg-[#FFF3E9]'
                          : isHighlighted
                            ? 'border-2 border-[#126548] bg-white'
                            : 'hover:bg-[#F3F5F2]/70',
                      )}
                    >
                      <div className="min-w-0">
                        <p className="text-[15px] font-semibold text-[#162F2B]">
                          {item.stop.name}
                        </p>
                        <p className="mt-0.5 text-[12.5px] text-[#52645F]">{subText}</p>
                      </div>

                      {item.isAssignedStop ? (
                        <span className="shrink-0 rounded-full bg-[#FFF0EB] px-2.5 py-1 text-[11px] font-bold text-[#983414]">
                          Your Stop
                        </span>
                      ) : (
                        <span
                          className={cn(
                            'shrink-0 rounded-full px-2.5 py-1 text-[11px] font-bold',
                            isCovered
                              ? 'bg-[#E3F3EB] text-[#126548]'
                              : isNext
                                ? 'bg-[#FFF5D6] text-[#805B1A]'
                                : isDest
                                  ? 'bg-[#162F2B] text-white'
                                  : 'bg-[#EEF1ED] text-[#52645F]',
                          )}
                        >
                          {statusText}
                        </span>
                      )}
                    </button>
                  </div>
                );
              })}
            </div>
          )}
        </div>
      )}
    </div>
  );
}
