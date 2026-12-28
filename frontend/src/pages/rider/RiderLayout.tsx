import { useState } from 'react';
import { NavLink, Outlet, useLocation, useNavigate } from 'react-router-dom';
import { motion } from 'framer-motion';
import { Bell, Home, Map, Share, User as UserIcon, X } from 'lucide-react';
import toast from 'react-hot-toast';
import { useAuthStore } from '@/stores/authStore';
import { registerWebPushTokenIfSupported } from '@/lib/riderFirebase';
import { ROLES } from '@/lib/constants';
import { cn } from '@/lib/utils';

function isIosSafariNotStandalone(): boolean {
  if (typeof window === 'undefined' || typeof navigator === 'undefined') return false;
  const ua = navigator.userAgent || '';
  const isIos =
    /iPad|iPhone|iPod/.test(ua) ||
    (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  if (!isIos) return false;
  const standalone =
    (navigator as Navigator & { standalone?: boolean }).standalone === true ||
    window.matchMedia?.('(display-mode: standalone)').matches === true;
  return !standalone;
}

export function RiderLayout() {
  const { user } = useAuthStore();
  const navigate = useNavigate();
  const location = useLocation();

  const [iosHintDismissed, setIosHintDismissed] = useState(
    () => localStorage.getItem('skh_ios_pwa_hint_dismissed') === '1',
  );
  const [notifHintDismissed, setNotifHintDismissed] = useState(
    () => localStorage.getItem('skh_web_notif_hint_dismissed') === '1',
  );
  const [notifPermission, setNotifPermission] = useState<string>(() =>
    typeof window !== 'undefined' && 'Notification' in window
      ? Notification.permission
      : 'unsupported',
  );
  const [enablingNotifs, setEnablingNotifs] = useState(false);

  const showIosInstallBanner = !iosHintDismissed && isIosSafariNotStandalone();
  const showEnableNotifBanner =
    !showIosInstallBanner && !notifHintDismissed && notifPermission === 'default';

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
    { label: 'Home', to: '/rider', icon: Home, end: true },
    { label: 'Tracking', to: '/rider/tracking', icon: Map, end: false },
    { label: 'Profile', to: '/rider/profile', icon: UserIcon, end: false },
  ];

  const handleEnableNotifications = async () => {
    if (!user?.id) return;
    setEnablingNotifs(true);
    const ok = await registerWebPushTokenIfSupported(user.id);
    if (typeof window !== 'undefined' && 'Notification' in window) {
      setNotifPermission(Notification.permission);
    }
    setEnablingNotifs(false);
    if (ok) {
      toast.success('Trip notifications enabled!');
    } else {
      toast.error('Allow notifications in browser settings to get live trip pop-ups.');
    }
  };

  return (
    <div
      className="min-h-screen bg-white text-[#162F2B] flex flex-col scroll-smooth"
      style={{ minHeight: '100dvh', WebkitOverflowScrolling: 'touch' }}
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
            className="flex items-center gap-2 rounded-full border border-[#DFE4DE] bg-white py-1 pl-1 pr-3 shadow-sm transition-transform duration-150 active:scale-[0.97]"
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

        {showEnableNotifBanner && (
          <div className="border-t border-[#BBF7D0] bg-[#EDF5F0] px-4 py-2">
            <div className="mx-auto flex max-w-2xl items-center justify-between gap-2 text-xs text-[#20513E]">
              <p className="flex items-center gap-1.5 font-medium leading-snug">
                <Bell className="h-3.5 w-3.5 shrink-0 text-[#126548]" />
                <span>Get notified when your bus starts a trip or approaches your stop.</span>
              </p>
              <div className="flex shrink-0 items-center gap-1.5">
                <button
                  type="button"
                  disabled={enablingNotifs}
                  onClick={() => void handleEnableNotifications()}
                  className="rounded-lg bg-[#162F2B] px-2.5 py-1 text-[11px] font-bold text-white transition active:scale-[0.97] disabled:opacity-60"
                >
                  {enablingNotifs ? '...' : 'Enable'}
                </button>
                <button
                  type="button"
                  onClick={() => {
                    localStorage.setItem('skh_web_notif_hint_dismissed', '1');
                    setNotifHintDismissed(true);
                  }}
                  aria-label="Dismiss notification prompt"
                  className="rounded-md p-1 text-[#52645F] hover:bg-black/5"
                >
                  <X className="h-3.5 w-3.5" />
                </button>
              </div>
            </div>
          </div>
        )}
      </header>

      {/* Main Content with Smooth Page Transition */}
      <main className="mx-auto w-full max-w-2xl flex-1 pb-24">
        <motion.div
          key={location.pathname}
          initial={{ opacity: 0, y: 6 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.16, ease: 'easeOut' }}
        >
          <Outlet />
        </motion.div>
      </main>

      {/* Clean 3-Tab Bottom Navigation (Home | Tracking | Profile) */}
      <nav
        className="fixed inset-x-0 bottom-0 z-30 border-t border-[#DFE4DE] bg-[#FFFDF8]/95 backdrop-blur-md"
        style={{ paddingBottom: 'env(safe-area-inset-bottom, 0px)' }}
        aria-label="Student and Staff Navigation"
      >
        <div className="mx-auto grid h-[70px] max-w-2xl grid-cols-3 px-3">
          {navItems.map((item) => (
            <NavLink
              key={item.to}
              to={item.to}
              end={item.end}
              className="flex flex-col items-center justify-center gap-1"
            >
              {({ isActive }) => (
                <>
                  <div className="relative flex h-8 w-16 items-center justify-center">
                    {isActive && (
                      <motion.span
                        layoutId="skh-rider-nav-pill"
                        className="absolute inset-0 rounded-full bg-[#F7C948]"
                        transition={{ type: 'spring', stiffness: 460, damping: 34 }}
                      />
                    )}
                    <item.icon
                      className={cn(
                        'relative z-10 h-[19px] w-[19px] transition-colors duration-150',
                        isActive ? 'text-[#162F2B]' : 'text-[#52645F]',
                      )}
                      strokeWidth={isActive ? 2.4 : 1.9}
                    />
                  </div>
                  <span
                    className={cn(
                      'text-[11px] transition-colors duration-150',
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
