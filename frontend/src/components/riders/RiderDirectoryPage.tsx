/**
 * Shared Rider Directory Page for Students and Staff — unified CRUD,
 * login credential provisioning (with password visibility toggle),
 * and bulk Excel (.xlsx) import + template download.
 */

import { useState, useRef, useEffect } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import {
  Search, Plus, Pencil, Trash2, Bus, X, Users, Upload, FileSpreadsheet,
  ChevronLeft, ChevronRight, RefreshCw, Eye, EyeOff, Mail, Route as RouteIcon, Download,
} from 'lucide-react';
import toast from 'react-hot-toast';
import api from '@/lib/api';
import { useAuthStore } from '@/stores/authStore';
import type { Student, Staff, PaginatedResponse, Bus as BusType, Route as RouteType } from '@/types';

type RiderMode = 'student' | 'staff';
type RiderRecord = Student | Staff;

interface UploadResult {
  message: string;
  added: number;
  skipped: number;
  errors?: string[];
  warnings?: string[];
}

const MODE_CONFIG = {
  student: {
    endpoint: '/students',
    queryKey: 'students',
    title: 'Students Roster',
    subtitle: 'Manage student profiles, login credentials, assigned buses, and bus routes',
    addLabel: 'Add Student',
    modalCreateTitle: 'Enroll New Student',
    modalEditTitle: 'Edit Student Info',
    saveCreateLabel: 'Add Student',
    emptyLabel: 'No students found',
    emptyHint: 'Add a student or upload an Excel roster to get started.',
    searchPlaceholder: 'Search by student name, class, or email...',
    uploadTitle: 'Bulk Upload Students',
    templateFilename: 'yellowbird_students_template.xlsx',
    excelCols: ['Full Name', 'Class', 'Assigned Bus', 'Assigned Bus Route', 'Email', 'Password'],
    includeClass: true,
    singular: 'student',
  },
  staff: {
    endpoint: '/staff',
    queryKey: 'staff',
    title: 'Staff Directory',
    subtitle: 'Manage staff members, login credentials, assigned buses, and bus routes',
    addLabel: 'Add Staff',
    modalCreateTitle: 'Enroll New Staff',
    modalEditTitle: 'Edit Staff Info',
    saveCreateLabel: 'Add Staff',
    emptyLabel: 'No staff members found',
    emptyHint: 'Enroll a staff member or upload an Excel sheet to get started.',
    searchPlaceholder: 'Search by staff name or email...',
    uploadTitle: 'Bulk Upload Staff',
    templateFilename: 'yellowbird_staff_template.xlsx',
    excelCols: ['Full Name', 'Assigned Bus', 'Assigned Bus Route', 'Email', 'Password'],
    includeClass: false,
    singular: 'staff member',
  },
} as const;

