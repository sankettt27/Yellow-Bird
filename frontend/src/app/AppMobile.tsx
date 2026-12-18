/**
 * AppMobile — Mobile-first app for Drivers and Parents.
 * This is a standalone app with its own routing, separate from the Admin portal.
 */

import { BrowserRouter, Routes, Route, Navigate, useLocation } from 'react-router-dom';
import { useEffect } from 'react';
import { registerPlugin } from '@capacitor/core';
const launchScreen = registerPlugin<{ ready(): Promise<void> }>('LaunchScreen');
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { Toaster } from 'react-hot-toast';
import { useAuthStore } from '@/stores/authStore';
import { isNativeAndroid, requestStartupNotificationPermission } from '@/lib/backgroundTracking';
import { ROLES } from '@/lib/constants';

// Layout
import { MobileLayout } from '@/components/layout/MobileLayout';

// Pages
import { LoginPage } from '@/pages/auth/LoginPage';
import { ForgotPasswordPage } from '@/pages/auth/ForgotPasswordPage';
import { ResetPasswordPage } from '@/pages/auth/ResetPasswordPage';
import { DriverDashboard } from '@/pages/driver/DriverDashboard';
import { DriverPassengersTab } from '@/pages/driver/DriverPassengersTab';
import { DriverBusTab } from '@/pages/driver/DriverBusTab';
import { DriverProfileTab } from '@/pages/driver/DriverProfileTab';
import { ParentDashboard } from '@/pages/parent/ParentDashboard';
import { ParentTrackingTab } from '@/pages/parent/ParentTrackingTab';
import { ParentSettingsPage } from '@/pages/parent/ParentSettingsPage';
import { ParentAlertsPage } from '@/pages/parent/ParentAlertsPage';

const queryClient = new QueryClient({
  defaultOptions: {
    queries: {
      staleTime: 30_000,
      retry: 1,
      refetchOnWindowFocus: false,
    },
  },
});

/**
 * Auth guard that only allows Driver and Parent roles.
 * Redirects to login if not authenticated.
 */
function MobileGuard() {
  const { pathname } = useLocation();
  const { isAuthenticated, user } = useAuthStore();

  if (!isAuthenticated || !user) {
    return <Navigate to="/login" replace />;
  }

  // Block admin users — they should use the admin portal
  if (user?.role === ROLES.SUPER_ADMIN || user?.role === ROLES.SCHOOL_ADMIN) {
    return (
      <div className="min-h-screen flex items-center justify-center bg-[#FFF9ED] p-6">
        <div className="text-center max-w-sm">
          <div className="w-16 h-16 bg-[#F7EBCB] rounded-2xl flex items-center justify-center mx-auto mb-4">
            <span className="text-2xl font-extrabold text-[#35433B]">YB</span>
          </div>
          <h2 className="text-lg font-bold text-[#35433B] mb-2">Admin Portal Required</h2>
          <p className="text-sm text-[#817A6D] mb-6">
            This app is for drivers and parents only. Please use the Admin Portal on your computer.
          </p>
          <a
            href="/admin/"
            className="inline-block px-6 py-3 bg-[#35433B] text-white font-semibold text-sm rounded-xl hover:bg-[#27342D] transition-colors"
          >
            Open Admin Portal →
          </a>
        </div>
      </div>
    );
  }

  if (pathname.startsWith('/driver') && user.role === ROLES.PARENT) return <Navigate to="/parent" replace />;
  if (pathname.startsWith('/parent') && user.role !== ROLES.PARENT) return <Navigate to="/driver" replace />;
  return <MobileLayout />;
}

/**
 * Smart redirect for mobile — goes to driver or parent dashboard.
 */
function MobileRedirect() {
  const { isAuthenticated, user } = useAuthStore();

  if (isAuthenticated && user) {
    if ((user.role === ROLES.DRIVER || user.role === ROLES.BUS_COORDINATOR)) return <Navigate to="/driver" replace />;
    if (user.role === ROLES.PARENT) return <Navigate to="/parent" replace />;
    // Admin users on mobile app — redirect to admin portal
    return <Navigate to="/admin/" replace />;
  }

  return <Navigate to="/login" replace />;
}

function NotFoundMobile() {
  return (
    <div className="min-h-screen flex items-center justify-center bg-[#FFF9ED]">
      <div className="text-center p-6">
        <h1 className="text-6xl font-bold text-brand-500 mb-3">404</h1>
        <p className="text-gray-500 dark:text-gray-400 text-sm mb-6">Page not found</p>
        <a href="/" className="px-5 py-3 bg-brand-500 text-white rounded-xl text-sm font-semibold">
          Go Home
        </a>
      </div>
    </div>
  );
}

export default function AppMobile() {
  useEffect(() => {
    if (!isNativeAndroid()) return;
    const frame = requestAnimationFrame(() => {
      void launchScreen.ready().catch(() => {});
    });
    return () => cancelAnimationFrame(frame);
  }, []);
  useEffect(() => {
    if (!isNativeAndroid()) return;
    if (localStorage.getItem('yb_startup_perms_asked') === '1') return;
    localStorage.setItem('yb_startup_perms_asked', '1');
    void requestStartupNotificationPermission().catch(() => {});
  }, []);

  return (
    <QueryClientProvider client={queryClient}>
      <BrowserRouter>
        <Routes>
          {/* Public */}
          <Route path="/login" element={<LoginPage appMode="mobile" />} />
          <Route path="/forgot-password" element={<ForgotPasswordPage />} />
          <Route path="/reset-password" element={<ResetPasswordPage />} />

          {/* Protected Mobile Routes */}
          <Route element={<MobileGuard />}>
            {/* Driver Portal */}
            <Route path="/driver" element={<DriverDashboard />} />
            <Route path="/driver/passengers" element={<DriverPassengersTab />} />
            <Route path="/driver/bus" element={<DriverBusTab />} />
            <Route path="/driver/profile" element={<DriverProfileTab />} />
            {/* Parent Portal */}
            <Route path="/parent" element={<ParentDashboard />} />
            <Route path="/parent/tracking" element={<ParentTrackingTab />} />
            <Route path="/parent/settings" element={<ParentSettingsPage />} />
            <Route path="/notifications" element={<ParentAlertsPage />} />
          </Route>

          {/* Redirects */}
          <Route path="/" element={<MobileRedirect />} />
          <Route path="*" element={<NotFoundMobile />} />
        </Routes>
      </BrowserRouter>
      <Toaster
        position="top-center"
        toastOptions={{
          className: 'text-sm font-medium dark:bg-gray-800 dark:text-white border dark:border-gray-700',
          style: { borderRadius: '12px' },
        }}
      />
    </QueryClientProvider>
  );
}
