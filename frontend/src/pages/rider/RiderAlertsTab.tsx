import { useState } from 'react';
import { useNavigate } from 'react-router-dom';
import {
  AlertTriangle,
  Bell,
  Bus,
  CheckCircle2,
  CheckCheck,
  Navigation,
} from 'lucide-react';
import { useRiderPortal } from '@/hooks/useRiderPortal';
import { cn } from '@/lib/utils';

function formatTimeAgo(dt: Date): string {
  const diffSec = Math.max(0, Math.floor((Date.now() - dt.getTime()) / 1000));
  if (diffSec < 60) return 'Just now';
  const diffMin = Math.floor(diffSec / 60);
  if (diffMin < 60) return `${diffMin}m ago`;
  const diffHr = Math.floor(diffMin / 60);
  if (diffHr < 24) return `${diffHr}h ago`;
  return `${Math.floor(diffHr / 24)}d ago`;
}

export function RiderAlertsTab() {
  const navigate = useNavigate();
  const {
    notifications,
    unreadNotificationCount,
    markNotificationRead,
    markAllNotificationsRead,
    openTripById,
  } = useRiderPortal();

  const [unreadOnly, setUnreadOnly] = useState(false);

  const visible = unreadOnly ? notifications.filter((n) => !n.isRead) : notifications;
  const hasUnread = unreadNotificationCount > 0;

  return (
    <div className="space-y-3.5 px-4 py-4">
      <div className="flex items-center justify-between gap-2">
        <h1 className="text-[22px] font-extrabold tracking-tight text-[#162F2B]">
          Trip Alerts
        </h1>
        {hasUnread && (
          <button
            type="button"
            onClick={() => void markAllNotificationsRead()}
            className="inline-flex items-center gap-1.5 rounded-lg px-2.5 py-1.5 text-xs font-bold text-[#126548] hover:bg-[#E3F3EB]/60"
          >
            <CheckCheck className="h-4 w-4" />
            Mark all read
          </button>
        )}
      </div>

      {/* All | Unread Switch */}
      <div className="grid grid-cols-2 rounded-[13px] bg-[#EEF1ED] p-1">
        <button
          type="button"
          onClick={() => setUnreadOnly(false)}
          className={cn(
            'min-h-[40px] rounded-[10px] text-[13px] transition-all',
            !unreadOnly
              ? 'bg-white font-bold text-[#162F2B] shadow-sm'
              : 'font-semibold text-[#52645F]',
          )}
        >
          All ({notifications.length})
        </button>
        <button
          type="button"
          onClick={() => setUnreadOnly(true)}
          className={cn(
            'min-h-[40px] rounded-[10px] text-[13px] transition-all',
            unreadOnly
              ? 'bg-white font-bold text-[#162F2B] shadow-sm'
              : 'font-semibold text-[#52645F]',
          )}
        >
          Unread ({unreadNotificationCount})
        </button>
      </div>

      {visible.length === 0 ? (
        <div className="rounded-2xl border border-[#DFE4DE] bg-[#F3F5F2]/50 px-5 py-10 text-center">
          <Bell className="mx-auto mb-2.5 h-8 w-8 text-[#52645F]" />
          <p className="text-sm font-bold text-[#162F2B]">
            {unreadOnly ? 'No Unread Alerts' : 'No Alerts Yet'}
          </p>
          <p className="mt-1 text-xs text-[#52645F]">
            {unreadOnly ? 'All caught up.' : 'Trip alerts appear here.'}
          </p>
        </div>
      ) : (
        <div className="space-y-2.5">
          {visible.map((item) => {
            let iconBg = 'bg-[#DBEAFE] text-[#1D4ED8]';
            let Icon = Bell;
            if (item.type === 'trip_started') {
              iconBg = 'bg-[#DCFCE7] text-[#15803D]';
              Icon = Navigation;
            } else if (item.type === 'trip_ended') {
              iconBg = 'bg-[#E9EFE6] text-[#35433B]';
              Icon = CheckCircle2;
            } else if (item.type === 'bus_near_stop') {
              iconBg = 'bg-[#FEF3C7] text-[#B45309]';
              Icon = Bus;
            } else if (item.type === 'bus_delayed' || item.type === 'emergency') {
              iconBg = 'bg-[#FEE2E2] text-[#B91C1C]';
              Icon = AlertTriangle;
            }

            return (
              <button
                key={item.id}
                type="button"
                onClick={() => {
                  if (!item.isRead) void markNotificationRead(item.id);
                  if (item.tripId && openTripById(item.tripId)) {
                    navigate('/rider/tracking');
                  }
                }}
                className={cn(
                  'flex w-full items-start gap-3 rounded-2xl border p-3.5 text-left transition',
                  item.isRead
                    ? 'border-[#E7DFD0] bg-white hover:bg-[#F3F5F2]/50'
                    : 'border-[#F9D66F] bg-[#FFF9E8]',
                )}
              >
                <div
                  className={cn(
                    'flex h-10 w-10 shrink-0 items-center justify-center rounded-xl',
                    iconBg,
                  )}
                >
                  <Icon className="h-5 w-5" />
                </div>

                <div className="min-w-0 flex-1">
                  <div className="flex items-start justify-between gap-2">
                    <p className="text-[13.5px] font-extrabold text-[#162F2B] leading-snug">
                      {item.title}
                    </p>
                    <span className="shrink-0 text-[11px] font-medium text-[#817A6D]">
                      {formatTimeAgo(item.createdAt)}
                    </span>
                  </div>
                  <p className="mt-1 text-[12.5px] leading-relaxed text-[#514D43]">
                    {item.message}
                  </p>
                  {!item.isRead && (
                    <span className="mt-2 inline-block rounded-full bg-[#FFF1C2] px-2.5 py-0.5 text-[10.5px] font-bold text-[#805B1A]">
                      Unread
                    </span>
                  )}
                </div>
              </button>
            );
          })}
        </div>
      )}
    </div>
  );
}
