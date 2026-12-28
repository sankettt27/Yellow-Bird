/**
 * DashboardLayout — wraps all authenticated pages.
 * Role-aware: Admin users get the desktop Sidebar + Topbar.
 * Driver and Parent users get the mobile-first MobileLayout.
 */

import { useState } from 'react';
import { Outlet, Navigate, useLocation } from 'react-router-dom';
import { motion } from 'framer-motion';
import { useAuthStore } from '@/stores/authStore';
import { ROLES } from '@/lib/constants';
import { Sidebar } from './Sidebar';
import { Topbar } from './Topbar';
import { MobileLayout } from './MobileLayout';

export function DashboardLayout() {
  const { isAuthenticated, user } = useAuthStore();
  const [sidebarCollapsed, setSidebarCollapsed] = useState(false);
  const location = useLocation();
  const sidebarWidth = sidebarCollapsed ? 76 : 260;

  // Synchronous guard — no useEffect needed since store initializes from sessionStorage eagerly
  if (!isAuthenticated) {
    return <Navigate to="/login" replace />;
  }

  // Mobile-first layout for Driver and Parent roles
  const isMobileRole = user?.role === ROLES.DRIVER || user?.role === ROLES.PARENT;
  if (isMobileRole) {
    return <MobileLayout />;
  }

  // Desktop layout for Admin roles
  return (
    <div className="min-h-screen yb-app-shell yb-studio-grid">
      <Sidebar
        collapsed={sidebarCollapsed}
        onToggleCollapse={() => setSidebarCollapsed((prev) => !prev)}
      />
      <Topbar sidebarWidth={sidebarWidth} />
      <main
        className="pt-16 min-h-screen transition-all duration-200"
        style={{ marginLeft: sidebarWidth }}
      >
        <motion.div
          key={location.pathname}
          initial={{ opacity: 0, y: 8 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.2, ease: [0.22, 1, 0.36, 1] }}
        >
          <Outlet />
        </motion.div>
      </main>
    </div>
  );
}

