/**
 * Dashboard Page — APK Studio-matched animated command center with live fleet graphics.
 */

import { useEffect, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { motion } from 'framer-motion';
import {
  Bus, Users, GraduationCap, Route, Navigation, UserCog,
  TrendingUp, Activity, MapPin, School, ArrowUpRight, ArrowRight,
  Radio, Sparkles, Clock,
} from 'lucide-react';
import { useAuthStore } from '@/stores/authStore';
import { ROLES } from '@/lib/constants';
import { DEFAULT_COLLEGE_NAME } from '@/lib/collegeMarker';
import api from '@/lib/api';
import type { DashboardStats } from '@/types';

interface StatCard {
  label: string;
  value: number | string;
  icon: React.ElementType;
  color: string;
  bg: string;
  accent: string;
  liveDot?: boolean;
  change?: string;
  to: string;
}

interface ActiveTripPreview {
  id: string;
  bus_id: string;
  bus_number?: string | null;
  route_name?: string | null;
  direction?: string | null;
  speed_kmh?: number | null;
  started_at?: string | null;
}

export function DashboardPage() {
  const navigate = useNavigate();
  const { user } = useAuthStore();
  const [stats, setStats] = useState<DashboardStats | null>(null);
  const [activeTrips, setActiveTrips] = useState<ActiveTripPreview[]>([]);
  const [institutionName, setInstitutionName] = useState<string>(DEFAULT_COLLEGE_NAME);
  const [loading, setLoading] = useState(true);

  const isAdminPath = window.location.pathname.startsWith('/admin');
  const getPath = (route: string) => (isAdminPath ? `/admin${route}` : route);

  const fetchOverview = async () => {
    try {
      const [statsRes, tripsRes, settingsRes] = await Promise.allSettled([
        api.get<DashboardStats>('/dashboard/stats'),
        api.get<ActiveTripPreview[]>('/tracking/trips/active'),
        api.get('/settings'),
      ]);
      if (statsRes.status === 'fulfilled') {
        setStats(statsRes.value.data);
      }
      if (tripsRes.status === 'fulfilled' && Array.isArray(tripsRes.value.data)) {
        setActiveTrips(tripsRes.value.data);
      }
      if (settingsRes.status === 'fulfilled') {
        const name = settingsRes.value.data?.school?.name?.trim();
        if (name) setInstitutionName(name);
      }
    } catch (err) {
      console.error('Failed to fetch dashboard overview', err);
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    fetchOverview();
    const timer = setInterval(fetchOverview, 15000);
    return () => clearInterval(timer);
  }, []);

  const isSuperAdmin = user?.role === ROLES.SUPER_ADMIN;

  const statCards: StatCard[] = [
    ...(isSuperAdmin
      ? [
          {
            label: 'Total Schools',
            value: stats?.total_schools ?? 0,
            icon: School,
            color: 'text-[#A63F1C]',
            bg: 'bg-[#FFF3E9] dark:bg-amber-500/10',
            accent: 'from-[#B84A24] to-[#E8B638]',
            change: 'Multi-campus active',
            to: '/schools',
          },
        ]
      : []),
    {
      label: 'Total Buses',
      value: stats?.total_buses ?? 0,
      icon: Bus,
      color: 'text-[#A9791C] dark:text-[#F7C948]',
      bg: 'bg-[#FFF5D6] dark:bg-brand-500/15',
      accent: 'from-[#F7C948] to-[#D49B24]',
      to: '/buses',
    },
    {
      label: 'Active Buses',
      value: stats?.active_buses ?? 0,
      icon: Navigation,
      color: 'text-[#126548] dark:text-emerald-400',
      bg: 'bg-[#E3F3EB] dark:bg-emerald-500/15',
      accent: 'from-[#126548] to-emerald-400',
      liveDot: (stats?.active_buses ?? 0) > 0,
      to: '/tracking',
    },
    {
      label: 'Total Drivers',
      value: stats?.total_drivers ?? 0,
      icon: UserCog,
      color: 'text-[#35433B] dark:text-amber-300',
      bg: 'bg-[#EDF1ED] dark:bg-white/10',
      accent: 'from-[#35433B] to-[#52645F]',
      to: '/drivers',
    },
    {
      label: 'Online Drivers',
      value: stats?.online_drivers ?? 0,
      icon: Activity,
      color: 'text-[#126548] dark:text-emerald-400',
      bg: 'bg-[#E3F3EB] dark:bg-emerald-500/15',
      accent: 'from-[#126548] to-teal-400',
      liveDot: (stats?.online_drivers ?? 0) > 0,
      to: '/drivers',
    },
    {
      label: 'Students Enrolled',
      value: stats?.total_students ?? 0,
      icon: GraduationCap,
      color: 'text-[#A63F1C] dark:text-orange-400',
      bg: 'bg-[#FFF3E9] dark:bg-orange-500/15',
      accent: 'from-[#B84A24] to-[#F7C948]',
      to: '/students',
    },
    {
      label: 'Active Routes',
      value: stats?.total_routes ?? 0,
      icon: Route,
      color: 'text-[#162F2B] dark:text-brand-300',
      bg: 'bg-[#E9EFE6] dark:bg-brand-500/10',
      accent: 'from-[#162F2B] to-[#126548]',
      to: '/routes',
    },
    {
      label: "Today's Trips",
      value: stats?.today_trips ?? 0,
      icon: TrendingUp,
      color: 'text-[#A9791C] dark:text-brand-400',
      bg: 'bg-[#FFF5D6] dark:bg-brand-500/15',
      accent: 'from-[#E8B638] to-[#B84A24]',
      to: '/trips',
    },
  ];

  const totalBuses = Math.max(stats?.total_buses ?? 0, 1);
  const activeBusPct = Math.min(100, Math.round(((stats?.active_buses ?? 0) / totalBuses) * 100));
  const totalDrivers = Math.max(stats?.total_drivers ?? 0, 1);
  const onlineDriverPct = Math.min(100, Math.round(((stats?.online_drivers ?? 0) / totalDrivers) * 100));
  const runningTripsCount = Math.max(stats?.active_trips ?? 0, activeTrips.length);

  return (
    <div className="p-6 max-w-7xl mx-auto space-y-6">
      {/* Studio Hero Banner matching SKH Transit APK visual theme */}
      <motion.div
        initial={{ opacity: 0, y: 12 }}
        animate={{ opacity: 1, y: 0 }}
        transition={{ duration: 0.35, ease: [0.22, 1, 0.36, 1] }}
        className="relative overflow-hidden rounded-3xl bg-gradient-to-br from-[#FFFDF7] via-[#FFF5D6] to-[#E9EFE6] dark:from-[#162F2B] dark:via-[#1C3A34] dark:to-[#112420] border border-[#E7DFD0] dark:border-white/10 shadow-card p-6 sm:p-7"
      >
        {/* Ambient animated studio orbs */}
        <motion.div
          animate={{ scale: [1, 1.08, 1], opacity: [0.45, 0.7, 0.45] }}
          transition={{ duration: 6, repeat: Infinity, ease: 'easeInOut' }}
          className="pointer-events-none absolute -top-16 -right-12 w-64 h-64 rounded-full bg-[#F7C948]/25 dark:bg-[#F7C948]/10 blur-2xl"
        />
        <motion.div
          animate={{ y: [0, -6, 0] }}
          transition={{ duration: 5, repeat: Infinity, ease: 'easeInOut' }}
          className="pointer-events-none absolute -bottom-10 left-1/3 w-40 h-40 rounded-full bg-[#126548]/10 dark:bg-emerald-500/10 blur-xl"
        />

        <div className="relative z-10 grid grid-cols-1 lg:grid-cols-12 gap-6 items-center">
          <div className="lg:col-span-7 space-y-3.5">
            <div className="inline-flex items-center gap-2 px-3 py-1 rounded-full bg-white/80 dark:bg-white/10 border border-[#E7DFD0] dark:border-white/15 text-xs font-bold text-[#162F2B] dark:text-[#F7C948] shadow-sm">
              <Sparkles className="w-3.5 h-3.5 text-[#D49B24] dark:text-[#F7C948]" />
              <span>{institutionName}</span>
              <span className="text-[#817A6D] dark:text-white/40">•</span>
              <span className="text-[#126548] dark:text-emerald-300">SKH Transit Command</span>
            </div>

            <h1 className="text-2xl sm:text-3xl font-extrabold text-[#162F2B] dark:text-white tracking-tight">
              Welcome back, {user?.full_name}
            </h1>
            <p className="text-sm text-[#52645F] dark:text-[#DCE6DF]/80 max-w-xl leading-relaxed">
              Monitor live fleet locations, manage routes and bus stops, onboard students and staff, and replay completed journeys in real time.
            </p>

            <div className="flex flex-wrap items-center gap-2.5 pt-1">
              <button
                type="button"
                onClick={() => navigate(getPath('/tracking'))}
                className="inline-flex items-center gap-2 px-4 py-2.5 rounded-xl bg-[#162F2B] dark:bg-[#F7C948] text-white dark:text-[#162F2B] font-bold text-xs sm:text-sm shadow-sm hover:opacity-95 transition-all hover:-translate-y-0.5"
              >
                <Radio className="w-4 h-4 text-[#F7C948] dark:text-[#162F2B]" />
                Live Fleet Map
              </button>
              <button
                type="button"
                onClick={() => navigate(getPath('/routes'))}
                className="inline-flex items-center gap-2 px-4 py-2.5 rounded-xl bg-white/85 dark:bg-white/10 text-[#162F2B] dark:text-white border border-[#E7DFD0] dark:border-white/15 font-semibold text-xs sm:text-sm hover:bg-white dark:hover:bg-white/15 transition-all"
              >
                <Route className="w-4 h-4 text-[#126548] dark:text-emerald-300" />
                Routes & Stops
              </button>
              <button
                type="button"
                onClick={() => navigate(getPath('/trips'))}
                className="inline-flex items-center gap-2 px-4 py-2.5 rounded-xl bg-white/85 dark:bg-white/10 text-[#162F2B] dark:text-white border border-[#E7DFD0] dark:border-white/15 font-semibold text-xs sm:text-sm hover:bg-white dark:hover:bg-white/15 transition-all"
              >
                <Clock className="w-4 h-4 text-[#B84A24] dark:text-amber-300" />
                Trip Replay
              </button>
            </div>
          </div>

          {/* Animated Transit Route Graphic matching APK palette */}
          <div className="lg:col-span-5">
            <div className="relative rounded-2xl bg-white/80 dark:bg-black/25 border border-[#E7DFD0] dark:border-white/10 p-4 shadow-sm backdrop-blur-sm">
              <div className="flex items-center justify-between text-[11px] font-bold text-[#52645F] dark:text-[#DCE6DF]/80 mb-3">
                <span className="flex items-center gap-1.5">
                  <span className="w-2 h-2 rounded-full bg-[#126548] animate-pulse" />
                  Live Route Telemetry Flow
                </span>
                <span className="px-2 py-0.5 rounded-full bg-[#FFF5D6] dark:bg-[#F7C948]/20 text-[#805B1A] dark:text-[#F7C948]">
                  {runningTripsCount} Live
                </span>
              </div>

              {/* Animated SVG route path between Pickup Stop -> Moving Bus -> College Crest */}
              <div className="relative h-24 flex items-center justify-between px-2">
                <svg
                  viewBox="0 0 320 84"
                  className="w-full h-full overflow-visible"
                  aria-hidden="true"
                >
                  <path
                    d="M 28 54 C 95 16, 225 16, 290 50"
                    fill="none"
                    stroke="#DFE4DE"
                    strokeWidth="5"
                    strokeLinecap="round"
                  />
                  <motion.path
                    d="M 28 54 C 95 16, 225 16, 290 50"
                    fill="none"
                    stroke="url(#ybRouteGrad)"
                    strokeWidth="5"
                    strokeLinecap="round"
                    strokeDasharray="8 8"
                    animate={{ strokeDashoffset: [32, 0] }}
                    transition={{ duration: 2.2, repeat: Infinity, ease: 'linear' }}
                  />
                  <defs>
                    <linearGradient id="ybRouteGrad" x1="0%" y1="0%" x2="100%" y2="0%">
                      <stop offset="0%" stopColor="#126548" />
                      <stop offset="55%" stopColor="#F7C948" />
                      <stop offset="100%" stopColor="#B84A24" />
                    </linearGradient>
                  </defs>

                  {/* Origin stop dot */}
                  <circle cx="28" cy="54" r="7" fill="#162F2B" stroke="#FFFFFF" strokeWidth="3" />
                  {/* Mid route stop dot */}
                  <circle cx="158" cy="25" r="5.5" fill="#126548" stroke="#FFFFFF" strokeWidth="2.5" />
                  {/* College destination ring */}
                  <circle cx="290" cy="50" r="8" fill="#126548" stroke="#FFFFFF" strokeWidth="3" />
                </svg>

                {/* Gliding animated Bus emblem along route */}
                <motion.div
                  animate={{
                    x: [-92, 0, 92, 0, -92],
                    y: [8, -16, 6, -16, 8],
                  }}
                  transition={{ duration: 7.5, repeat: Infinity, ease: 'easeInOut' }}
                  className="absolute left-1/2 top-1/2 -translate-x-1/2 -translate-y-1/2 w-10 h-10 rounded-full bg-[#F7C948] border-2 border-[#162F2B] shadow-md p-1.5 flex items-center justify-center"
                >
                  <img
                    src="/bus-icon-192.png"
                    alt="Bus"
                    className="w-full h-full object-contain"
                  />
                </motion.div>

                {/* College logo crest badge at route endpoint */}
                <div className="absolute right-2 bottom-1.5 w-9 h-9 rounded-full bg-white border-2 border-[#126548] shadow-md p-1 overflow-hidden">
                  <img
                    src="/college-logo.png"
                    alt="Campus"
                    className="w-full h-full object-contain"
                  />
                </div>
              </div>

              <div className="flex items-center justify-between text-[11px] font-semibold text-[#52645F] dark:text-gray-400 pt-1">
                <span>Assigned Pickup Stops</span>
                <span className="text-[#126548] dark:text-emerald-400 font-bold">
                  {institutionName}
                </span>
              </div>
            </div>
          </div>
        </div>
      </motion.div>

      {/* Stats Grid */}
      <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-4">
        {statCards.map((card, index) => {
          const Icon = card.icon;
          return (
            <motion.div
              key={card.label}
              initial={{ opacity: 0, y: 16 }}
              animate={{ opacity: 1, y: 0 }}
              transition={{ duration: 0.28, delay: index * 0.04 }}
              whileHover={{ y: -3 }}
              onClick={() => navigate(getPath(card.to))}
              className="group relative overflow-hidden bg-white dark:bg-gray-900 rounded-2xl p-5 border border-[#E7DFD0] dark:border-gray-800 shadow-card hover:shadow-card-hover hover:border-[#F7C948]/60 transition-all duration-200 cursor-pointer"
            >
              <div className={`absolute top-0 left-0 right-0 h-1 bg-gradient-to-r ${card.accent} opacity-80`} />
              <div className="flex items-start justify-between">
                <div className={`relative w-11 h-11 rounded-xl ${card.bg} flex items-center justify-center group-hover:scale-105 transition-transform`}>
                  <Icon className={`w-5 h-5 ${card.color}`} />
                  {card.liveDot && (
                    <span className="absolute -top-1 -right-1 flex h-2.5 w-2.5">
                      <span className="animate-ping absolute inline-flex h-full w-full rounded-full bg-emerald-400 opacity-75" />
                      <span className="relative inline-flex rounded-full h-2.5 w-2.5 bg-emerald-500 border border-white" />
                    </span>
                  )}
                </div>
                <ArrowUpRight className="w-4 h-4 text-[#817A6D] opacity-40 group-hover:opacity-100 group-hover:text-[#162F2B] dark:group-hover:text-[#F7C948] transition-all" />
              </div>
              <div className="mt-4">
                {loading ? (
                  <div className="h-8 w-16 bg-stone-200 dark:bg-gray-700 rounded-lg animate-pulse" />
                ) : (
                  <p className="text-3xl font-extrabold text-[#162F2B] dark:text-white tracking-tight">
                    {card.value}
                  </p>
                )}
                <p className="text-sm font-medium text-[#52645F] dark:text-gray-400 mt-0.5">
                  {card.label}
                </p>
              </div>
              {card.change && (
                <p className="text-xs text-[#126548] dark:text-emerald-400 font-semibold mt-2">
                  {card.change}
                </p>
              )}
            </motion.div>
          );
        })}
      </div>

      {/* Live Active Trips + Fleet Readiness & Quick Actions */}
      <div className="grid grid-cols-1 lg:grid-cols-3 gap-6">
        {/* Active Trips Card */}
        <motion.div
          initial={{ opacity: 0, y: 16 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ delay: 0.25 }}
          className="lg:col-span-2 bg-white dark:bg-gray-900 rounded-2xl p-6 border border-[#E7DFD0] dark:border-gray-800 shadow-card flex flex-col"
        >
          <div className="flex items-center justify-between mb-5 pb-3 border-b border-[#EDF1ED] dark:border-gray-800">
            <div className="flex items-center gap-2.5">
              <div className="w-9 h-9 rounded-xl bg-[#E3F3EB] dark:bg-emerald-500/15 flex items-center justify-center text-[#126548] dark:text-emerald-400">
                <Navigation className="w-4 h-4" />
              </div>
              <div>
                <h3 className="text-base font-bold text-[#162F2B] dark:text-white">
                  Active Live Trips
                </h3>
                <p className="text-xs text-[#52645F] dark:text-gray-400">
                  Real-time trips running on campus routes
                </p>
              </div>
            </div>
            <span className="inline-flex items-center gap-1.5 px-3 py-1 rounded-full bg-[#E3F3EB] dark:bg-emerald-500/15 text-[#126548] dark:text-emerald-300 text-xs font-bold">
              {runningTripsCount > 0 && (
                <span className="w-2 h-2 rounded-full bg-emerald-500 animate-pulse" />
              )}
              {runningTripsCount} Running
            </span>
          </div>

          {activeTrips.length === 0 ? (
            <div className="flex-1 flex flex-col items-center justify-center py-10 text-center">
              <motion.div
                animate={{ y: [0, -5, 0] }}
                transition={{ duration: 3.2, repeat: Infinity, ease: 'easeInOut' }}
                className="w-16 h-16 rounded-2xl bg-[#FFF5D6] dark:bg-[#F7C948]/15 border border-[#F7C948]/40 flex items-center justify-center mb-4 p-2.5 shadow-sm"
              >
                <img src="/bus-icon-192.png" alt="SKH Transit" className="w-full h-full object-contain" />
              </motion.div>
              <p className="text-sm font-bold text-[#162F2B] dark:text-white">
                No active trips right now
              </p>
              <p className="text-xs text-[#52645F] dark:text-gray-400 mt-1 max-w-xs">
                When a driver starts a route from the SKH Transit mobile app, live bus cards appear here automatically.
              </p>
              <button
                type="button"
                onClick={() => navigate(getPath('/tracking'))}
                className="mt-4 inline-flex items-center gap-1.5 px-4 py-2 rounded-xl bg-[#EDF1ED] dark:bg-gray-800 text-[#162F2B] dark:text-white text-xs font-bold hover:bg-[#FFF5D6] dark:hover:bg-gray-700 transition-colors"
              >
                Open Live Map <ArrowRight className="w-3.5 h-3.5" />
              </button>
            </div>
          ) : (
            <div className="space-y-3">
              {activeTrips.map((trip) => (
                <motion.div
                  key={trip.id}
                  whileHover={{ x: 2 }}
                  onClick={() => navigate(getPath('/tracking'))}
                  className="flex items-center justify-between gap-4 p-4 rounded-2xl bg-[#FFFDF8] dark:bg-gray-800/70 border border-[#E7DFD0] dark:border-gray-700 hover:border-[#F7C948] transition-all cursor-pointer group"
                >
                  <div className="flex items-center gap-3.5 min-w-0">
                    <div className="w-11 h-11 rounded-xl bg-[#F7C948] border-2 border-[#162F2B] flex items-center justify-center p-1.5 shrink-0 shadow-sm">
                      <img src="/bus-icon-192.png" alt="Bus" className="w-full h-full object-contain" />
                    </div>
                    <div className="min-w-0">
                      <div className="flex items-center gap-2">
                        <p className="text-sm font-extrabold text-[#162F2B] dark:text-white truncate">
                          {trip.bus_number || 'Active Bus'}
                        </p>
                        <span className="px-2 py-0.5 rounded-full bg-[#E3F3EB] text-[#126548] text-[10px] font-bold">
                          LIVE • {Math.round(trip.speed_kmh ?? 0)} km/h
                        </span>
                      </div>
                      <p className="text-xs font-medium text-[#52645F] dark:text-gray-400 truncate mt-0.5">
                        {trip.route_name || 'Assigned Route'} •{' '}
                        {trip.direction === 'COLLEGE_TO_HOME' ? 'College → Home' : 'Home → College'}
                      </p>
                    </div>
                  </div>
                  <span className="inline-flex items-center gap-1 text-xs font-bold text-[#126548] dark:text-[#F7C948] shrink-0 group-hover:translate-x-0.5 transition-transform">
                    Track <ArrowRight className="w-3.5 h-3.5" />
                  </span>
                </motion.div>
              ))}
            </div>
          )}
        </motion.div>

        {/* Fleet Readiness + Quick Actions */}
        <motion.div
          initial={{ opacity: 0, y: 16 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ delay: 0.3 }}
          className="space-y-6"
        >
          {/* Animated Fleet Readiness Card */}
          <div className="bg-white dark:bg-gray-900 rounded-2xl p-5 border border-[#E7DFD0] dark:border-gray-800 shadow-card space-y-4">
            <div className="flex items-center justify-between">
              <h3 className="text-sm font-bold text-[#162F2B] dark:text-white">
                Fleet Readiness
              </h3>
              <span className="text-[11px] font-bold px-2.5 py-0.5 rounded-full bg-[#FFF5D6] dark:bg-brand-500/15 text-[#A9791C] dark:text-[#F7C948]">
                Live Status
              </span>
            </div>

            <div className="space-y-3">
              <div>
                <div className="flex justify-between text-xs font-semibold mb-1">
                  <span className="text-[#52645F] dark:text-gray-400">Active Vehicles</span>
                  <span className="text-[#162F2B] dark:text-white">
                    {stats?.active_buses ?? 0} / {stats?.total_buses ?? 0}
                  </span>
                </div>
                <div className="h-2.5 rounded-full bg-[#EDF1ED] dark:bg-gray-800 overflow-hidden">
                  <motion.div
                    initial={{ width: 0 }}
                    animate={{ width: `${activeBusPct}%` }}
                    transition={{ duration: 0.7, ease: 'easeOut' }}
                    className="h-full rounded-full bg-gradient-to-r from-[#126548] to-emerald-400"
                  />
                </div>
              </div>

              <div>
                <div className="flex justify-between text-xs font-semibold mb-1">
                  <span className="text-[#52645F] dark:text-gray-400">Online Drivers</span>
                  <span className="text-[#162F2B] dark:text-white">
                    {stats?.online_drivers ?? 0} / {stats?.total_drivers ?? 0}
                  </span>
                </div>
                <div className="h-2.5 rounded-full bg-[#EDF1ED] dark:bg-gray-800 overflow-hidden">
                  <motion.div
                    initial={{ width: 0 }}
                    animate={{ width: `${onlineDriverPct}%` }}
                    transition={{ duration: 0.7, delay: 0.1, ease: 'easeOut' }}
                    className="h-full rounded-full bg-gradient-to-r from-[#F7C948] to-[#D49B24]"
                  />
                </div>
              </div>
            </div>
          </div>

          {/* Quick Actions */}
          <div className="bg-white dark:bg-gray-900 rounded-2xl p-5 border border-[#E7DFD0] dark:border-gray-800 shadow-card">
            <div className="flex items-center justify-between mb-3.5">
              <h3 className="text-base font-bold text-[#162F2B] dark:text-white">
                Quick Actions
              </h3>
              <span className="text-[11px] font-bold px-2.5 py-0.5 rounded-full bg-[#EDF1ED] dark:bg-white/10 text-[#52645F] dark:text-gray-300">
                Shortcuts
              </span>
            </div>
            <div className="space-y-2.5">
              {[
                {
                  label: 'Add New Bus',
                  desc: 'Register a vehicle to your fleet',
                  icon: Bus,
                  color: 'text-[#A9791C] dark:text-[#F7C948]',
                  bg: 'bg-[#FFF5D6] dark:bg-brand-500/20',
                  onClick: () => navigate(getPath('/buses?new=true')),
                },
                {
                  label: 'Manage Routes',
                  desc: 'Create, edit and assign routes',
                  icon: Route,
                  color: 'text-[#126548] dark:text-emerald-400',
                  bg: 'bg-[#E3F3EB] dark:bg-emerald-500/20',
                  onClick: () => navigate(getPath('/routes')),
                },
                {
                  label: 'View Live Map',
                  desc: 'Monitor real-time GPS locations',
                  icon: MapPin,
                  color: 'text-[#B84A24] dark:text-orange-400',
                  bg: 'bg-[#FFF3E9] dark:bg-orange-500/20',
                  onClick: () => navigate(getPath('/tracking')),
                },
                {
                  label: 'Manage Drivers',
                  desc: 'View & assign bus drivers',
                  icon: Users,
                  color: 'text-[#162F2B] dark:text-amber-300',
                  bg: 'bg-[#EDF1ED] dark:bg-white/10',
                  onClick: () => navigate(getPath('/drivers')),
                },
              ].map(({ label, desc, icon: QIcon, color, bg, onClick }) => (
                <button
                  key={label}
                  type="button"
                  onClick={onClick}
                  className="w-full flex items-center justify-between p-3 rounded-xl bg-[#FFFDF8] dark:bg-gray-800/50 hover:bg-[#FFF5D6]/60 dark:hover:bg-gray-800 border border-[#E7DFD0]/70 dark:border-gray-700/60 hover:border-[#F7C948] transition-all group text-left cursor-pointer shadow-sm"
                >
                  <div className="flex items-center gap-3">
                    <div className={`w-9 h-9 rounded-lg ${bg} flex items-center justify-center flex-shrink-0 group-hover:scale-105 transition-transform`}>
                      <QIcon className={`w-4 h-4 ${color}`} />
                    </div>
                    <div>
                      <span className="text-sm font-bold text-[#162F2B] dark:text-gray-200 block group-hover:text-[#A9791C] dark:group-hover:text-[#F7C948] transition-colors">
                        {label}
                      </span>
                      <span className="text-[11px] text-[#52645F] dark:text-gray-400 block">
                        {desc}
                      </span>
                    </div>
                  </div>
                  <ArrowRight className="w-4 h-4 text-[#817A6D] group-hover:text-[#162F2B] dark:group-hover:text-[#F7C948] group-hover:translate-x-0.5 transition-all flex-shrink-0 ml-2" />
                </button>
              ))}
            </div>
          </div>
        </motion.div>
      </div>
    </div>
  );
}
