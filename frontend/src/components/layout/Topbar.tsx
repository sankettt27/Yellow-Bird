/**
 * Topbar — APK-matched warm frosted header with working Quick Jump search & user menu.
 */

import { useState, useMemo } from 'react';
import { createPortal } from 'react-dom';
import { useNavigate } from 'react-router-dom';
import { motion, AnimatePresence } from 'framer-motion';
import {
  Search, Moon, Sun, LogOut, User, ChevronDown, ArrowRight,
  Bus, Route, Navigation, History, GraduationCap, Users, Settings, LayoutDashboard,
} from 'lucide-react';
import { cn } from '@/lib/utils';
import { useAuthStore } from '@/stores/authStore';
import { ROLE_LABELS } from '@/lib/constants';

interface TopbarProps {
  sidebarWidth: number;
}

const QUICK_DESTINATIONS = [
  { label: 'Dashboard Overview', path: '/admin/dashboard', keywords: 'dashboard home stats', icon: LayoutDashboard },
  { label: 'Live Fleet Tracking', path: '/admin/tracking', keywords: 'tracking live map gps', icon: Navigation },
  { label: 'Buses Management', path: '/admin/buses', keywords: 'buses fleet vehicles', icon: Bus },
  { label: 'Drivers Management', path: '/admin/drivers', keywords: 'drivers coordinator operators', icon: Users },
  { label: 'Students Directory', path: '/admin/students', keywords: 'students riders bulk upload', icon: GraduationCap },
  { label: 'Staff Directory', path: '/admin/staff', keywords: 'staff teachers faculty', icon: Users },
  { label: 'Routes & Bus Stops', path: '/admin/routes', keywords: 'routes stops map', icon: Route },
  { label: 'Trip History & Replay', path: '/admin/trips', keywords: 'trips history replay', icon: History },
  { label: 'Institution Profile', path: '/admin/settings', keywords: 'settings profile campus', icon: Settings },
];