export function RiderDirectoryPage({ mode }: { mode: RiderMode }) {
  const cfg = MODE_CONFIG[mode];
  const { user } = useAuthStore();
  const queryClient = useQueryClient();
  const [page, setPage] = useState(1);
  const [pageSize, setPageSize] = useState(20);
  const [search, setSearch] = useState('');
  const [showCreateModal, setShowCreateModal] = useState(false);
  const [showUploadModal, setShowUploadModal] = useState(false);
  const [editItem, setEditItem] = useState<RiderRecord | null>(null);

  const { data, isLoading, refetch, isFetching } = useQuery<PaginatedResponse<RiderRecord>>({
    queryKey: [cfg.queryKey, page, pageSize, search],
    queryFn: async () => {
      const params = new URLSearchParams({ page: String(page), page_size: String(pageSize) });
      if (search) params.set('search', search);
      const res = await api.get(`${cfg.endpoint}?${params}`);
      return res.data;
    },
  });

  const { data: busesData } = useQuery<PaginatedResponse<BusType>>({
    queryKey: ['buses-all'],
    queryFn: async () => {
      const res = await api.get('/buses?page_size=100');
      return res.data;
    },
  });

  const { data: routesData } = useQuery<PaginatedResponse<RouteType>>({
    queryKey: ['routes-all'],
    queryFn: async () => {
      const res = await api.get('/routes?page_size=100');
      return res.data;
    },
  });

  const createMutation = useMutation({
    mutationFn: (formData: any) =>
      api.post(cfg.endpoint, { ...formData, school_id: user?.school_id }),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: [cfg.queryKey] });
      queryClient.invalidateQueries({ queryKey: ['users'] });
      setShowCreateModal(false);
      toast.success(`${mode === 'student' ? 'Student' : 'Staff member'} enrolled with login access`);
    },
    onError: (err: any) => toast.error(err.response?.data?.detail || `Failed to enroll ${cfg.singular}`),
  });

  const updateMutation = useMutation({
    mutationFn: ({ id, ...formData }: any) => api.patch(`${cfg.endpoint}/${id}`, formData),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: [cfg.queryKey] });
      queryClient.invalidateQueries({ queryKey: ['users'] });
      setEditItem(null);
      toast.success(`${mode === 'student' ? 'Student' : 'Staff'} details updated`);
    },
    onError: (err: any) => toast.error(err.response?.data?.detail || `Failed to update ${cfg.singular}`),
  });

  const deleteMutation = useMutation({
    mutationFn: (id: string) => api.delete(`${cfg.endpoint}/${id}`),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: [cfg.queryKey] });
      queryClient.invalidateQueries({ queryKey: ['users'] });
      toast.success(`${mode === 'student' ? 'Student' : 'Staff member'} removed`);
    },
    onError: (err: any) => toast.error(err.response?.data?.detail || `Failed to remove ${cfg.singular}`),
  });

  const items = data?.items ?? [];
  const buses = busesData?.items ?? [];
  const routes = (routesData?.items ?? []).filter((r) => r.is_active !== false);

  return (
    <div className="p-6 space-y-6">
      <div className="flex items-start justify-between gap-4 flex-wrap">
        <div>
          <h1 className="text-2xl font-bold text-gray-900 dark:text-white">{cfg.title}</h1>
          <p className="text-sm text-gray-500 dark:text-gray-400 mt-1">{cfg.subtitle}</p>
        </div>
        <div className="flex gap-3">
          <button
            onClick={() => refetch()}
            disabled={isFetching}
            className="flex items-center gap-2 px-3 py-2.5 bg-gray-100 hover:bg-gray-200 dark:bg-gray-800 dark:hover:bg-gray-700 text-gray-700 dark:text-gray-200 rounded-xl text-sm font-medium transition-colors"
            title="Refresh"
          >
            <RefreshCw className={`w-4 h-4 ${isFetching ? 'animate-spin text-brand-500' : ''}`} />
            <span className="hidden sm:inline">Refresh</span>
          </button>
          <button
            onClick={() => setShowUploadModal(true)}
            className="flex items-center gap-2 px-4 py-2.5 bg-gray-100 hover:bg-gray-200 dark:bg-gray-800 dark:hover:bg-gray-700 text-gray-700 dark:text-gray-200 rounded-xl text-sm font-medium transition-colors"
          >
            <Upload className="w-4 h-4" />
            Upload Excel
          </button>
          <button
            onClick={() => setShowCreateModal(true)}
            className="flex items-center gap-2 px-4 py-2.5 bg-brand-500 hover:bg-brand-600 text-white rounded-xl text-sm font-medium shadow-sm transition-colors"
          >
            <Plus className="w-4 h-4" />
            {cfg.addLabel}
          </button>
        </div>
      </div>

      <div className="bg-white dark:bg-gray-800 rounded-xl border border-gray-100 dark:border-gray-700 p-4">
        <div className="relative">
          <Search className="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-gray-400" />
          <input
            value={search}
            onChange={(e) => {
              setSearch(e.target.value);
              setPage(1);
            }}
            placeholder={cfg.searchPlaceholder}
            className="w-full pl-9 pr-4 py-2 rounded-xl border border-gray-200 dark:border-gray-700 bg-gray-50 dark:bg-gray-700/50 text-sm text-gray-900 dark:text-white"
          />
        </div>
      </div>

      {isLoading ? (
        <div className="space-y-3">
          {Array.from({ length: 5 }).map((_, i) => (
            <div key={i} className="h-16 bg-gray-100 dark:bg-gray-800 rounded-xl animate-pulse" />
          ))}
        </div>
      ) : items.length === 0 ? (
        <div className="text-center py-16 bg-white dark:bg-gray-800 rounded-2xl border border-gray-100 dark:border-gray-700">
          <Users className="w-12 h-12 text-gray-300 mx-auto mb-3" />
          <p className="text-gray-500 dark:text-gray-400 font-medium">{cfg.emptyLabel}</p>
          <p className="text-xs text-gray-400 mt-1">{cfg.emptyHint}</p>
        </div>
      ) : (
        <div className="bg-white dark:bg-gray-800 rounded-2xl border border-gray-100 dark:border-gray-700 overflow-hidden shadow-sm">
          <div className="divide-y divide-gray-100 dark:divide-gray-700/60">
            {items.map((item) => {
              const studentClass = cfg.includeClass ? (item as Student).class_name : null;
              const busLabel = item.assigned_bus_id
                ? (buses.find((b) => b.id === item.assigned_bus_id)?.bus_number ?? 'Assigned')
                : 'No Bus';
              const routeLabel = item.assigned_route_id
                ? ((routesData?.items ?? []).find((r) => r.id === item.assigned_route_id)?.name ?? 'Assigned')
                : 'Unassigned';

              return (
                <div
                  key={item.id}
                  className="p-4 flex items-center justify-between gap-4 hover:bg-gray-50/80 dark:hover:bg-gray-700/30 transition-colors"
                >
                  <div className="flex items-center gap-4 min-w-0">
                    <div className="w-10 h-10 rounded-xl bg-brand-50 dark:bg-brand-900/20 flex items-center justify-center text-brand-600 font-bold text-sm shrink-0">
                      {item.full_name.charAt(0).toUpperCase()}
                    </div>
                    <div className="min-w-0">
                      <div className="flex items-center gap-2 flex-wrap">
                        <span className="font-semibold text-gray-900 dark:text-white truncate">
                          {item.full_name}
                        </span>
                        {cfg.includeClass && studentClass && (
                          <span className="text-xs bg-gray-100 dark:bg-gray-700 text-gray-600 dark:text-gray-300 px-2 py-0.5 rounded-md font-medium">
                            {studentClass}
                          </span>
                        )}
                      </div>
                      <div className="flex items-center flex-wrap gap-x-4 gap-y-1 text-xs text-gray-500 dark:text-gray-400 mt-1">
                        <span className="flex items-center gap-1">
                          <Mail className="w-3.5 h-3.5" />
                          {item.email ? (
                            <span className="text-gray-700 dark:text-gray-200 font-medium">{item.email}</span>
                          ) : (
                            <span className="text-amber-500 font-medium">No Login Email</span>
                          )}
                        </span>
                        <span>•</span>
                        <span className="flex items-center gap-1">
                          <Bus className="w-3.5 h-3.5" />
                          {busLabel}
                        </span>
                        <span>•</span>
                        <span className="flex items-center gap-1">
                          <RouteIcon className="w-3.5 h-3.5" />
                          <span className={item.assigned_route_id ? 'text-brand-600 font-medium' : 'text-amber-500 font-medium'}>
                            {routeLabel}
                          </span>
                        </span>
                      </div>
                    </div>
                  </div>

                  <div className="flex items-center gap-2 shrink-0">
                    <button
                      onClick={() => setEditItem(item)}
                      className="p-1.5 rounded-lg text-gray-400 hover:text-brand-600 hover:bg-brand-50 dark:hover:bg-brand-900/20"
                      title="Edit"
                    >
                      <Pencil className="w-4 h-4" />
                    </button>
                    <button
                      onClick={() => deleteMutation.mutate(item.id)}
                      className="p-1.5 rounded-lg text-gray-400 hover:text-red-600 hover:bg-red-50 dark:hover:bg-red-900/20"
                      title="Delete"
                    >
                      <Trash2 className="w-4 h-4" />
                    </button>
                  </div>
                </div>
              );
            })}
          </div>
        </div>
      )}

      {/* Pagination Footer */}
      {!isLoading && data && data.total > 0 && (
        <div className="flex flex-col sm:flex-row items-center justify-between gap-4 px-5 py-3 border border-gray-100 dark:border-gray-700 rounded-2xl bg-white dark:bg-gray-800 shadow-sm">
          <div className="flex items-center gap-3">
            <p className="text-xs text-gray-500 dark:text-gray-400">
              Showing <span className="font-semibold text-gray-900 dark:text-white">{(page - 1) * pageSize + 1}–{Math.min(page * pageSize, data.total)}</span> of <span className="font-semibold text-gray-900 dark:text-white">{data.total}</span> {mode === 'student' ? 'students' : 'staff'}
            </p>
            <div className="flex items-center gap-1.5 text-xs text-gray-400">
              <span>Show</span>
              <select
                value={pageSize}
                onChange={(e) => { setPageSize(Number(e.target.value)); setPage(1); }}
                className="bg-gray-50 dark:bg-gray-700 border border-gray-200 dark:border-gray-600 rounded-lg px-2 py-1 text-xs text-gray-700 dark:text-gray-200 focus:outline-none"
              >
                <option value={20}>20</option>
                <option value={50}>50</option>
                <option value={100}>100</option>
              </select>
            </div>
          </div>

          <div className="flex items-center gap-1">
            <button
              onClick={() => setPage((p) => Math.max(1, p - 1))}
              disabled={page === 1}
              className="p-1.5 rounded-lg text-gray-400 hover:text-gray-600 hover:bg-gray-100 dark:hover:bg-gray-700 disabled:opacity-40 disabled:cursor-not-allowed transition-colors"
            >
              <ChevronLeft className="w-4 h-4" />
            </button>
            {Array.from({ length: Math.min(data.total_pages, 7) }, (_, i) => {
              const p = data.total_pages <= 7 ? i + 1 : page <= 4 ? i + 1 : page + i - 3;
              return p <= data.total_pages && p > 0 ? (
                <button
                  key={p}
                  onClick={() => setPage(p)}
                  className={`w-7 h-7 rounded-lg text-xs font-medium transition-colors ${
                    p === page
                      ? 'bg-brand-500 text-white'
                      : 'text-gray-500 hover:bg-gray-100 dark:hover:bg-gray-700 dark:text-gray-400'
                  }`}
                >
                  {p}
                </button>
              ) : null;
            })}
            <button
              onClick={() => setPage((p) => Math.min(data.total_pages, p + 1))}
              disabled={page >= data.total_pages}
              className="p-1.5 rounded-lg text-gray-400 hover:text-gray-600 hover:bg-gray-100 dark:hover:bg-gray-700 disabled:opacity-40 disabled:cursor-not-allowed transition-colors"
            >
              <ChevronRight className="w-4 h-4" />
            </button>
          </div>
        </div>
      )}

      {(showCreateModal || editItem) && (
        <RiderModal
          mode={mode}
          item={editItem}
          buses={buses}
          routes={routes}
          isPending={createMutation.isPending || updateMutation.isPending}
          onClose={() => { setShowCreateModal(false); setEditItem(null); }}
          onSubmit={(formData) => {
            if (editItem) updateMutation.mutate({ id: editItem.id, ...formData });
            else createMutation.mutate(formData);
          }}
        />
      )}

      {showUploadModal && (
        <RiderUploadModal
          mode={mode}
          onClose={() => setShowUploadModal(false)}
          onSuccess={() => {
            queryClient.invalidateQueries({ queryKey: [cfg.queryKey] });
            queryClient.invalidateQueries({ queryKey: ['users'] });
            refetch();
          }}
        />
      )}
    </div>
  );
}

