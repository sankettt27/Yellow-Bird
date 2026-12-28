import { useEffect, useRef, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { MapContainer, Marker, Polyline, Popup, TileLayer, useMap, useMapEvents } from 'react-leaflet';
import L from 'leaflet';
import 'leaflet/dist/leaflet.css';
import { Layers, Loader2, MapPin, Search, X } from 'lucide-react';
import api from '@/lib/api';
import {
  collegeLogoIcon,
  DEFAULT_COLLEGE_NAME,
  resolveCollegeCoords,
} from '@/lib/collegeMarker';
import {
  CURATED_NASHIK_LANDMARKS,
  fetchNearbyNashikLandmarks,
  getNearbyNashikLandmarks,
  type NashikLandmarkSuggestion,
  reverseLookupLandmark,
  searchNashikLandmarks,
} from '@/lib/nashikLandmarks';

export interface ManualStopDraft {
  id: string;
  name: string;
  latitude: number;
  longitude: number;
}

type MapLayerMode = 'streets' | 'satellite' | 'osm';

const TILE_URLS: Record<MapLayerMode, { label: string; url: string; attribution: string }> = {
  streets: {
    label: 'Streets',
    url: 'https://mt1.google.com/vt/lyrs=m&x={x}&y={y}&z={z}',
    attribution: '&copy; Google Maps',
  },
  satellite: {
    label: 'Satellite',
    url: 'https://mt1.google.com/vt/lyrs=y&x={x}&y={y}&z={z}',
    attribution: '&copy; Google Hybrid',
  },
  osm: {
    label: 'OSM',
    url: 'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',
    attribution: '&copy; OpenStreetMap contributors',
  },
};

interface NashikMapStopPickerProps {
  latitude: number;
  longitude: number;
  existingStops?: ManualStopDraft[];
  heightClassName?: string;
  onSelectPoint: (point: {
    latitude: number;
    longitude: number;
    suggestedName?: string;
  }) => void;
}

function isCollegeStopName(name?: string): boolean {
  const lower = (name ?? '').trim().toLowerCase();
  return (
    lower.includes('college') ||
    lower.includes('sapkal') ||
    lower.includes('campus') ||
    lower.includes('skh')
  );
}

function createPinIcon(label?: string, isSelected = false) {
  const bg = isSelected ? '#d97706' : '#111827';
  const size = isSelected ? 30 : 24;
  return L.divIcon({
    className: '',
    iconSize: [size, size],
    iconAnchor: [size / 2, size / 2],
    html: `<div style="width:${size}px;height:${size}px;border-radius:9999px;background:${bg};color:#fff;border:2px solid #fff;box-shadow:0 2px 6px rgba(0,0,0,0.35);display:flex;align-items:center;justify-content:center;font-weight:800;font-size:${isSelected ? 12 : 11}px;">${label ?? '●'}</div>`,
  });
}

function createLandmarkLabelIcon(name: string) {
  const safe = name.replace(/</g, '&lt;').replace(/>/g, '&gt;');
  return L.divIcon({
    className: '',
    iconSize: [130, 22],
    iconAnchor: [65, 11],
    html: `<div style="background:rgba(255,255,255,0.95);color:#111827;border:1px solid #f59e0b;border-radius:9999px;padding:1px 7px;font-size:10px;font-weight:700;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;max-width:130px;text-align:center;box-shadow:0 1px 4px rgba(0,0,0,0.18);cursor:pointer;">${safe}</div>`,
  });
}

function CollegeLocationMarker({
  existingStops,
  onSelectCollege,
}: {
  existingStops: ManualStopDraft[];
  onSelectCollege: (lat: number, lng: number, label: string) => void;
}) {
  const { data: settingsData } = useQuery({
    queryKey: ['admin-settings'],
    queryFn: async () => {
      const res = await api.get('/settings');
      return res.data;
    },
    staleTime: 5 * 60 * 1000,
    retry: false,
  });
  const matchedStop = existingStops.find((s) => isCollegeStopName(s.name));
  const [collegeLat, collegeLng] = matchedStop
    ? [matchedStop.latitude, matchedStop.longitude]
    : resolveCollegeCoords(
        settingsData?.school?.latitude,
        settingsData?.school?.longitude,
      );
  const schoolName = settingsData?.school?.name || DEFAULT_COLLEGE_NAME;

  return (
    <Marker
      position={[collegeLat, collegeLng]}
      icon={collegeLogoIcon}
      eventHandlers={{
        click: () => onSelectCollege(collegeLat, collegeLng, 'College Campus'),
      }}
    >
      <Popup>
        <div className="p-0.5 text-center text-xs">
          <p className="font-bold m-0">{schoolName}</p>
          <p className="text-[10px] text-gray-500 m-0">College Campus</p>
        </div>
      </Popup>
    </Marker>
  );
}

function MapCameraSync({ latitude, longitude }: { latitude: number; longitude: number }) {
  const map = useMap();
  const prevRef = useRef<string>('');
  useEffect(() => {
    const key = `${latitude.toFixed(5)},${longitude.toFixed(5)}`;
    if (prevRef.current !== key) {
      prevRef.current = key;
      map.setView([latitude, longitude], Math.max(map.getZoom(), 14), { animate: true });
    }
  }, [latitude, longitude, map]);
  return null;
}

function MapClickListener({
  onClick,
}: {
  onClick: (lat: number, lng: number) => void;
}) {
  useMapEvents({
    click(e) {
      onClick(e.latlng.lat, e.latlng.lng);
    },
  });
  return null;
}

export function NashikMapStopPicker({
  latitude,
  longitude,
  existingStops = [],
  heightClassName = 'h-64',
  onSelectPoint,
}: NashikMapStopPickerProps) {
  const [query, setQuery] = useState('');
  const [layerMode, setLayerMode] = useState<MapLayerMode>('streets');
  const [suggestions, setSuggestions] = useState<NashikLandmarkSuggestion[]>(
    CURATED_NASHIK_LANDMARKS.slice(0, 10)
  );
  const [nearbySpots, setNearbySpots] = useState<NashikLandmarkSuggestion[]>(() =>
    getNearbyNashikLandmarks(latitude, longitude, 10)
  );
  const [showDropdown, setShowDropdown] = useState(false);
  const [isSearching, setIsSearching] = useState(false);
  const [isReverseGeocoding, setIsReverseGeocoding] = useState(false);
  const timerRef = useRef<ReturnType<typeof setTimeout> | null>(null);

  useEffect(() => {
    let active = true;
    void fetchNearbyNashikLandmarks(latitude, longitude, 10).then((items) => {
      if (active) setNearbySpots(items);
    });
    return () => {
      active = false;
    };
  }, [latitude, longitude]);

  useEffect(() => {
    return () => {
      if (timerRef.current) clearTimeout(timerRef.current);
    };
  }, []);

  const handleSearchChange = (value: string) => {
    setQuery(value);
    setShowDropdown(true);
    setIsSearching(true);
    if (timerRef.current) clearTimeout(timerRef.current);
    timerRef.current = setTimeout(async () => {
      const results = await searchNashikLandmarks(value);
      setSuggestions(results);
      setIsSearching(false);
    }, 260);
  };

  const handlePickSuggestion = (item: NashikLandmarkSuggestion) => {
    setQuery(item.name);
    setShowDropdown(false);
    setIsReverseGeocoding(false);
    onSelectPoint({
      latitude: item.latitude,
      longitude: item.longitude,
      suggestedName: item.name,
    });
  };

  const handleMapClick = async (lat: number, lng: number) => {
    setShowDropdown(false);
    onSelectPoint({ latitude: lat, longitude: lng });
    setIsReverseGeocoding(true);
    const suggested = await reverseLookupLandmark(lat, lng);
    setIsReverseGeocoding(false);
    if (suggested) {
      onSelectPoint({
        latitude: lat,
        longitude: lng,
        suggestedName: suggested,
      });
    }
  };

  const polylinePoints = existingStops.map(
    (s) => [s.latitude, s.longitude] as [number, number]
  );
  const tileConfig = TILE_URLS[layerMode];

  return (
    <div className="space-y-2">
      <div className="relative">
        <Search className="w-4 h-4 text-amber-600 absolute left-3 top-1/2 -translate-y-1/2" />
        <input
          type="text"
          value={query}
          onFocus={() => setShowDropdown(true)}
          onChange={(e) => handleSearchChange(e.target.value)}
          placeholder="Search Nashik city / district landmark or stop..."
          className="w-full pl-9 pr-16 py-2 rounded-xl border border-gray-200 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-sm text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-brand-500/30 focus:border-brand-500"
        />
        <div className="absolute right-2.5 top-1/2 -translate-y-1/2 flex items-center gap-1">
          {isSearching && <Loader2 className="w-3.5 h-3.5 animate-spin text-amber-600" />}
          {query && (
            <button
              type="button"
              onClick={() => handleSearchChange('')}
              className="p-0.5 rounded hover:bg-gray-200 dark:hover:bg-gray-700 text-gray-400"
            >
              <X className="w-3.5 h-3.5" />
            </button>
          )}
        </div>

        {showDropdown && suggestions.length > 0 && (
          <div className="absolute left-0 right-0 mt-1 max-h-52 overflow-y-auto bg-white dark:bg-gray-900 border border-gray-200 dark:border-gray-700 rounded-xl shadow-xl z-[1000] divide-y divide-gray-100 dark:divide-gray-800">
            {suggestions.map((item, idx) => (
              <button
                key={`${item.name}-${idx}`}
                type="button"
                onClick={() => handlePickSuggestion(item)}
                className="w-full text-left px-3 py-2 hover:bg-amber-50 dark:hover:bg-gray-800 flex items-center justify-between gap-2"
              >
                <div className="min-w-0">
                  <div className="text-xs font-semibold text-gray-900 dark:text-white truncate flex items-center gap-1.5">
                    <MapPin className="w-3.5 h-3.5 text-amber-600 shrink-0" />
                    {item.name}
                  </div>
                  <div className="text-[11px] text-gray-500 dark:text-gray-400 truncate pl-5">
                    {item.subtitle}
                  </div>
                </div>
                {item.is_nashik_priority && (
                  <span className="shrink-0 px-2 py-0.5 rounded-full text-[10px] font-bold bg-amber-100 text-amber-800">
                    Nashik
                  </span>
                )}
              </button>
            ))}
          </div>
        )}
      </div>

      <div className={`relative w-full ${heightClassName} rounded-xl overflow-hidden border border-gray-200 dark:border-gray-700`}>
        <MapContainer
          center={[latitude, longitude]}
          zoom={14}
          style={{ width: '100%', height: '100%' }}
        >
          <TileLayer key={layerMode} attribution={tileConfig.attribution} url={tileConfig.url} />
          <MapCameraSync latitude={latitude} longitude={longitude} />
          <MapClickListener onClick={handleMapClick} />
          {polylinePoints.length >= 2 && (
            <Polyline positions={polylinePoints} color="#d97706" weight={4} opacity={0.8} />
          )}
          {nearbySpots.map((spot) => (
            <Marker
              key={`spot-${spot.name}`}
              position={[spot.latitude, spot.longitude]}
              icon={createLandmarkLabelIcon(spot.name)}
              eventHandlers={{
                click: () => handlePickSuggestion(spot),
              }}
            />
          ))}
          {existingStops.map((stop, idx) => (
            <Marker
              key={stop.id}
              position={[stop.latitude, stop.longitude]}
              icon={createPinIcon(String(idx + 1), false)}
            />
          ))}
          <CollegeLocationMarker
            existingStops={existingStops}
            onSelectCollege={(lat, lng, label) =>
              onSelectPoint({ latitude: lat, longitude: lng, suggestedName: label })
            }
          />
          <Marker
            position={[latitude, longitude]}
            icon={createPinIcon('+', true)}
          />
        </MapContainer>

        <div className="absolute top-2 right-2 z-[500] flex items-center gap-1 bg-white/95 dark:bg-gray-900/95 p-1 rounded-lg border border-gray-200 dark:border-gray-700 shadow-sm">
          <Layers className="w-3.5 h-3.5 text-amber-600 ml-1" />
          {(['streets', 'satellite', 'osm'] as MapLayerMode[]).map((mode) => (
            <button
              key={mode}
              type="button"
              onClick={() => setLayerMode(mode)}
              className={`px-2 py-0.5 rounded text-[11px] font-semibold transition-colors ${
                layerMode === mode
                  ? 'bg-gray-900 text-white dark:bg-brand-500'
                  : 'text-gray-600 dark:text-gray-300 hover:bg-gray-100 dark:hover:bg-gray-800'
              }`}
            >
              {TILE_URLS[mode].label}
            </button>
          ))}
        </div>

        <div className="pointer-events-none absolute bottom-2 left-2 z-[500] px-2.5 py-1 rounded-lg bg-white/95 dark:bg-gray-900/95 text-[11px] font-mono text-gray-700 dark:text-gray-200 border border-gray-200 dark:border-gray-700 shadow-sm">
          Pin: {latitude.toFixed(5)}, {longitude.toFixed(5)}
          {isReverseGeocoding ? ' • Finding landmark...' : ''}
        </div>
      </div>

      <div className="flex items-center gap-1.5 overflow-x-auto pb-0.5">
        <span className="text-[11px] font-semibold text-gray-500 shrink-0">Nearby Nashik spots:</span>
        {nearbySpots.slice(0, 5).map((spot) => (
          <button
            key={`chip-${spot.name}`}
            type="button"
            onClick={() => handlePickSuggestion(spot)}
            className="shrink-0 px-2.5 py-1 rounded-full bg-amber-50 hover:bg-amber-100 text-amber-900 border border-amber-200 text-[11px] font-semibold transition-colors"
          >
            {spot.name}
          </button>
        ))}
      </div>
    </div>
  );
}
