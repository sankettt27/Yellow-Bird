/**
 * AppMobile — Dedicated Student & Staff Mobile Web App (iOS / Web PWA).
 * Clean 3-tab shell (Home, Tracking, Profile) with background/foreground web alerts.
 * Separate from the Windows Admin Portal (`/admin`) and Android Flutter APK (`flutter_app/`).
 */

import { useEffect } from 'react';
import { BrowserRouter, Routes, Route, Navigate } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { Toaster } from 'react-hot-toast';
import { useAuthStore } from '@/stores/authStore';
import { ROLES } from '@/lib/constants';
import { RiderPortalProvider } from '@/hooks/useRiderPortal';

// Student & Staff Layout + Screens
import { RiderLayout } from '@/pages/rider/RiderLayout';
import { RiderHomeTab } from '@/pages/rider/RiderHomeTab';
import { RiderTrackingTab } from '@/pages/rider/RiderTrackingTab';
import { RiderProfileTab } from '@/pages/rider/RiderProfileTab';

// Public / Auth Screens
import { LoginPage } from '@/pages/auth/LoginPage';
import { ForgotPasswordPage } from '@/pages/auth/ForgotPasswordPage';
import { ResetPasswordPage } from '@/pages/auth/ResetPasswordPage';
import { DownloadPage } from '@/pages/DownloadPage';
import { DocumentationPage } from '@/pages/DocumentationPage';

const queryClient = new QueryClient({
  defaultOptions: {
    queries: {
      staleTime: 30_000,
      retry: 1,
      refetchOnWindowFocus: false,
    },
  },
});

const ADMIN_PORTAL_URL =
  typeof window !== 'undefined' && window.location.hostname === 'skh-transit.vercel.app'
    ? 'https://yellow-bird-eosin.vercel.app/admin/'
    : '/admin/';

function MobileGuard() {
  const { isAuthenticated, user, logout } = useAuthStore();

  if (!isAuthenticated || !user) {
    return <Navigate to="/login" replace />;
  }

  if (user.role === ROLES.SUPER_ADMIN || user.role === ROLES.SCHOOL_ADMIN) {
    return (
      <div className="min-h-screen flex items-center justify-center bg-[#FFF9ED] p-6">
        <div className="text-center max-w-sm rounded-2xl border border-[#E7DFD0] bg-white p-6 shadow-sm">
          <img src="/college-logo.png" alt="SKH Transit" className="w-14 h-14 mx-auto mb-3 object-contain" />
          <h2 className="text-lg font-extrabold text-[#162F2B] mb-2">Admin Portal Required</h2>
          <p className="text-sm text-[#52645F] mb-5">
            This mobile web app is for Students and Staff only. Please use the SKH Transit Admin Portal.
          </p>
          <div className="flex flex-col gap-2">
            <a
              href={ADMIN_PORTAL_URL}
              className="inline-block px-5 py-2.5 bg-[#162F2B] text-white font-bold text-sm rounded-xl"
            >
              Open Admin Portal &rarr;
            </a>
            <button
              type="button"
              onClick={logout}
              className="px-5 py-2 text-xs font-semibold text-[#52645F] hover:text-[#162F2B]"
            >
              Sign Out &amp; Switch Account
            </button>
          </div>
        </div>
      </div>
    );
  }

  if (user.role !== ROLES.STUDENT && user.role !== ROLES.STAFF) {
    return (
      <div className="min-h-screen flex items-center justify-center bg-[#FFF9ED] p-6">
        <div className="text-center max-w-sm rounded-2xl border border-[#E7DFD0] bg-white p-6 shadow-sm">
          <img src="/bus-icon-192.png" alt="SKH Transit" className="w-14 h-14 mx-auto mb-3 object-contain rounded-xl" />
          <h2 className="text-lg font-extrabold text-[#162F2B] mb-2">Android App Required</h2>
          <p className="text-sm text-[#52645F] mb-5">
            Driver and Bus Coordinator trips require the native SKH Transit Android App. This web app is dedicated to Students and Staff.
          </p>
          <div className="flex flex-col gap-2">
            <a
              href="/download"
              className="inline-block px-5 py-2.5 bg-[#F7C948] text-[#162F2B] font-extrabold text-sm rounded-xl"
            >
              Download Android APK &rarr;
            </a>
            <button
              type="button"
              onClick={logout}
              className="px-5 py-2 text-xs font-semibold text-[#52645F] hover:text-[#162F2B]"
            >
              Sign Out &amp; Switch Account
            </button>
          </div>
        </div>
      </div>
    );
  }

  return (
    <RiderPortalProvider>
      <RiderLayout />
    </RiderPortalProvider>
  );
}