function RiderModal({
  mode,
  item,
  buses,
  routes,
  isPending,
  onClose,
  onSubmit,
}: {
  mode: RiderMode;
  item: RiderRecord | null;
  buses: BusType[];
  routes: RouteType[];
  isPending: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
}) {
  const cfg = MODE_CONFIG[mode];
  const isEditing = Boolean(item);
  const needsInitialPassword = !isEditing || !item?.email;

  const [fullName, setFullName] = useState(item?.full_name ?? '');
  const [className, setClassName] = useState(
    cfg.includeClass && item ? ((item as Student).class_name ?? '') : ''
  );
  const [assignedBusId, setAssignedBusId] = useState(item?.assigned_bus_id ?? '');
  const [assignedRouteId, setAssignedRouteId] = useState(item?.assigned_route_id ?? '');
  const [email, setEmail] = useState(item?.email ?? '');
  const [password, setPassword] = useState('');
  const [showPassword, setShowPassword] = useState(false);

  const handleSave = () => {
    const cleanName = fullName.trim();
    const cleanEmail = email.trim().toLowerCase();
    const cleanPassword = password.trim();

    if (cleanName.length < 2) {
      toast.error('Please enter Full Name (at least 2 characters)');
      return;
    }

    if (!isEditing) {
      if (!cleanEmail || !cleanEmail.includes('@')) {
        toast.error('Please enter a valid login email');
        return;
      }
      if (cleanPassword.length < 6) {
        toast.error('Password must be at least 6 characters');
        return;
      }
    } else if (cleanPassword && cleanPassword.length < 6) {
      toast.error('New password must be at least 6 characters');
      return;
    } else if (!item?.email && cleanEmail && cleanPassword.length < 6) {
      toast.error('Enter a password (min 6 characters) to activate login');
      return;
    }

    const payload: Record<string, any> = {
      full_name: cleanName,
      assigned_bus_id: assignedBusId || null,
      assigned_route_id: assignedRouteId || null,
    };

    if (cfg.includeClass) {
      payload.class_name = className.trim() || null;
      if (!isEditing) {
        payload.drop_stop_id = null;
      }
    }

    if (cleanEmail) {
      payload.email = cleanEmail;
    }
    if (cleanPassword) {
      payload.password = cleanPassword;
    }

    onSubmit(payload);
  };

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/50 backdrop-blur-sm">
      <div className="w-full max-w-md bg-white dark:bg-gray-900 rounded-2xl p-6 space-y-4 border border-gray-100 dark:border-gray-800 shadow-2xl max-h-[92vh] overflow-y-auto">
        <div className="flex items-center justify-between border-b border-gray-100 dark:border-gray-800 pb-3">
          <h3 className="font-bold text-gray-900 dark:text-white">
            {isEditing ? cfg.modalEditTitle : cfg.modalCreateTitle}
          </h3>
          <button onClick={onClose} className="p-1 rounded-lg text-gray-400 hover:bg-gray-100 dark:hover:bg-gray-800">
            <X className="w-5 h-5" />
          </button>
        </div>

        <div className="space-y-4">
          <div>
            <label className="block text-xs font-semibold text-gray-600 dark:text-gray-300 mb-1">Full Name *</label>
            <input
              value={fullName}
              onChange={(e) => setFullName(e.target.value)}
              placeholder={mode === 'student' ? 'e.g. Aarav Sharma' : 'e.g. Priya Kulkarni'}
              className="w-full px-3 py-2 rounded-xl border border-gray-200 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-sm text-gray-900 dark:text-white"
            />
          </div>

          {cfg.includeClass && (
            <div>
              <label className="block text-xs font-semibold text-gray-600 dark:text-gray-300 mb-1">Class</label>
              <input
                value={className}
                onChange={(e) => setClassName(e.target.value)}
                placeholder="e.g. Grade 8 / SY AI&DS"
                className="w-full px-3 py-2 rounded-xl border border-gray-200 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-sm text-gray-900 dark:text-white"
              />
            </div>
          )}

          <div>
            <label className="block text-xs font-semibold text-gray-600 dark:text-gray-300 mb-1">Assigned Bus</label>
            <SearchableSelect
              value={assignedBusId}
              onChange={setAssignedBusId}
              placeholder="No Bus Assigned"
              options={buses.map((b) => ({
                label: `${b.bus_number} (${b.capacity} seats)`,
                value: b.id,
              }))}
            />
          </div>

          <div>
            <label className="block text-xs font-semibold text-gray-600 dark:text-gray-300 mb-1">Assigned Bus Route</label>
            <SearchableSelect
              value={assignedRouteId}
              onChange={setAssignedRouteId}
              placeholder="None"
              options={routes.map((r) => ({
                label: r.name,
                value: r.id,
              }))}
            />
            <p className="text-[10px] text-gray-400 mt-1">Designated route for trip tracking & start alerts</p>
          </div>

          <div>
            <label className="block text-xs font-semibold text-gray-600 dark:text-gray-300 mb-1">
              Email {needsInitialPassword ? '*' : ''}
            </label>
            <input
              type="email"
              value={email}
              onChange={(e) => setEmail(e.target.value)}
              placeholder={mode === 'student' ? 'student@school.edu.in' : 'staff@school.edu.in'}
              className="w-full px-3 py-2 rounded-xl border border-gray-200 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-sm text-gray-900 dark:text-white"
            />
          </div>

          <div>
            <label className="block text-xs font-semibold text-gray-600 dark:text-gray-300 mb-1">
              Password {isEditing && item?.email ? '(Optional — leave blank to keep)' : '*'}
            </label>
            <div className="relative">
              <input
                type={showPassword ? 'text' : 'password'}
                value={password}
                onChange={(e) => setPassword(e.target.value)}
                placeholder={isEditing && item?.email ? 'Enter new password to reset' : 'Min 6 characters'}
                className="w-full px-3 py-2 pr-10 rounded-xl border border-gray-200 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-sm text-gray-900 dark:text-white"
              />
              <button
                type="button"
                onClick={() => setShowPassword((prev) => !prev)}
                aria-label={showPassword ? 'Hide password' : 'Show password'}
                className="absolute right-2.5 top-1/2 -translate-y-1/2 p-1 text-gray-400 hover:text-gray-700 dark:hover:text-gray-200"
              >
                {showPassword ? <EyeOff className="w-4 h-4" /> : <Eye className="w-4 h-4" />}
              </button>
            </div>
          </div>

          <div className="flex gap-3 pt-2">
            <button
              type="button"
              onClick={onClose}
              className="flex-1 py-2.5 rounded-xl border border-gray-200 dark:border-gray-700 text-sm font-medium text-gray-600 dark:text-gray-300"
            >
              Cancel
            </button>
            <button
              type="button"
              disabled={isPending}
              onClick={handleSave}
              className="flex-1 py-2.5 rounded-xl bg-brand-500 hover:bg-brand-600 text-white text-sm font-medium disabled:opacity-60"
            >
              {isPending ? 'Saving...' : isEditing ? 'Save Changes' : cfg.saveCreateLabel}
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}

