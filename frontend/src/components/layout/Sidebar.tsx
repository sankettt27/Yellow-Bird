/**
 * Sidebar navigation — APK Studio-matched deep forest + warm gold animated shell.
 */

import { useState } from 'react';
import { NavLink, useLocation } from 'react-router-dom';
import { motion, AnimatePresence } from 'framer-motion';
import {
  LayoutDashboard, Bus, Users, GraduationCap, MapPin, Route,
  Navigation, Settings, School, ChevronLeft,
  ChevronRight, UserCog, History,
} from 'lucide-react';
import { cn } from '@/lib/utils';
import { useAuthStore } from '@/stores/authStore';
import { ROLES, ROLE_LABELS } from '@/lib/constants';

interface NavItem {
  label: string;
  icon: React.ElementType;
  path: string;
  roles: string[];
}

interface SidebarProps {
  collapsed?: boolean;
  onToggleCollapse?: () => void;
}

const navItems: NavItem[] = [
  { label: 'Dashboard', icon: LayoutDashboard, path: '/admin/dashboard', roles: [ROLES.SUPER_ADMIN, ROLES.SCHOOL_ADMIN] },
  { label: 'Users', icon: Users, path: '/admin/users', roles: [ROLES.SUPER_ADMIN, ROLES.SCHOOL_ADMIN] },
  { label: 'Schools', icon: School, path: '/admin/schools', roles: [ROLES.SUPER_ADMIN] },
  { label: 'Buses', icon: Bus, path: '/admin/buses', roles: [ROLES.SUPER_ADMIN, ROLES.SCHOOL_ADMIN] },
  { label: 'Drivers', icon: UserCog, path: '/admin/drivers', roles: [ROLES.SUPER_ADMIN, ROLES.SCHOOL_ADMIN] },
  { label: 'Students', icon: GraduationCap, path: '/admin/students', roles: [ROLES.SUPER_ADMIN, ROLES.SCHOOL_ADMIN] },
  { label: 'Staff', icon: Users, path: '/admin/staff', roles: [ROLES.SUPER_ADMIN, ROLES.SCHOOL_ADMIN] },
  { label: 'Routes', icon: Route, path: '/admin/routes', roles: [ROLES.SUPER_ADMIN, ROLES.SCHOOL_ADMIN] },
  { label: 'Bus Stops', icon: MapPin, path: '/admin/stops', roles: [ROLES.SUPER_ADMIN, ROLES.SCHOOL_ADMIN] },
  { label: 'Live Tracking', icon: Navigation, path: '/admin/tracking', roles: [ROLES.SUPER_ADMIN, ROLES.SCHOOL_ADMIN] },
  { label: 'Trips', icon: History, path: '/admin/trips', roles: [ROLES.SUPER_ADMIN, ROLES.SCHOOL_ADMIN] },
  { label: 'Settings', icon: Settings, path: '/admin/settings', roles: [ROLES.SUPER_ADMIN, ROLES.SCHOOL_ADMIN] },
];

