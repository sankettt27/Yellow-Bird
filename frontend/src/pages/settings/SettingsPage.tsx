/**
 * Admin Portal Settings Page — Clean Institution Info / Profile view
 * with explicit Edit mode toggle for contact and institutional details.
 */

import { useState, useEffect, useCallback } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import {
  Building2, Save, MapPin, RefreshCw, Pencil, X,
  Phone, Mail, Globe, Clock, CheckCircle2,
} from 'lucide-react';
import toast from 'react-hot-toast';
import api from '@/lib/api';
import {
  DEFAULT_COLLEGE_COORDS,
  DEFAULT_COLLEGE_NAME,
  resolveCollegeCoords,
} from '@/lib/collegeMarker';

export function SettingsPage() {
  const queryClient = useQueryClient();
  const [isEditing, setIsEditing] = useState(false);

  const [schoolForm, setSchoolForm] = useState({
    name: DEFAULT_COLLEGE_NAME,
    address: '',
    city: 'Nashik',
    state: 'Maharashtra',
    phone: '',
    email: '',
    website: '',
    timezone: 'Asia/Kolkata',
    latitude: DEFAULT_COLLEGE_COORDS[0],
    longitude: DEFAULT_COLLEGE_COORDS[1],
  });

  const { data, isFetching, refetch } = useQuery({
    queryKey: ['admin-settings'],
    queryFn: async () => {
      const res = await api.get('/settings');
      return res.data;
    },
  });

  const syncFormFromServer = useCallback(() => {
    if (!data?.school) return;
    const [defaultLat, defaultLng] = resolveCollegeCoords(
      data.school.latitude,
      data.school.longitude,
    );
    setSchoolForm({
      name: data.school.name || '',
      address: data.school.address || '',
      city: data.school.city || '',
      state: data.school.state || '',
      phone: data.school.phone || '',
      email: data.school.email || '',
      website: data.school.website || '',
      timezone: data.school.timezone || 'Asia/Kolkata',
      latitude: data.school.latitude ?? defaultLat,
      longitude: data.school.longitude ?? defaultLng,
    });
  }, [data]);

  useEffect(() => {
    if (!isEditing) {
      syncFormFromServer();
    }
  }, [data, isEditing, syncFormFromServer]);

  const handleCancelEdit = () => {
    syncFormFromServer();
    setIsEditing(false);
  };

  const saveMutation = useMutation({
    mutationFn: async () => {
      const cleanedSchool = {
        ...schoolForm,
        latitude:
          schoolForm.latitude != null && !isNaN(Number(schoolForm.latitude))
            ? Number(schoolForm.latitude)
            : null,
        longitude:
          schoolForm.longitude != null && !isNaN(Number(schoolForm.longitude))
            ? Number(schoolForm.longitude)
            : null,
      };
      const res = await api.put('/settings', { school: cleanedSchool });
      return res.data;
    },
    retry: 2,
    retryDelay: (attempt) => Math.min(1000 * 2 ** attempt, 5000),
    onSuccess: () => {
      toast.success('Institution profile updated successfully!');
      setIsEditing(false);
      queryClient.invalidateQueries({ queryKey: ['admin-settings'] });
      refetch();
    },
    onError: (err: any) => {
      const detail = err?.response?.data?.detail;
      let message = 'Failed to save settings. Please check server connection.';
      if (typeof detail === 'string') {
        message = detail;
      } else if (Array.isArray(detail)) {
        message = detail
          .map((d: any) => `${d.loc?.[d.loc.length - 1] || 'field'}: ${d.msg}`)
          .join(', ');
      } else if (err.message && !err.response) {
        message = `Network error: ${err.message}. The server may be waking up — please try again in a few seconds.`;
      }
      toast.error(message);
    },
  });

  const displayName = schoolForm.name.trim() || DEFAULT_COLLEGE_NAME;
  const locationLine = [schoolForm.city.trim(), schoolForm.state.trim()]
    .filter(Boolean)
    .join(', ');

  return (
    <div className="p-6 max-w-6xl mx-auto space-y-6">
      {/* Institution Profile Hero Card */}
      <div className="p-6 rounded-2xl bg-white dark:bg-gray-900 border border-gray-200 dark:border-gray-800 shadow-sm">
        <div className="flex flex-col md:flex-row md:items-center justify-between gap-5">
          <div className="flex items-center gap-4">
            <div className="w-16 h-16 rounded-2xl bg-white dark:bg-gray-800 border border-gray-200 dark:border-gray-700 p-2 flex items-center justify-center shadow-sm shrink-0">
              <img
                src="/college-logo.png"
                alt={displayName}
                className="w-full h-full object-contain"
              />
            </div>

            <div className="space-y-1">
              <div className="flex flex-wrap items-center gap-2.5">
                <h1 className="text-xl sm:text-2xl font-bold text-gray-900 dark:text-white">
                  {displayName}
                </h1>
                <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-[11px] font-semibold bg-emerald-50 text-emerald-700 border border-emerald-200 dark:bg-emerald-900/25 dark:text-emerald-400 dark:border-emerald-800/40">
                  <CheckCircle2 className="w-3 h-3" />
                  Active Institution
                </span>
              </div>
              <p className="text-sm text-gray-500 dark:text-gray-400">
                {locationLine ? `${locationLine} • ` : ''}
                {schoolForm.timezone || 'Asia/Kolkata'}
              </p>
            </div>
          </div>

          <div className="flex items-center gap-2.5 self-start md:self-center">
            {!isEditing ? (
              <>
                <button
                  type="button"
                  onClick={() => refetch()}
                  disabled={isFetching}
                  className="p-2.5 rounded-xl border border-gray-200 dark:border-gray-700 hover:bg-gray-50 dark:hover:bg-gray-800 text-gray-600 dark:text-gray-300 transition-colors disabled:opacity-50"
                  title="Refresh Profile"
                >
                  <RefreshCw className={`w-4 h-4 ${isFetching ? 'animate-spin' : ''}`} />
                </button>
                <button
                  type="button"
                  onClick={() => setIsEditing(true)}
                  className="flex items-center gap-2 px-4 py-2.5 rounded-xl bg-gray-900 dark:bg-brand-500 text-white font-semibold text-xs sm:text-sm hover:bg-gray-800 dark:hover:bg-brand-600 shadow-sm transition-colors"
                >
                  <Pencil className="w-3.5 h-3.5" />
                  Edit Profile
                </button>
              </>
            ) : (
              <>
                <button
                  type="button"
                  onClick={handleCancelEdit}
                  disabled={saveMutation.isPending}
                  className="flex items-center gap-1.5 px-4 py-2.5 rounded-xl border border-gray-200 dark:border-gray-700 text-gray-700 dark:text-gray-300 font-semibold text-xs sm:text-sm hover:bg-gray-50 dark:hover:bg-gray-800 transition-colors disabled:opacity-50"
                >
                  <X className="w-4 h-4" />
                  Cancel
                </button>
                <button
                  type="button"
                  onClick={() => saveMutation.mutate()}
                  disabled={saveMutation.isPending}
                  className="flex items-center gap-2 px-5 py-2.5 rounded-xl bg-gradient-to-r from-brand-500 to-amber-500 text-white font-semibold text-xs sm:text-sm hover:from-brand-600 hover:to-amber-600 shadow-md shadow-brand-500/20 transition-all disabled:opacity-50"
                >
                  <Save className="w-4 h-4" />
                  {saveMutation.isPending ? 'Saving...' : 'Save Changes'}
                </button>
              </>
            )}
          </div>
        </div>
      </div>

      {/* Contact & Institution Information */}
      <div className="p-6 rounded-2xl bg-white dark:bg-gray-900 border border-gray-200 dark:border-gray-800 shadow-sm space-y-5">
        <div className="flex items-center justify-between border-b border-gray-100 dark:border-gray-800 pb-3.5">
          <div className="flex items-center gap-2.5">
            <Building2 className="w-5 h-5 text-brand-500" />
            <div>
              <h2 className="text-base font-bold text-gray-900 dark:text-white">
                Institution Details
              </h2>
              <p className="text-xs text-gray-500">
                Contact and campus information displayed across SKH Transit portals
              </p>
            </div>
          </div>
          {isEditing && (
            <span className="text-[11px] font-semibold px-2.5 py-1 rounded-full bg-amber-50 text-amber-700 border border-amber-200 dark:bg-amber-900/20 dark:text-amber-400 dark:border-amber-800/40">
              Editing Mode
            </span>
          )}
        </div>

        {!isEditing ? (
          <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-4">
            <ProfileInfoTile
              icon={Building2}
              label="Institution Name"
              value={displayName}
            />
            <ProfileInfoTile
              icon={Phone}
              label="Support Phone"
              value={schoolForm.phone || 'Not provided'}
              muted={!schoolForm.phone}
            />
            <ProfileInfoTile
              icon={Mail}
              label="Admin Email"
              value={schoolForm.email || 'Not provided'}
              muted={!schoolForm.email}
            />
            <ProfileInfoTile
              icon={Globe}
              label="Official Website"
              value={schoolForm.website || 'Not provided'}
              muted={!schoolForm.website}
              href={schoolForm.website}
            />
            <ProfileInfoTile
              icon={Clock}
              label="Timezone"
              value={schoolForm.timezone || 'Asia/Kolkata'}
            />
            <ProfileInfoTile
              icon={MapPin}
              label="City & State"
              value={locationLine || 'Not specified'}
              muted={!locationLine}
            />
            <div className="md:col-span-2 lg:col-span-3 p-4 rounded-xl bg-gray-50/80 dark:bg-gray-800/40 border border-gray-100 dark:border-gray-800 flex items-start gap-3">
              <div className="w-8 h-8 rounded-lg bg-white dark:bg-gray-800 border border-gray-200 dark:border-gray-700 flex items-center justify-center text-gray-500 shrink-0 mt-0.5">
                <MapPin className="w-4 h-4 text-brand-500" />
              </div>
              <div className="min-w-0">
                <p className="text-[11px] font-semibold uppercase tracking-wide text-gray-400">
                  Campus Address
                </p>
                <p className="text-sm font-semibold text-gray-900 dark:text-white mt-0.5 break-words">
                  {schoolForm.address.trim() || 'Address not configured'}
                </p>
              </div>
            </div>
          </div>
        ) : (
          <div className="grid grid-cols-1 md:grid-cols-2 gap-4 text-sm">
            <div>
              <label className="block text-xs font-semibold text-gray-700 dark:text-gray-300 mb-1.5">
                College / Institution Name
              </label>
              <input
                type="text"
                value={schoolForm.name}
                onChange={(e) => setSchoolForm({ ...schoolForm, name: e.target.value })}
                placeholder="e.g. Sapkal Knowledge Hub"
                className="w-full px-4 py-2.5 rounded-xl border border-gray-300 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-gray-900 dark:text-white outline-none focus:ring-2 focus:ring-brand-500/30"
              />
            </div>

            <div>
              <label className="block text-xs font-semibold text-gray-700 dark:text-gray-300 mb-1.5">
                Support Phone
              </label>
              <input
                type="text"
                value={schoolForm.phone}
                onChange={(e) => setSchoolForm({ ...schoolForm, phone: e.target.value })}
                placeholder="e.g. +91-253-2355000"
                className="w-full px-4 py-2.5 rounded-xl border border-gray-300 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-gray-900 dark:text-white outline-none focus:ring-2 focus:ring-brand-500/30"
              />
            </div>

            <div>
              <label className="block text-xs font-semibold text-gray-700 dark:text-gray-300 mb-1.5">
                Admin Email
              </label>
              <input
                type="email"
                value={schoolForm.email}
                onChange={(e) => setSchoolForm({ ...schoolForm, email: e.target.value })}
                placeholder="e.g. admin@campus.edu.in"
                className="w-full px-4 py-2.5 rounded-xl border border-gray-300 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-gray-900 dark:text-white outline-none focus:ring-2 focus:ring-brand-500/30"
              />
            </div>

            <div>
              <label className="block text-xs font-semibold text-gray-700 dark:text-gray-300 mb-1.5">
                Official Website
              </label>
              <input
                type="text"
                value={schoolForm.website}
                onChange={(e) => setSchoolForm({ ...schoolForm, website: e.target.value })}
                placeholder="https://..."
                className="w-full px-4 py-2.5 rounded-xl border border-gray-300 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-gray-900 dark:text-white outline-none focus:ring-2 focus:ring-brand-500/30"
              />
            </div>

            <div className="md:col-span-2">
              <label className="block text-xs font-semibold text-gray-700 dark:text-gray-300 mb-1.5">
                Campus Address
              </label>
              <input
                type="text"
                value={schoolForm.address}
                onChange={(e) => setSchoolForm({ ...schoolForm, address: e.target.value })}
                placeholder="Street, Campus Locality"
                className="w-full px-4 py-2.5 rounded-xl border border-gray-300 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-gray-900 dark:text-white outline-none focus:ring-2 focus:ring-brand-500/30"
              />
            </div>

            <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
              <div>
                <label className="block text-xs font-semibold text-gray-700 dark:text-gray-300 mb-1.5">
                  City
                </label>
                <input
                  type="text"
                  value={schoolForm.city}
                  onChange={(e) => setSchoolForm({ ...schoolForm, city: e.target.value })}
                  placeholder="Nashik"
                  className="w-full px-4 py-2.5 rounded-xl border border-gray-300 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-gray-900 dark:text-white outline-none focus:ring-2 focus:ring-brand-500/30"
                />
              </div>

              <div>
                <label className="block text-xs font-semibold text-gray-700 dark:text-gray-300 mb-1.5">
                  State
                </label>
                <input
                  type="text"
                  value={schoolForm.state}
                  onChange={(e) => setSchoolForm({ ...schoolForm, state: e.target.value })}
                  placeholder="Maharashtra"
                  className="w-full px-4 py-2.5 rounded-xl border border-gray-300 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-gray-900 dark:text-white outline-none focus:ring-2 focus:ring-brand-500/30"
                />
              </div>
            </div>

            <div>
              <label className="block text-xs font-semibold text-gray-700 dark:text-gray-300 mb-1.5">
                Timezone
              </label>
              <select
                value={schoolForm.timezone}
                onChange={(e) => setSchoolForm({ ...schoolForm, timezone: e.target.value })}
                className="w-full px-4 py-2.5 rounded-xl border border-gray-300 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-gray-900 dark:text-white outline-none focus:ring-2 focus:ring-brand-500/30"
              >
                <option value="Asia/Kolkata">Asia/Kolkata (IST - UTC+5:30)</option>
                <option value="UTC">UTC (Coordinated Universal Time)</option>
                <option value="America/New_York">America/New_York (EST)</option>
                <option value="Europe/London">Europe/London (GMT)</option>
              </select>
            </div>
          </div>
        )}
      </div>

      {isEditing && (
        <div className="p-4 rounded-2xl bg-white dark:bg-gray-900 border border-gray-200 dark:border-gray-800 shadow-sm flex flex-col sm:flex-row sm:items-center justify-between gap-3">
          <span className="text-xs text-gray-500">
            Save your updates to apply them across SKH Transit portals.
          </span>
          <div className="flex items-center gap-2.5">
            <button
              type="button"
              onClick={handleCancelEdit}
              disabled={saveMutation.isPending}
              className="px-4 py-2.5 rounded-xl border border-gray-200 dark:border-gray-700 text-xs font-semibold text-gray-700 dark:text-gray-300 hover:bg-gray-50 dark:hover:bg-gray-800 transition-colors disabled:opacity-50"
            >
              Cancel
            </button>
            <button
              type="button"
              onClick={() => saveMutation.mutate()}
              disabled={saveMutation.isPending}
              className="flex items-center justify-center gap-2 px-6 py-2.5 rounded-xl bg-gradient-to-r from-brand-500 to-amber-500 text-white font-bold text-xs sm:text-sm hover:from-brand-600 hover:to-amber-600 shadow-md shadow-brand-500/25 transition-all disabled:opacity-50"
            >
              <Save className="w-4 h-4" />
              {saveMutation.isPending ? 'Saving...' : 'Save Changes'}
            </button>
          </div>
        </div>
      )}
    </div>
  );
}

