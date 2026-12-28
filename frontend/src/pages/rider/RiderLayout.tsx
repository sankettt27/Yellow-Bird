import { useState } from 'react';
import { NavLink, Outlet, useNavigate } from 'react-router-dom';
import { Bell, Home, Map, Share, User as UserIcon, X } from 'lucide-react';
import { useAuthStore } from '@/stores/authStore';
import { useRiderPortal } from '@/hooks/useRiderPortal';
import { ROLES } from '@/lib/constants';
import { cn } from '@/lib/utils';

function isIosSafariNotStandalone(): boolean {
  if (typeof window === 'undefined' || typeof navigator === 'undefined') return false;
  const ua = navigator.userAgent || '';
  const isIos = /iPad|iPhone|iPod/.test(ua) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  if (!isIos) return false;
  const standalone =
    (navigator as Navigator & { standalone?: boolean }).standalone === true ||
    window.matchMedia?.('(display-mode: standalone)').matches === true;
  return !standalone;
}

export function RiderLayout() {
  const { user } = useAuthStore();
  const { unreadNotificationCount } = useRiderPortal();
  const navigate = useNavigate();
  const [iosHintDismissed, setIosHintDismissed] = useState(
    () => localStorage.getItem('skh_ios_pwa_hint_dismissed') === '1',
  );

  const showIosInstallBanner = !iosHintDismissed && isIosSafariNotStandalone();
  const isStaff = user?.role === ROLES.STAFF;
  const workspaceLabel = isStaff ? 'Staff workspace' : 'Student workspace';
  const fullName = user?.full_name?.trim() || 'Rider';
  const firstName = fullName.split(/\s+/)[0] || fullName;
  const initials =
    fullName
      .split(/\s+/)
      .map((p) => p[0])
      .join('')
      .slice(0, 2)
      .toUpperCase() || 'S';

  const navItems = [
    { label: 'Home', to: '/rider', icon: Home, end: true, badge: 0 },
    { label: 'Tracking', to: '/rider/tracking', icon: Map, end: false, badge: 0 },
    { label: 'Alerts', to: '/rider/alerts', icon: Bell, end: false, badge: unreadNotificationCount },
    { label: 'Profile', to: '/rider/profile', icon: UserIcon, end: false, badge: 0 },
  ];

  return (
    <div
      className="min-h-screen bg-white text-[#162F2B] flex flex-col"
      style={{ minHeight: '100dvh' }}
    >
      {/* Top App Bar matching Flutter YbAppBar */}
      <header
        className="sticky top-0 z-30 border-b border-[#ECE8DF] bg-white/95 backdrop-blur-md"
        style={{ paddingTop: 'env(safe-area-inset-top, 0px)' }}
      >
        <div className="mx-auto flex h-[64px] max-w-2xl items-center justify-between px-4">
          <div className="flex items-center gap-3 min-w-0">
            <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl bg-[#F7C948] p-1.5 shadow-sm">
              <img
                src="/bus-icon.png"
                alt="SKH Transit"
                className="h-full w-full object-contain"
              />
            </div>
            <div className="min-w-0">
              <p className="text-[11px] font-extrabold uppercase tracking-[0.12em] text-[#162F2B] leading-tight">
                SKH TRANSIT
              </p>
              <p className="truncate text-[12px] font-medium text-[#52645F]">
                {workspaceLabel}
              </p>
            </div>
          </div>

          <button
            type="button"
            onClick={() => navigate('/rider/profile')}
            className="flex items-center gap-2 rounded-full border border-[#DFE4DE] bg-white py-1 pl-1 pr-3 shadow-sm transition active:scale-[0.98]"
            aria-label="Open profile"
          >
            <span className="flex h-7 w-7 items-center justify-center rounded-full bg-[#EDF1ED] text-xs font-extrabold text-[#162F2B]">
              {initials}
            </span>
            <span className="max-w-[100px] truncate text-xs font-bold text-[#162F2B]">
              {firstName}
            </span>
          </button>
        </div>

        {showIosInstallBanner && (
          <div className="border-t border-[#FDE68A] bg-[#FFF9E8] px-4 py-2">
            <div className="mx-auto flex max-w-2xl items-center justify-between gap-2 text-xs text-[#5C4217]">
              <p className="flex items-center gap-1.5 leading-snug">
                <Share className="h-3.5 w-3.5 shrink-0 text-[#B84A24]" />
                <span>
                  Install on iPhone: tap <strong>Share</strong> &rarr;{' '}
                  <strong>Add to Home Screen</strong> for app mode &amp; alerts.
                </span>
              </p>
              <button
                type="button"
                onClick={() => {
                  localStorage.setItem('skh_ios_pwa_hint_dismissed', '1');
                  setIosHintDismissed(true);
                }}
                aria-label="Dismiss install hint"
                className="rounded-md p-1 text-[#805B1A] hover:bg-amber-100"
              >
                <X className="h-3.5 w-3.5" />
              </button>
            </div>
          </div>
        )}
      </header>

      {/* Main Content */}
      <main className="mx-auto w-full max-w-2xl flex-1 pb-24">
        <Outlet />
      </main>

      {/* Fixed Bottom Navigation matching Flutter YbBottomNavBar */}
      <nav
        className="fixed inset-x-0 bottom-0 z-30 border-t border-[#DFE4DE] bg-[#FFFDF8]/95 backdrop-blur-md"
        style={{ paddingBottom: 'env(safe-area-inset-bottom, 0px)' }}
        aria-label="Student and Staff Navigation"
      >
        <div className="mx-auto grid h-[70px] max-w-2xl grid-cols-4 px-2">
          {navItems.map((item) => (
            <NavLink
              key={item.to}
              to={item.to}
              end={item.end}
              className="flex flex-col items-center justify-center gap-1"
            >
              {({ isActive }) => (
                <>
                  <div
                    className={cn(
                      'relative flex h-8 w-14 items-center justify-center rounded-full transition-colors',
                      isActive ? 'bg-[#F7C948] text-[#162F2B]' : 'text-[#52645F]',
                    )}
                  >
                    <item.icon
                      className="h-[19px] w-[19px]"
                      strokeWidth={isActive ? 2.4 : 1.9}
                    />
                    {item.badge > 0 && (
                      <span className="absolute -right-0.5 -top-1 flex h-[18px] min-w-[18px] items-center justify-center rounded-full bg-[#983414] px-1 text-[10px] font-extrabold text-white">
                        {item.badge > 99 ? '99+' : item.badge}
                      </span>
                    )}
                  </div>
                  <span
                    className={cn(
                      'text-[11px]',
                      isActive ? 'font-extrabold text-[#162F2B]' : 'font-semibold text-[#52645F]',
                    )}
                  >
                    {item.label}
                  </span>
                </>
              )}
            </NavLink>
          ))}
        </div>
      </nav>
    </div>
  );
}