function RiderUploadModal({
  mode,
  onClose,
  onSuccess,
}: {
  mode: RiderMode;
  onClose: () => void;
  onSuccess: () => void;
}) {
  const cfg = MODE_CONFIG[mode];
  const [file, setFile] = useState<File | null>(null);
  const [isUploading, setIsUploading] = useState(false);
  const [isDownloadingTemplate, setIsDownloadingTemplate] = useState(false);
  const [uploadResult, setUploadResult] = useState<UploadResult | null>(null);

  const handleDownloadTemplate = async () => {
    if (isDownloadingTemplate) return;
    setIsDownloadingTemplate(true);
    try {
      const res = await api.get(`${cfg.endpoint}/template`, { responseType: 'blob' });
      const url = window.URL.createObjectURL(new Blob([res.data]));
      const link = document.createElement('a');
      link.href = url;
      link.setAttribute('download', cfg.templateFilename);
      document.body.appendChild(link);
      link.click();
      link.remove();
      window.URL.revokeObjectURL(url);
    } catch {
      toast.error('Failed to download Excel template');
    } finally {
      setIsDownloadingTemplate(false);
    }
  };

  const handleUpload = async () => {
    if (!file || isUploading) return;
    setIsUploading(true);
    setUploadResult(null);
    const formData = new FormData();
    formData.append('file', file);

    try {
      const res = await api.post<UploadResult>(`${cfg.endpoint}/upload`, formData, {
        headers: { 'Content-Type': 'multipart/form-data' },
        timeout: 180000,
      });
      setUploadResult(res.data);
      toast.success(res.data.message || 'Upload completed');
      onSuccess();
    } catch (err: any) {
      toast.error(err.response?.data?.detail || `Failed to upload ${mode}`);
    } finally {
      setIsUploading(false);
    }
  };

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/50 backdrop-blur-sm">
      <div className="w-full max-w-md bg-white dark:bg-gray-900 rounded-2xl p-6 space-y-4 border border-gray-100 dark:border-gray-800 shadow-2xl max-h-[90vh] overflow-y-auto">
        <div className="flex items-center justify-between border-b border-gray-100 dark:border-gray-800 pb-3">
          <h2 className="text-lg font-bold text-gray-900 dark:text-white flex items-center gap-2">
            <Upload className="w-5 h-5 text-brand-500" />
            {cfg.uploadTitle}
          </h2>
          <button onClick={onClose} className="p-1 rounded-lg hover:bg-gray-100 dark:hover:bg-gray-800 transition-colors">
            <X className="w-5 h-5 text-gray-500" />
          </button>
        </div>

        <div className="space-y-4">
          <div className="p-4 bg-brand-50 dark:bg-brand-900/20 border border-brand-100 dark:border-brand-900 rounded-xl">
            <p className="text-xs text-brand-700 dark:text-brand-300 mb-2">
              <strong>Excel (.xlsx) Column Headers:</strong> Full Name, Email, and Password are required; Assigned Bus and Assigned Bus Route match by bus number / route name.
            </p>
            <div className="flex gap-1.5 flex-wrap mb-3">
              {cfg.excelCols.map((col) => (
                <span key={col} className="px-2 py-1 bg-white dark:bg-gray-800 rounded border border-brand-200 dark:border-brand-700 text-xs font-mono">
                  {col}
                </span>
              ))}
            </div>
            <button
              type="button"
              onClick={handleDownloadTemplate}
              disabled={isDownloadingTemplate}
              className="text-xs text-brand-600 dark:text-brand-400 font-bold hover:underline flex items-center gap-1.5 disabled:opacity-60"
            >
              <Download className="w-3.5 h-3.5" />
              <FileSpreadsheet className="w-3.5 h-3.5" />
              {isDownloadingTemplate ? 'Downloading...' : 'Download Excel Template (.xlsx)'}
            </button>
          </div>

          <div>
            <label className="block text-sm font-semibold text-gray-700 dark:text-gray-300 mb-1.5">
              Select Excel File (.xlsx)
            </label>
            <input
              type="file"
              accept=".xlsx"
              onChange={(e) => setFile(e.target.files?.[0] || null)}
              className="block w-full text-sm text-gray-500 dark:text-gray-400
                file:mr-4 file:py-2.5 file:px-4
                file:rounded-xl file:border-0
                file:text-sm file:font-semibold
                file:bg-brand-50 file:text-brand-700
                dark:file:bg-brand-900/30 dark:file:text-brand-400
                hover:file:bg-brand-100 dark:hover:file:bg-brand-900/50
                border border-gray-200 dark:border-gray-700 rounded-xl
                cursor-pointer
              "
            />
          </div>

          {uploadResult && (
            <div className="p-3 rounded-xl border border-gray-200 dark:border-gray-700 bg-gray-50 dark:bg-gray-800/70 space-y-2 text-xs">
              <p className="font-semibold text-gray-800 dark:text-gray-100">{uploadResult.message}</p>
              {uploadResult.warnings && uploadResult.warnings.length > 0 && (
                <div className="text-amber-600 dark:text-amber-400 space-y-0.5">
                  {uploadResult.warnings.map((w, idx) => (
                    <div key={idx}>• {w}</div>
                  ))}
                </div>
              )}
              {uploadResult.errors && uploadResult.errors.length > 0 && (
                <div className="text-red-600 dark:text-red-400 space-y-0.5">
                  {uploadResult.errors.map((err, idx) => (
                    <div key={idx}>• {err}</div>
                  ))}
                </div>
              )}
            </div>
          )}
        </div>

        <div className="pt-2 flex gap-3">
          <button
            type="button"
            onClick={onClose}
            className="flex-1 py-2.5 rounded-xl border border-gray-200 dark:border-gray-700 text-gray-600 dark:text-gray-300 font-medium hover:bg-gray-50 dark:hover:bg-gray-800 transition-colors"
          >
            {uploadResult ? 'Done' : 'Cancel'}
          </button>
          <button
            type="button"
            onClick={handleUpload}
            disabled={!file || isUploading}
            className="flex-1 py-2.5 rounded-xl bg-brand-500 hover:bg-brand-600 text-white font-bold shadow-sm transition-colors disabled:opacity-50 flex justify-center items-center gap-2"
          >
            {isUploading ? (
              <><span className="w-4 h-4 border-2 border-white/50 border-t-white rounded-full animate-spin" /> Uploading...</>
            ) : (
              'Upload'
            )}
          </button>
        </div>
      </div>
    </div>
  );
}