function MobileRedirect() {
  const { isAuthenticated, user } = useAuthStore();

  if (isAuthenticated && user) {
    if (user.role === ROLES.STUDENT || user.role === ROLES.STAFF) {
      return <Navigate to="/rider" replace />;
    }
    if (user.role === ROLES.SUPER_ADMIN || user.role === ROLES.SCHOOL_ADMIN) {
      if (typeof window !== 'undefined' && window.location.hostname === 'skh-transit.vercel.app') {
        return <Navigate to="/rider" replace />;
      }
      return <Navigate to="/admin/" replace />;
    }
  }

  return <Navigate to="/login" replace />;
}

function NotFoundMobile() {
  return (
    <div className="min-h-screen flex items-center justify-center bg-[#FFF9ED]">
      <div className="text-center p-6">
        <h1 className="text-6xl font-bold text-[#F7C948] mb-3">404</h1>
        <p className="text-[#52645F] text-sm mb-6">Page not found</p>
        <a href="/rider" className="px-5 py-3 bg-[#162F2B] text-white rounded-xl text-sm font-semibold">
          Go to SKH Transit
        </a>
      </div>
    </div>
  );
}

export default function AppMobile() {
  useEffect(() => {
    const splash = document.getElementById('skh-ios-splash');
    if (!splash) return;

    const failsafe = (window as Window & { __skhIosSplashFailsafe?: number }).__skhIosSplashFailsafe;
    if (failsafe) window.clearTimeout(failsafe);

    const shownAt = (window as Window & { __skhIosSplashShownAt?: number }).__skhIosSplashShownAt || Date.now();
    const elapsed = Date.now() - shownAt;
    const minHoldMs = 1050;
    const remaining = Math.max(250, minHoldMs - elapsed);

    let removeTimer: number | undefined;
    const fadeTimer = window.setTimeout(() => {
      splash.style.opacity = '0';
      splash.style.pointerEvents = 'none';
      removeTimer = window.setTimeout(() => {
        splash.remove();
      }, 300);
    }, remaining);

    return () => {
      window.clearTimeout(fadeTimer);
      if (removeTimer) window.clearTimeout(removeTimer);
    };
  }, []);

  return (
    <QueryClientProvider client={queryClient}>
      <BrowserRouter>
        <Routes>
          {/* Public */}
          <Route path="/login" element={<LoginPage appMode="mobile" />} />
          <Route path="/forgot-password" element={<ForgotPasswordPage />} />
          <Route path="/reset-password" element={<ResetPasswordPage />} />
          <Route path="/download" element={<DownloadPage />} />
          <Route path="/documentation" element={<DocumentationPage />} />

          {/* Dedicated Student & Staff Mobile Web App */}
          <Route element={<MobileGuard />}>
            <Route path="/rider" element={<RiderHomeTab />} />
            <Route path="/rider/tracking" element={<RiderTrackingTab />} />
            <Route path="/rider/profile" element={<RiderProfileTab />} />
          </Route>

          {/* Redirects (including removed /alerts routes cleanly back to /rider) */}
          <Route path="/rider/alerts" element={<Navigate to="/rider" replace />} />
          <Route path="/notifications" element={<Navigate to="/rider" replace />} />
          <Route path="/student/*" element={<Navigate to="/rider" replace />} />
          <Route path="/staff/*" element={<Navigate to="/rider" replace />} />
          <Route path="/parent/tracking" element={<Navigate to="/rider/tracking" replace />} />
          <Route path="/parent/*" element={<Navigate to="/rider" replace />} />
          <Route path="/driver/*" element={<MobileRedirect />} />

          {/* Default Redirects */}
          <Route path="/" element={<MobileRedirect />} />
          <Route path="*" element={<NotFoundMobile />} />
        </Routes>
      </BrowserRouter>
      <Toaster
        position="top-center"
        toastOptions={{
          className: 'text-sm font-medium border border-[#E7DFD0] bg-white text-[#162F2B]',
          style: { borderRadius: '12px' },
        }}
      />
    </QueryClientProvider>
  );
}