export function Sidebar({ collapsed: controlledCollapsed, onToggleCollapse }: SidebarProps = {}) {
  const [internalCollapsed, setInternalCollapsed] = useState(false);
  const collapsed = controlledCollapsed ?? internalCollapsed;
  const toggleCollapse = onToggleCollapse ?? (() => setInternalCollapsed((c) => !c));
  const { user } = useAuthStore();
  const location = useLocation();

  const filteredItems = navItems.filter(
    (item) => user && item.roles.includes(user.role),
  );

  return (
    <motion.aside
      animate={{ width: collapsed ? 76 : 260 }}
      transition={{ duration: 0.22, ease: [0.22, 1, 0.36, 1] }}
      className="fixed left-0 top-0 bottom-0 z-40 flex flex-col bg-gradient-to-b from-[#162F2B] via-[#1B3833] to-[#112420] border-r border-white/10 shadow-xl select-none"
    >
      {/* Subtle golden top hairline matching APK Studio accent */}
      <div className="h-[3px] w-full bg-gradient-to-r from-[#F7C948] via-[#E8B638] to-[#126548]" />

      {/* Brand */}
      <div className="flex items-center gap-3 px-4 h-[61px] border-b border-white/10 relative overflow-hidden">
        <motion.div
          whileHover={{ scale: 1.06, rotate: -2 }}
          transition={{ type: 'spring', stiffness: 360, damping: 20 }}
          className="w-10 h-10 rounded-xl bg-[#FFF9ED] flex items-center justify-center flex-shrink-0 overflow-hidden p-1.5 shadow-md ring-2 ring-[#F7C948]/40"
        >
          <img src="/bus-icon-192.png" alt="SKH Transit" className="w-full h-full object-contain" />
        </motion.div>
        <AnimatePresence initial={false}>
          {!collapsed && (
            <motion.div
              initial={{ opacity: 0, x: -6 }}
              animate={{ opacity: 1, x: 0 }}
              exit={{ opacity: 0, x: -6 }}
              transition={{ duration: 0.16 }}
              className="overflow-hidden whitespace-nowrap"
            >
              <div className="flex items-center gap-1.5">
                <h1 className="text-sm font-extrabold text-white tracking-tight leading-tight">
                  SKH Transit
                </h1>
                <span className="px-1.5 py-0.5 rounded-md bg-[#F7C948]/20 text-[#F7C948] text-[9px] font-bold uppercase tracking-wider">
                  Admin
                </span>
              </div>
              <p className="text-[10px] text-[#DCE6DF]/60 font-medium mt-0.5">
                Powered by YellowBird
              </p>
            </motion.div>
          )}
        </AnimatePresence>
      </div>

      {/* Navigation */}
      <nav className="flex-1 overflow-y-auto py-3 px-2.5 space-y-1">
        {filteredItems.map((item) => {
          const isActive =
            location.pathname === item.path ||
            location.pathname.startsWith(item.path + '/');
          const Icon = item.icon;

          return (
            <NavLink
              key={item.path}
              to={item.path}
              title={collapsed ? item.label : undefined}
              className={cn(
                'relative flex items-center gap-3 px-3 py-2.5 rounded-xl text-sm font-semibold transition-all duration-150 group',
                isActive
                  ? 'text-[#F7C948]'
                  : 'text-[#DCE6DF]/75 hover:bg-white/[0.06] hover:text-white',
              )}
            >
              {isActive && (
                <motion.div
                  layoutId="sidebar-active-bg"
                  transition={{ type: 'spring', stiffness: 420, damping: 32 }}
                  className="absolute inset-0 rounded-xl bg-gradient-to-r from-[#F7C948]/20 via-[#F7C948]/10 to-transparent border border-[#F7C948]/25 shadow-sm"
                />
              )}
              {isActive && (
                <motion.div
                  layoutId="sidebar-indicator"
                  transition={{ type: 'spring', stiffness: 420, damping: 32 }}
                  className="absolute left-0 top-2 bottom-2 w-[3.5px] bg-[#F7C948] rounded-r-full shadow-[0_0_8px_rgba(247,201,72,0.7)]"
                />
              )}
              <Icon
                className={cn(
                  'relative z-10 w-[18px] h-[18px] flex-shrink-0 transition-transform duration-150 group-hover:scale-110',
                  isActive ? 'text-[#F7C948]' : 'text-[#DCE6DF]/60 group-hover:text-[#F7C948]',
                )}
              />
              <AnimatePresence initial={false}>
                {!collapsed && (
                  <motion.span
                    initial={{ opacity: 0, width: 0 }}
                    animate={{ opacity: 1, width: 'auto' }}
                    exit={{ opacity: 0, width: 0 }}
                    transition={{ duration: 0.15 }}
                    className="relative z-10 overflow-hidden whitespace-nowrap"
                  >
                    {item.label}
                  </motion.span>
                )}
              </AnimatePresence>
            </NavLink>
          );
        })}
      </nav>

      {/* User Card & Collapse Toggle */}
      <div className="border-t border-white/10 p-3 space-y-2 bg-black/15">
        <AnimatePresence initial={false}>
          {!collapsed && user && (
            <motion.div
              initial={{ opacity: 0, y: 6 }}
              animate={{ opacity: 1, y: 0 }}
              exit={{ opacity: 0, y: 6 }}
              className="flex items-center gap-3 p-2.5 rounded-xl bg-white/[0.06] border border-white/10"
            >
              <div className="relative w-9 h-9 rounded-full bg-gradient-to-br from-[#F7C948] to-[#D49B24] flex items-center justify-center text-[#162F2B] text-xs font-extrabold flex-shrink-0 shadow-sm">
                {user.full_name.split(' ').map((n) => n[0]).join('').slice(0, 2).toUpperCase()}
                <span className="absolute -bottom-0.5 -right-0.5 w-2.5 h-2.5 rounded-full bg-emerald-400 border-2 border-[#162F2B]" />
              </div>
              <div className="overflow-hidden min-w-0">
                <p className="text-xs font-bold text-white truncate">{user.full_name}</p>
                <p className="text-[10px] text-[#F7C948]/85 font-medium">
                  {ROLE_LABELS[user.role]}
                </p>
              </div>
            </motion.div>
          )}
        </AnimatePresence>

        <button
          type="button"
          onClick={toggleCollapse}
          title={collapsed ? 'Expand sidebar' : 'Collapse sidebar'}
          className="w-full flex items-center justify-center gap-2 py-2 rounded-xl text-[#DCE6DF]/65 hover:text-[#F7C948] hover:bg-white/[0.06] transition-colors text-xs font-semibold"
        >
          {collapsed ? (
            <ChevronRight className="w-4 h-4" />
          ) : (
            <>
              <ChevronLeft className="w-4 h-4" />
              <span>Collapse Menu</span>
            </>
          )}
        </button>
      </div>
    </motion.aside>
  );
}