function ProfileInfoTile({
  icon: Icon,
  label,
  value,
  muted = false,
  href,
}: {
  icon: React.ElementType;
  label: string;
  value: string;
  muted?: boolean;
  href?: string;
}) {
  return (
    <div className="p-4 rounded-xl bg-gray-50/80 dark:bg-gray-800/40 border border-gray-100 dark:border-gray-800 flex items-start gap-3">
      <div className="w-8 h-8 rounded-lg bg-white dark:bg-gray-800 border border-gray-200 dark:border-gray-700 flex items-center justify-center shrink-0 mt-0.5">
        <Icon className="w-4 h-4 text-brand-500" />
      </div>
      <div className="min-w-0 flex-1">
        <p className="text-[11px] font-semibold uppercase tracking-wide text-gray-400">
          {label}
        </p>
        {href && !muted ? (
          <a
            href={href.startsWith('http') ? href : `https://${href}`}
            target="_blank"
            rel="noreferrer"
            className="text-sm font-semibold text-brand-600 dark:text-brand-400 hover:underline mt-0.5 block truncate"
          >
            {value}
          </a>
        ) : (
          <p
            className={`text-sm font-semibold mt-0.5 truncate ${
              muted
                ? 'text-gray-400 dark:text-gray-500 font-medium'
                : 'text-gray-900 dark:text-white'
            }`}
          >
            {value}
          </p>
        )}
      </div>
    </div>
  );
}