function SearchableSelect({
  options,
  value,
  onChange,
  placeholder,
}: {
  options: { label: string; value: string }[];
  value: string;
  onChange: (val: string) => void;
  placeholder: string;
}) {
  const [isOpen, setIsOpen] = useState(false);
  const [search, setSearch] = useState('');
  const wrapperRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    function handleClickOutside(event: MouseEvent) {
      if (wrapperRef.current && !wrapperRef.current.contains(event.target as Node)) {
        setIsOpen(false);
      }
    }
    document.addEventListener('mousedown', handleClickOutside);
    return () => document.removeEventListener('mousedown', handleClickOutside);
  }, []);

  const filteredOptions = options.filter((opt) =>
    opt.label.toLowerCase().includes(search.toLowerCase())
  );

  const selectedOption = options.find((opt) => opt.value === value);

  return (
    <div className="relative w-full" ref={wrapperRef}>
      <div
        onClick={() => setIsOpen(!isOpen)}
        className="w-full px-3 py-2 rounded-xl border border-gray-200 dark:border-gray-700 bg-gray-50 dark:bg-gray-800 text-sm flex items-center justify-between cursor-pointer focus:ring-2 focus:ring-brand-500/40"
      >
        <span className={selectedOption ? 'text-gray-900 dark:text-gray-100 truncate' : 'text-gray-500 truncate'}>
          {selectedOption ? selectedOption.label : placeholder}
        </span>
        <span className="text-gray-400 text-[10px] ml-2">▼</span>
      </div>

      {isOpen && (
        <div className="absolute z-[60] w-full mt-1 bg-white dark:bg-gray-800 border border-gray-200 dark:border-gray-700 rounded-xl shadow-lg max-h-60 flex flex-col overflow-hidden">
          <div className="p-2 border-b border-gray-100 dark:border-gray-700">
            <input
              type="text"
              autoFocus
              className="w-full px-3 py-1.5 bg-gray-50 dark:bg-gray-900 border border-gray-200 dark:border-gray-700 rounded-lg text-sm focus:outline-none focus:ring-2 focus:ring-brand-500/40"
              placeholder="Search..."
              value={search}
              onChange={(e) => setSearch(e.target.value)}
            />
          </div>
          <div className="overflow-y-auto p-1">
            <div
              className={`px-3 py-2 text-sm rounded-lg cursor-pointer hover:bg-gray-100 dark:hover:bg-gray-700 ${value === '' ? 'bg-brand-50 text-brand-600 dark:bg-brand-900/30' : 'text-gray-700 dark:text-gray-200'}`}
              onClick={() => { onChange(''); setIsOpen(false); setSearch(''); }}
            >
              {placeholder}
            </div>
            {filteredOptions.length === 0 ? (
              <div className="px-3 py-2 text-sm text-gray-400 text-center">No results found</div>
            ) : (
              filteredOptions.map((opt) => (
                <div
                  key={opt.value}
                  className={`px-3 py-2 text-sm rounded-lg cursor-pointer hover:bg-gray-100 dark:hover:bg-gray-700 truncate ${value === opt.value ? 'bg-brand-50 text-brand-600 dark:bg-brand-900/30 font-medium' : 'text-gray-700 dark:text-gray-200'}`}
                  onClick={() => { onChange(opt.value); setIsOpen(false); setSearch(''); }}
                >
                  {opt.label}
                </div>
              ))
            )}
          </div>
        </div>
      )}
    </div>
  );
}