export function Topbar({ sidebarWidth }: TopbarProps) {
  const navigate = useNavigate();
  const { user, logout } = useAuthStore();
  const [isDark, setIsDark] = useState(false);
  const [showUserMenu, setShowUserMenu] = useState(false);
  const [showLogoutConfirm, setShowLogoutConfirm] = useState(false);
  const [searchQuery, setSearchQuery] = useState('');
  const [searchFocused, setSearchFocused] = useState(false);

  const toggleTheme = () => {
    setIsDark(!isDark);
    document.documentElement.classList.toggle('dark');
  };

  const quickMatches = useMemo(() => {
    const q = searchQuery.trim().toLowerCase();
    if (!q) return QUICK_DESTINATIONS.slice(0, 5);
    return QUICK_DESTINATIONS.filter(
      (item) =>
        item.label.toLowerCase().includes(q) ||
        item.keywords.toLowerCase().includes(q),
    );
  }, [searchQuery]);

  const handleJump = (path: string) => {
    setSearchFocused(false);
    setSearchQuery('');
    navigate(path);
  };

  return (
    <header
      className="fixed top-0 right-0 h-16 bg-[#FFFDF8]/90 dark:bg-gray-900/90 backdrop-blur-xl border-b border-[#E7DFD0] dark:border-gray-800 z-30 flex items-center justify-between px-6 transition-all duration-200"
      style={{ left: sidebarWidth }}
    >
      {/* Quick Search / Jump */}
      <div className="relative flex items-center gap-4">
        <div
          className={cn(
            'flex items-center gap-2 rounded-full px-4 py-2 border transition-all duration-200',
            searchFocused
              ? 'bg-white dark:bg-gray-800 border-[#F7C948] ring-4 ring-[#F7C948]/15 w-80 shadow-sm'
              : 'bg-[#F3F5F2] dark:bg-gray-800 border-[#DFE4DE] dark:border-gray-700 w-72',
          )}
        >
          <Search className="w-4 h-4 text-[#52645F] dark:text-gray-400" />
          <input
            type="text"
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === 'Enter' && quickMatches.length > 0) {
                handleJump(quickMatches[0].path);
              } else if (e.key === 'Escape') {
                setSearchFocused(false);
              }
            }}
            placeholder="Quick jump: buses, routes, tracking..."
            className="bg-transparent border-none outline-none text-sm w-full text-[#162F2B] dark:text-gray-100 placeholder:text-[#817A6D] dark:placeholder:text-gray-400"
            onFocus={() => setSearchFocused(true)}
            onBlur={() => setTimeout(() => setSearchFocused(false), 160)}
          />
        </div>

        <AnimatePresence>
          {searchFocused && quickMatches.length > 0 && (
            <motion.div
              initial={{ opacity: 0, y: 6, scale: 0.98 }}
              animate={{ opacity: 1, y: 0, scale: 1 }}
              exit={{ opacity: 0, y: 6, scale: 0.98 }}
              transition={{ duration: 0.14 }}
              className="absolute left-0 top-full mt-2 w-80 bg-white dark:bg-gray-900 rounded-2xl shadow-xl border border-[#E7DFD0] dark:border-gray-700 py-1.5 z-50 overflow-hidden"
            >
              <p className="px-3.5 py-1.5 text-[10px] font-bold uppercase tracking-wider text-[#817A6D]">
                Jump to section
              </p>
              {quickMatches.map((item) => {
                const ItemIcon = item.icon;
                return (
                  <button
                    key={item.path}
                    type="button"
                    onMouseDown={() => handleJump(item.path)}
                    className="w-full flex items-center justify-between px-3.5 py-2 text-xs font-semibold text-[#162F2B] dark:text-gray-200 hover:bg-[#FFF5D6]/60 dark:hover:bg-gray-800 transition-colors"
                  >
                    <span className="flex items-center gap-2.5">
                      <span className="w-7 h-7 rounded-lg bg-[#EDF1ED] dark:bg-gray-800 flex items-center justify-center text-[#126548] dark:text-[#F7C948]">
                        <ItemIcon className="w-3.5 h-3.5" />
                      </span>
                      {item.label}
                    </span>
                    <ArrowRight className="w-3.5 h-3.5 text-gray-400" />
                  </button>
                );
              })}
            </motion.div>
          )}
        </AnimatePresence>
      </div>

      {/* Right Actions */}
      <div className="flex items-center gap-2.5">
        {/* APK-matched Live Campus Status Pill */}
        <div className="hidden sm:flex items-center gap-1.5 px-3 py-1.5 rounded-full bg-[#E3F3EB] dark:bg-emerald-950/60 border border-emerald-200/70 dark:border-emerald-800/40 text-[#126548] dark:text-emerald-300 text-xs font-bold">
          <span className="relative flex h-2 w-2">
            <span className="animate-ping absolute inline-flex h-full w-full rounded-full bg-emerald-500 opacity-75" />
            <span className="relative inline-flex rounded-full h-2 w-2 bg-emerald-600" />
          </span>
          <span>Live System</span>
        </div>

        {/* Theme Toggle */}
        <button
          type="button"
          onClick={toggleTheme}
          title={isDark ? 'Switch to Warm Light theme' : 'Switch to Dark theme'}
          className="w-9 h-9 rounded-full flex items-center justify-center text-[#52645F] dark:text-gray-300 hover:bg-[#FFF5D6] dark:hover:bg-gray-800 border border-transparent hover:border-[#E7DFD0] transition-colors"
        >
          {isDark ? <Sun className="w-[18px] h-[18px] text-[#F7C948]" /> : <Moon className="w-[18px] h-[18px]" />}
        </button>

        <div className="w-px h-7 bg-[#E7DFD0] dark:bg-gray-700 mx-0.5" />

        {/* User Dropdown */}
        <div className="relative">
          <button
            type="button"
            onClick={() => setShowUserMenu(!showUserMenu)}
            className="flex items-center gap-2.5 py-1.5 px-2.5 rounded-full bg-white dark:bg-gray-800 border border-[#E7DFD0] dark:border-gray-700 hover:border-[#F7C948] shadow-sm transition-all"
          >
            <div className="w-7 h-7 rounded-full bg-gradient-to-br from-[#F7C948] to-[#D49B24] flex items-center justify-center text-[#162F2B] text-xs font-extrabold">
              {user?.full_name.split(' ').map((n) => n[0]).join('').slice(0, 2).toUpperCase()}
            </div>
            <div className="text-left hidden md:block pr-1">
              <p className="text-xs font-bold text-[#162F2B] dark:text-gray-100 leading-tight">
                {user?.full_name}
              </p>
              <p className="text-[10px] text-[#52645F] dark:text-gray-400">
                {user ? ROLE_LABELS[user.role] : ''}
              </p>
            </div>
            <ChevronDown className="w-3.5 h-3.5 text-[#817A6D] hidden md:block" />
          </button>

          <AnimatePresence>
            {showUserMenu && (
              <>
                <div
                  className="fixed inset-0 z-40"
                  onClick={() => setShowUserMenu(false)}
                />
                <motion.div
                  initial={{ opacity: 0, y: -8, scale: 0.96 }}
                  animate={{ opacity: 1, y: 0, scale: 1 }}
                  exit={{ opacity: 0, y: -8, scale: 0.96 }}
                  transition={{ duration: 0.15 }}
                  className="absolute right-0 top-full mt-2 w-60 bg-white dark:bg-gray-900 rounded-2xl shadow-xl border border-[#E7DFD0] dark:border-gray-700 py-2 z-50"
                >
                  <div className="px-4 py-2.5 border-b border-[#E7DFD0]/60 dark:border-gray-800">
                    <p className="text-sm font-bold text-[#162F2B] dark:text-gray-100">{user?.full_name}</p>
                    <p className="text-xs text-[#52645F] dark:text-gray-400 truncate">{user?.email}</p>
                  </div>
                  <button
                    type="button"
                    onClick={() => {
                      setShowUserMenu(false);
                      navigate('/admin/settings');
                    }}
                    className="w-full flex items-center gap-3 px-4 py-2.5 text-sm font-medium text-[#162F2B] dark:text-gray-300 hover:bg-[#FFF5D6]/60 dark:hover:bg-gray-800"
                  >
                    <User className="w-4 h-4 text-[#126548] dark:text-[#F7C948]" /> Institution Profile
                  </button>
                  <button
                    type="button"
                    onClick={() => {
                      setShowUserMenu(false);
                      setShowLogoutConfirm(true);
                    }}
                    className="w-full flex items-center gap-3 px-4 py-2.5 text-sm font-semibold text-[#B84A24] dark:text-red-400 hover:bg-[#FFF3E9] dark:hover:bg-red-500/10"
                  >
                    <LogOut className="w-4 h-4" /> Logout
                  </button>
                </motion.div>
              </>
            )}
          </AnimatePresence>
        </div>
      </div>

      {/* Logout Confirmation Modal rendered in document.body so it overlays Sidebar & Topbar */}
      {typeof document !== 'undefined' &&
        createPortal(
          <AnimatePresence>
            {showLogoutConfirm && (
              <motion.div
                initial={{ opacity: 0 }}
                animate={{ opacity: 1 }}
                exit={{ opacity: 0 }}
                transition={{ duration: 0.16 }}
                className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-[#162F2B]/55 backdrop-blur-sm"
                onClick={() => setShowLogoutConfirm(false)}
              >
                <motion.div
                  initial={{ opacity: 0, scale: 0.94, y: 12 }}
                  animate={{ opacity: 1, scale: 1, y: 0 }}
                  exit={{ opacity: 0, scale: 0.94, y: 12 }}
                  transition={{ duration: 0.18, ease: [0.22, 1, 0.36, 1] }}
                  onClick={(e) => e.stopPropagation()}
                  className="w-full max-w-sm rounded-3xl bg-white dark:bg-gray-900 border border-[#E7DFD0] dark:border-gray-800 shadow-2xl p-6 space-y-5"
                >
                  <div className="flex items-start gap-4">
                    <div className="w-12 h-12 rounded-2xl bg-[#FFF3E9] dark:bg-red-500/15 border border-[#B84A24]/20 flex items-center justify-center text-[#B84A24] dark:text-red-400 shrink-0">
                      <LogOut className="w-5 h-5" />
                    </div>
                    <div>
                      <h3 className="text-lg font-extrabold text-[#162F2B] dark:text-white">
                        Confirm Logout
                      </h3>
                      <p className="text-sm text-[#52645F] dark:text-gray-400 mt-1 leading-relaxed">
                        Are you sure you want to log out of the SKH Transit Admin Portal?
                      </p>
                    </div>
                  </div>

                  <div className="flex items-center gap-3 pt-1">
                    <button
                      type="button"
                      onClick={() => setShowLogoutConfirm(false)}
                      className="flex-1 py-2.5 px-4 rounded-xl border border-[#E7DFD0] dark:border-gray-700 text-sm font-semibold text-[#162F2B] dark:text-gray-300 hover:bg-[#F3F5F2] dark:hover:bg-gray-800 transition-colors"
                    >
                      Cancel
                    </button>
                    <button
                      type="button"
                      onClick={() => {
                        setShowLogoutConfirm(false);
                        logout();
                      }}
                      className="flex-1 py-2.5 px-4 rounded-xl bg-[#B84A24] hover:bg-[#983414] text-white text-sm font-bold shadow-sm transition-colors"
                    >
                      Yes, Log Out
                    </button>
                  </div>
                </motion.div>
              </motion.div>
            )}
          </AnimatePresence>,
          document.body,
        )}
    </header>
  );
}
