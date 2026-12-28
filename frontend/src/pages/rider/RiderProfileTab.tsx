import { useState } from 'react';
import { AnimatePresence, motion } from 'framer-motion';
import {
  BadgeCheck,
  Bell,
  Bus,
  Info,
  LogOut,
  Mail,
  MapPin,
  Phone,
  Route as RouteIcon,
  ShieldCheck,
  X,
} from 'lucide-react';
import toast from 'react-hot-toast';
import { useAuthStore } from '@/stores/authStore';
import { useRiderPortal } from '@/hooks/useRiderPortal';
import { registerWebPushTokenIfSupported } from '@/lib/riderFirebase';
import { ROLES } from '@/lib/constants';

export function RiderProfileTab() {
  const { user, logout } = useAuthStore();
  const { profile, assignedRoute } = useRiderPortal();

  const [showSignOutModal, setShowSignOutModal] = useState(false);
  const [showAboutModal, setShowAboutModal] = useState(false);
  const [notifPerm, setNotifPerm] = useState<string>(() =>
    typeof window !== 'undefined' && 'Notification' in window
      ? Notification.permission
      : 'unsupported',
  );
  const [enablingAlerts, setEnablingAlerts] = useState(false);

  const fullName = user?.full_name?.trim() || 'Rider';
  const initials =
    fullName
      .split(/\s+/)
      .map((p) => p[0])
      .join('')
      .slice(0, 2)
      .toUpperCase() || 'S';
  const roleLabel = user?.role === ROLES.STAFF ? 'Staff' : 'Student';

  const handleEnableNotifications = async () => {
    if (!user?.id) return;
    setEnablingAlerts(true);
    const ok = await registerWebPushTokenIfSupported(user.id);
    if (typeof window !== 'undefined' && 'Notification' in window) {
      setNotifPerm(Notification.permission);
    }
    setEnablingAlerts(false);
    if (ok) {
      toast.success('Trip alert notifications enabled!');
    } else {
      toast.error('On iPhone, add SKH Transit to your Home Screen via Safari Share first.');
    }
  };

  return (
    <div className="space-y-4 px-4 py-4">
      {/* Header Profile Card */}
      <div className="flex items-center gap-3.5 rounded-2xl border border-[#E7DFD0] bg-white p-4 shadow-sm">
        <div className="flex h-14 w-14 shrink-0 items-center justify-center rounded-full bg-[#E9EFE6] text-lg font-extrabold text-[#162F2B]">
          {initials}
        </div>
        <div className="min-w-0 flex-1">
          <h1 className="truncate text-lg font-extrabold text-[#162F2B]">{fullName}</h1>
          <div className="mt-1.5 flex flex-wrap gap-2">
            <span className="rounded-full bg-[#E3F3EB] px-2.5 py-0.5 text-[11px] font-bold text-[#126548]">
              {roleLabel}
            </span>
            <span className="inline-flex items-center gap-1 rounded-full bg-[#DCFCE7] px-2.5 py-0.5 text-[11px] font-bold text-[#15803D]">
              <span className="h-1.5 w-1.5 rounded-full bg-[#15803D]" />
              Session Active
            </span>
          </div>
        </div>
      </div>

      {/* Account Info Card */}
      <div className="overflow-hidden rounded-2xl border border-[#E7DFD0] bg-white">
        <div className="flex items-center gap-2.5 border-b border-[#E7DFD0] px-4 py-3">
          <div className="flex h-8 w-8 items-center justify-center rounded-lg bg-[#FFF1C2] text-[#805B1A]">
            <BadgeCheck className="h-4 w-4" />
          </div>
          <h2 className="text-sm font-extrabold text-[#162F2B]">Account</h2>
        </div>

        <div className="divide-y divide-[#DFE4DE] px-4 text-sm">
          <div className="flex items-center justify-between gap-3 py-3">
            <span className="inline-flex items-center gap-2 text-[#52645F]">
              <Mail className="h-4 w-4" />
              Email
            </span>
            <span className="truncate font-semibold text-[#162F2B]">{user?.email || '—'}</span>
          </div>
          <div className="flex items-center justify-between gap-3 py-3">
            <span className="inline-flex items-center gap-2 text-[#52645F]">
              <Phone className="h-4 w-4" />
              Phone
            </span>
            <span className="font-semibold text-[#162F2B]">{user?.phone || '—'}</span>
          </div>
          <div className="flex items-center justify-between gap-3 py-3">
            <span className="inline-flex items-center gap-2 text-[#52645F]">
              <ShieldCheck className="h-4 w-4" />
              Role
            </span>
            <span className="font-semibold text-[#162F2B]">{roleLabel}</span>
          </div>
        </div>
      </div>

      {/* Assigned Transit Info */}
      {(profile?.assignedBusNumber || profile?.assignedRouteName || assignedRoute?.name) && (
        <div className="overflow-hidden rounded-2xl border border-[#E7DFD0] bg-white">
          <div className="flex items-center gap-2.5 border-b border-[#E7DFD0] px-4 py-3">
            <div className="flex h-8 w-8 items-center justify-center rounded-lg bg-[#E3F3EB] text-[#126548]">
              <Bus className="h-4 w-4" />
            </div>
            <h2 className="text-sm font-extrabold text-[#162F2B]">Assigned Transit</h2>
          </div>

          <div className="divide-y divide-[#DFE4DE] px-4 text-sm">
            {profile?.assignedBusNumber && (
              <div className="flex items-center justify-between gap-3 py-3">
                <span className="inline-flex items-center gap-2 text-[#52645F]">
                  <Bus className="h-4 w-4" />
                  Bus
                </span>
                <span className="font-semibold text-[#162F2B]">{profile.assignedBusNumber}</span>
              </div>
            )}
            {(profile?.assignedRouteName || assignedRoute?.name) && (
              <div className="flex items-center justify-between gap-3 py-3">
                <span className="inline-flex items-center gap-2 text-[#52645F]">
                  <RouteIcon className="h-4 w-4" />
                  Route
                </span>
                <span className="truncate font-semibold text-[#162F2B]">
                  {assignedRoute?.name || profile?.assignedRouteName}
                </span>
              </div>
            )}
            {(profile?.pickupStopName || profile?.dropStopName) && (
              <div className="flex items-center justify-between gap-3 py-3">
                <span className="inline-flex items-center gap-2 text-[#52645F]">
                  <MapPin className="h-4 w-4" />
                  Assigned Stop
                </span>
                <span className="truncate font-semibold text-[#162F2B]">
                  {profile?.pickupStopName || profile?.dropStopName}
                </span>
              </div>
            )}
          </div>
        </div>
      )}

      {/* Alerts Preference Card */}
      <div className="flex items-center justify-between gap-3 rounded-2xl border border-[#E7DFD0] bg-white p-4">
        <div className="flex items-center gap-3 min-w-0">
          <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-xl bg-[#FFF9E8] text-[#B84A24]">
            <Bell className="h-4 w-4" />
          </div>
          <div className="min-w-0">
            <p className="text-sm font-bold text-[#162F2B]">Trip Alert Notifications</p>
            <p className="text-xs text-[#52645F]">
              {notifPerm === 'granted'
                ? 'Browser & device alerts enabled'
                : notifPerm === 'denied'
                  ? 'Blocked in browser settings'
                  : notifPerm === 'unsupported'
                    ? 'In-app alerts active (add to iPhone Home Screen for alerts)'
                    : 'Tap Enable to receive bus start & stop alerts'}
            </p>
          </div>
        </div>
        {notifPerm !== 'granted' && notifPerm !== 'unsupported' && (
          <button
            type="button"
            disabled={enablingAlerts}
            onClick={() => void handleEnableNotifications()}
            className="shrink-0 rounded-xl bg-[#162F2B] px-3 py-2 text-xs font-bold text-white hover:bg-[#20413b] disabled:opacity-50"
          >
            {enablingAlerts ? 'Enabling...' : 'Enable'}
          </button>
        )}
      </div>

      {/* Sign Out Button */}
      <button
        type="button"
        onClick={() => setShowSignOutModal(true)}
        className="flex h-12 w-full items-center justify-center gap-2 rounded-2xl bg-[#FFF0EB] text-sm font-extrabold text-[#983414] transition hover:bg-[#ffe3da]"
      >
        <LogOut className="h-4 w-4" />
        Sign Out
      </button>

      {/* About Button matching Flutter Profile */}
      <div className="flex justify-center pt-2">
        <button
          type="button"
          onClick={() => setShowAboutModal(true)}
          className="inline-flex items-center gap-2 rounded-full border border-[#DFE4DE] bg-[#F3F5F2] px-5 py-2.5 text-xs font-bold text-[#162F2B] hover:bg-[#EAECE8]"
        >
          <Info className="h-4 w-4" />
          About SKH Transit
        </button>
      </div>

      {/* Confirm Sign Out Modal */}
      <AnimatePresence>
        {showSignOutModal && (
          <motion.div
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            transition={{ duration: 0.15 }}
            className="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4 backdrop-blur-sm"
            onClick={() => setShowSignOutModal(false)}
          >
            <motion.div
              initial={{ scale: 0.94, opacity: 0 }}
              animate={{ scale: 1, opacity: 1 }}
              exit={{ scale: 0.94, opacity: 0 }}
              transition={{ duration: 0.16, ease: 'easeOut' }}
              className="w-full max-w-sm rounded-2xl bg-white p-5 shadow-xl"
              onClick={(e) => e.stopPropagation()}
            >
              <h3 className="text-lg font-extrabold text-[#162F2B]">Sign Out</h3>
              <p className="mt-1.5 text-sm text-[#52645F]">
                Sign out of your SKH Transit account on this device?
              </p>
              <div className="mt-5 flex justify-end gap-2">
                <button
                  type="button"
                  onClick={() => setShowSignOutModal(false)}
                  className="rounded-xl px-4 py-2 text-sm font-semibold text-[#52645F] hover:bg-[#F3F5F2]"
                >
                  Cancel
                </button>
                <button
                  type="button"
                  onClick={() => {
                    setShowSignOutModal(false);
                    logout();
                  }}
                  className="rounded-xl bg-[#983414] px-4 py-2 text-sm font-bold text-white hover:bg-[#7d290e]"
                >
                  Sign Out
                </button>
              </div>
            </motion.div>
          </motion.div>
        )}
      </AnimatePresence>

      {/* About Modal matching Flutter AboutScreen */}
      <AnimatePresence>
        {showAboutModal && (
          <motion.div
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            transition={{ duration: 0.15 }}
            className="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4 backdrop-blur-sm"
            onClick={() => setShowAboutModal(false)}
          >
            <motion.div
              initial={{ scale: 0.95, y: 10, opacity: 0 }}
              animate={{ scale: 1, y: 0, opacity: 1 }}
              exit={{ scale: 0.95, y: 10, opacity: 0 }}
              transition={{ duration: 0.18, ease: 'easeOut' }}
              className="max-h-[85vh] w-full max-w-md overflow-y-auto rounded-2xl bg-white p-5 shadow-xl space-y-4"
              onClick={(e) => e.stopPropagation()}
            >
              <div className="flex items-start justify-between gap-2">
                <div className="flex items-center gap-3">
                  <img
                    src="/college-logo.png"
                    alt="Sapkal Knowledge Hub"
                    className="h-11 w-11 rounded-full border border-[#DFE4DE] object-contain"
                  />
                  <div>
                    <h3 className="text-base font-extrabold text-[#162F2B]">SKH Transit</h3>
                    <p className="text-xs text-[#52645F]">Powered by YellowBird &middot; Web App</p>
                  </div>
                </div>
                <button
                  type="button"
                  onClick={() => setShowAboutModal(false)}
                  className="rounded-full p-1 text-[#52645F] hover:bg-[#F3F5F2]"
                  aria-label="Close About dialog"
                >
                  <X className="h-4 w-4" />
                </button>
              </div>

              <div className="rounded-xl bg-[#F3F5F2] p-3.5 text-xs leading-relaxed text-[#162F2B]">
                <p className="font-bold">Smart School &amp; College Transportation Management System</p>
                <p className="mt-1 text-[#52645F]">
                  Sapkal Knowledge Hub – College of Engineering &middot; Academic Year 2026–27
                </p>
              </div>

              <div className="space-y-2 text-xs text-[#162F2B]">
                <p className="font-bold uppercase tracking-wider text-[#52645F]">Developed By</p>
                <p className="font-bold">Sanket D. Zinjurke &amp; Vinod S. Wagh</p>
                <p className="text-[#52645F]">
                  B.E. — Artificial Intelligence &amp; Data Science (AI &amp; DS)
                </p>
              </div>

              <div className="space-y-1 text-xs text-[#162F2B]">
                <p className="font-bold uppercase tracking-wider text-[#52645F]">Academic Guidance</p>
                <p>
                  <strong>Prof. Seema R. Baji</strong> — Project Guide (Head of Dept. AI &amp; Data Science)
                </p>
                <p>
                  <strong>Prof. Ramesh K. Admane</strong> — Project Co-ordinator
                </p>
              </div>

              <div className="space-y-1 text-xs text-[#162F2B]">
                <p className="font-bold uppercase tracking-wider text-[#52645F]">Support</p>
                <p>Sanketzinjurke83@gmail.com</p>
                <p>waghv4339@gmail.com</p>
              </div>

              <p className="border-t border-[#DFE4DE] pt-3 text-center text-[11px] text-[#52645F]">
                &copy; 2026 YellowBird. All Rights Reserved.
              </p>
            </motion.div>
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  );
}
