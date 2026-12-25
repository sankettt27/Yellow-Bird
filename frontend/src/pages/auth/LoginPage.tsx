/**
 * Login Page — premium glass-morphism design with animated bus illustration.
 * Fully responsive: PC shows split layout, mobile shows stacked branding header + form.
 */

import { useState, useEffect } from 'react';
import { useNavigate } from 'react-router-dom';
import { motion } from 'framer-motion';
import { Eye, EyeOff, AlertCircle, ArrowRight, MapPin, Bell, Users, Shield, Smartphone, User as UserIcon, Lock } from 'lucide-react';
import { useForm } from 'react-hook-form';
import { zodResolver } from '@hookform/resolvers/zod';
import { z } from 'zod';
import { useAuthStore } from '@/stores/authStore';
import { ROLES } from '@/lib/constants';

const loginSchema = z.object({
  email: z.string().min(1, 'Please enter your email'),
  password: z.string().min(6, 'Password must be at least 6 characters'),
});

type LoginForm = z.infer<typeof loginSchema>;

export function LoginPage({ appMode = 'unified' }: { appMode?: 'mobile' | 'admin' | 'unified' }) {
  const navigate = useNavigate();
  const { login, logout, isLoading, error, clearError, isAuthenticated, user } = useAuthStore();
  const [showPassword, setShowPassword] = useState(false);
  const [roleError, setRoleError] = useState<string | null>(null);

  const defaultEmail = appMode === 'admin' ? 'admin@greenfield.edu.in' : '';
  const defaultPassword = appMode === 'admin' ? 'admin123' : '';

  const {
    register,
    handleSubmit,
    formState: { errors },
  } = useForm<LoginForm>({
    resolver: zodResolver(loginSchema),
    defaultValues: {
      email: defaultEmail,
      password: defaultPassword,
    },
  });

  useEffect(() => {
    if (isAuthenticated && user) {
      if (appMode === 'mobile') {
        if ((user.role === ROLES.DRIVER || user.role === ROLES.BUS_COORDINATOR)) {
          navigate('/driver', { replace: true });
        } else if (user.role === ROLES.PARENT) {
          navigate('/parent', { replace: true });
        } else {
          setRoleError('This app is for Drivers and Parents only. Please use the Admin Portal.');
          logout();
        }
      } else if (appMode === 'admin') {
        if (user.role === ROLES.SUPER_ADMIN || user.role === ROLES.SCHOOL_ADMIN) {
          navigate('/admin/dashboard', { replace: true });
        } else {
          setRoleError('This portal is for Administrators only. Please use the SKH Transit App.');
          logout();
        }
      } else {
        const redirectPath = (user.role === ROLES.DRIVER || user.role === ROLES.BUS_COORDINATOR)
          ? '/driver'
          : user.role === ROLES.PARENT
            ? '/parent'
            : '/dashboard';
        navigate(redirectPath, { replace: true });
      }
    }
  }, [isAuthenticated, user, navigate, appMode]);

  const onSubmit = async (data: LoginForm) => {
    clearError();
    setRoleError(null);
    try {
      await login(data);
    } catch {
      // Handled by store
    }
  };

  const features = [
    { icon: MapPin, label: 'Live GPS Tracking' },
    { icon: Bell, label: 'Parent Alerts' },
    { icon: Users, label: 'Driver Portal' },
    { icon: Shield, label: 'Route Management' },
  ];

  if (appMode === 'mobile') {
    return (
      <div
        className="yb-login-mobile min-h-screen w-full flex flex-col justify-between bg-white relative overflow-x-hidden"
        style={{ minHeight: '100dvh' }}
      >
        {/* Main centered content */}
        <div
          className="flex-1 flex flex-col items-center justify-center w-full px-7 pt-8 pb-6 z-10"
          style={{ paddingTop: 'max(2.25rem, env(safe-area-inset-top, 0px) + 1rem)' }}
        >
          <motion.div
            initial={{ opacity: 0, y: 12 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ duration: 0.45 }}
            className="w-full max-w-[360px] flex flex-col items-center"
          >
            {/* Sapkal College Crest + Centered YellowBird Wordmark */}
            <div className="flex flex-col items-center mb-9">
              <img
                src="/college-logo.png"
                alt="Late G. N. Sapkal College of Engineering"
                className="w-[138px] h-[138px] object-contain drop-shadow-[0_4px_12px_rgba(0,0,0,0.06)]"
              />

              <div className="mt-4 flex flex-col items-center">
                <div className="text-[30px] leading-none font-extrabold italic tracking-tight text-center">
                  <span className="text-[#22252A]">SKH </span>
                  <span className="text-[#F5B71A]">Transit</span>
                </div>
                <svg
                  viewBox="0 0 180 14"
                  className="w-40 h-3 mt-1.5 overflow-visible"
                  fill="none"
                  aria-hidden="true"
                >
                  <path
                    d="M6 10.5C58 2 122 2 174 10.5"
                    stroke="#F5B71A"
                    strokeWidth="3.2"
                    strokeLinecap="round"
                  />
                </svg>
                <p className="text-[11px] font-semibold text-[#6B7280] mt-1">
                  Powered by YellowBird
                </p>
              </div>
            </div>

            {/* Auth / Role Error Alerts */}
            {(roleError || error) && (
              <motion.div
                initial={{ opacity: 0, y: -6 }}
                animate={{ opacity: 1, y: 0 }}
                className="w-full flex items-start gap-2.5 px-4 py-3 rounded-2xl bg-red-50 border border-red-200 mb-4"
              >
                <AlertCircle className="w-4 h-4 text-red-500 flex-shrink-0 mt-0.5" />
                <p className="text-xs font-medium text-red-600 leading-relaxed">
                  {roleError || error}
                </p>
              </motion.div>
            )}

            {/* Pill Login Form */}
            <form onSubmit={handleSubmit(onSubmit)} className="w-full space-y-4" noValidate>
              {/* Email Address Pill */}
              <div>
                <div className="relative flex items-center h-[54px] rounded-full bg-white border border-[#ECE8DF] shadow-[0_4px_16px_rgba(0,0,0,0.06)] focus-within:border-[#F5B71A] focus-within:ring-2 focus-within:ring-[#F5B71A]/20 transition-all overflow-hidden">
                  <span
                    className="w-[5px] h-8 rounded-r-full bg-[#F5B71A] shrink-0"
                    aria-hidden="true"
                  />
                  <UserIcon className="w-[19px] h-[19px] text-[#353942] stroke-[1.8] ml-3.5 shrink-0" />
                  <input
                    type="email"
                    {...register('email')}
                    className="w-full h-full bg-transparent px-3.5 pr-5 text-[15px] text-[#22252A] placeholder:text-[#4F545E] outline-none"
                    placeholder="Email Address"
                    autoComplete="email"
                    inputMode="email"
                  />
                </div>
                {errors.email && (
                  <p className="mt-1.5 pl-5 text-xs text-red-500 flex items-center gap-1">
                    <AlertCircle className="w-3 h-3 shrink-0" />
                    {errors.email.message}
                  </p>
                )}
              </div>

              {/* Password Pill */}
              <div>
                <div className="relative flex items-center h-[54px] rounded-full bg-white border border-[#ECE8DF] shadow-[0_4px_16px_rgba(0,0,0,0.06)] focus-within:border-[#F5B71A] focus-within:ring-2 focus-within:ring-[#F5B71A]/20 transition-all overflow-hidden">
                  <span
                    className="w-[5px] h-8 rounded-r-full bg-[#F5B71A] shrink-0"
                    aria-hidden="true"
                  />
                  <Lock className="w-[19px] h-[19px] text-[#353942] stroke-[1.8] ml-3.5 shrink-0" />
                  <input
                    type={showPassword ? 'text' : 'password'}
                    {...register('password')}
                    className="w-full h-full bg-transparent px-3.5 pr-12 text-[15px] text-[#22252A] placeholder:text-[#4F545E] outline-none"
                    placeholder="Password"
                    autoComplete="current-password"
                  />
                  <button
                    type="button"
                    onClick={() => setShowPassword(!showPassword)}
                    aria-label={showPassword ? 'Hide password' : 'Show password'}
                    className="absolute right-3.5 top-1/2 -translate-y-1/2 p-1.5 rounded-full text-[#353942] hover:bg-stone-100 transition-colors"
                  >
                    {showPassword ? <EyeOff className="w-[19px] h-[19px]" /> : <Eye className="w-[19px] h-[19px]" />}
                  </button>
                </div>
                {errors.password && (
                  <p className="mt-1.5 pl-5 text-xs text-red-500 flex items-center gap-1">
                    <AlertCircle className="w-3 h-3 shrink-0" />
                    {errors.password.message}
                  </p>
                )}
              </div>

              {/* Forgot Password Link */}
              <div className="flex justify-end pt-0.5 pb-1">
                <button
                  type="button"
                  onClick={() => navigate('/forgot-password')}
                  className="text-[13.5px] font-medium text-[#B84A24] hover:text-[#983918] active:opacity-75 transition-colors"
                >
                  Forgot Password?
                </button>
              </div>

              {/* Primary Login CTA Button */}
              <motion.button
                type="submit"
                disabled={isLoading}
                whileTap={{ scale: 0.985 }}
                className="w-full h-[54px] rounded-full bg-[#B84A24] hover:bg-[#A63F1C] text-white font-semibold text-[16.5px] shadow-[0_8px_20px_rgba(184,74,36,0.28)] flex items-center justify-center gap-2 transition-all disabled:opacity-60 disabled:cursor-not-allowed"
              >
                {isLoading ? (
                  <div className="w-5 h-5 border-2 border-white/35 border-t-white rounded-full animate-spin" />
                ) : (
                  <>
                    <span>Login</span>
                    <ArrowRight className="w-[18px] h-[18px] stroke-[2.2]" />
                  </>
                )}
              </motion.button>
            </form>
          </motion.div>
        </div>

        {/* Bottom Layered Cream + Golden Yellow Wave */}
        <div className="w-full shrink-0 pointer-events-none select-none leading-none">
          <svg
            viewBox="0 0 1440 210"
            className="block w-full h-[84px] sm:h-[110px]"
            preserveAspectRatio="none"
            aria-hidden="true"
          >
            <path
              d="M0,45 C310,135 580,155 880,95 C1120,48 1310,20 1440,58 L1440,210 L0,210 Z"
              fill="#FDF0D1"
            />
            <path
              d="M0,210 L0,185 C340,215 620,170 900,115 C1140,68 1320,58 1440,88 L1440,210 Z"
              fill="#F7B718"
            />
          </svg>
        </div>
      </div>
    );
  }

  return (
    <div className="yb-login min-h-screen flex flex-col lg:flex-row overflow-auto" style={{ minHeight: '100dvh' }}>
      {/* ====================== LEFT PANEL — Desktop Branding ====================== */}
      <div className="hidden lg:flex lg:w-[55%] relative overflow-hidden">
        <div className="absolute inset-0 bg-gradient-to-br from-[#F7C948] via-[#E8B638] to-[#F4A261]" />

        {/* Grid pattern overlay */}
        <div
          className="absolute inset-0 opacity-10"
          style={{
            backgroundImage: 'radial-gradient(circle at 1px 1px, white 1px, transparent 1px)',
            backgroundSize: '40px 40px',
          }}
        />

        {/* Floating glass shapes */}
        <motion.div
          animate={{ y: [0, -20, 0], rotate: [0, 5, 0] }}
          transition={{ duration: 6, repeat: Infinity, ease: 'easeInOut' }}
          className="absolute top-20 right-32 w-40 h-40 rounded-3xl bg-white/10 backdrop-blur-xl border border-white/20"
        />
        <motion.div
          animate={{ y: [0, 15, 0], rotate: [0, -3, 0] }}
          transition={{ duration: 8, repeat: Infinity, ease: 'easeInOut' }}
          className="absolute bottom-32 left-24 w-56 h-56 rounded-full bg-white/5 backdrop-blur-xl border border-white/10"
        />
        <motion.div
          animate={{ x: [0, 10, 0], y: [0, -10, 0] }}
          transition={{ duration: 7, repeat: Infinity, ease: 'easeInOut' }}
          className="absolute top-1/2 right-16 w-24 h-24 rounded-2xl bg-white/8 backdrop-blur-xl border border-white/15"
        />

        <div className="relative z-10 flex flex-col justify-center px-16 text-[#35433B]">
          <motion.div
            initial={{ opacity: 0, y: 20 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ duration: 0.6 }}
          >
            {/* Logo */}
            <div className="flex items-center gap-3 mb-10">
              <div className="w-14 h-14 rounded-2xl bg-[#FFF9ED] flex items-center justify-center shadow-lg border border-white/60 overflow-hidden p-1.5">
                <img src="/bus-icon-192.png" alt="SKH Transit" className="w-full h-full object-contain" />
              </div>
              <div>
                <span className="text-2xl font-bold tracking-tight">SKH Transit</span>
                <p className="text-xs text-[#35433B]/65 font-medium">Powered by YellowBird</p>
              </div>
            </div>

            {/* Headline */}
            <h2 className="text-5xl font-bold leading-tight mb-4">
              Real-Time School Bus<br />
              Tracking Platform
            </h2>
            <p className="text-[#35433B]/75 text-lg leading-relaxed max-w-md mb-12">
              Track every bus in real-time using just a smartphone.
              No GPS hardware required. Built for modern schools.
            </p>

            {/* Feature pills */}
            <div className="flex flex-wrap gap-3">
              {features.map(({ icon: Icon, label }) => (
                <span
                  key={label}
                  className="flex items-center gap-2 px-4 py-2.5 rounded-full bg-white/45 backdrop-blur-sm text-sm font-medium border border-white/50 text-[#35433B]"
                >
                  <Icon className="w-4 h-4" />
                  {label}
                </span>
              ))}
            </div>
          </motion.div>
        </div>
      </div>

      {/* ====================== MOBILE BRANDING HEADER ====================== */}
      <div className="lg:hidden relative overflow-hidden">
        <div className="absolute inset-0 bg-gradient-to-br from-amber-500 via-brand-500 to-amber-700" />
        {/* Grid pattern overlay */}
        <div
          className="absolute inset-0 opacity-10"
          style={{
            backgroundImage: 'radial-gradient(circle at 1px 1px, white 1px, transparent 1px)',
            backgroundSize: '32px 32px',
          }}
        />

        {/* Small floating shapes for mobile */}
        <motion.div
          animate={{ y: [0, -8, 0] }}
          transition={{ duration: 5, repeat: Infinity, ease: 'easeInOut' }}
          className="absolute top-4 right-8 w-16 h-16 rounded-2xl bg-white/10 backdrop-blur-xl border border-white/20"
        />
        <motion.div
          animate={{ y: [0, 6, 0] }}
          transition={{ duration: 6, repeat: Infinity, ease: 'easeInOut' }}
          className="absolute bottom-4 left-6 w-20 h-20 rounded-full bg-white/5 backdrop-blur-xl border border-white/10"
        />

        <div className="relative z-10 px-6 pt-12 pb-8 text-[#35433B]" style={{ paddingTop: 'max(3rem, env(safe-area-inset-top, 12px) + 2rem)' }}>
          <motion.div
            initial={{ opacity: 0, y: 10 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ duration: 0.5 }}
          >
            {/* Logo row */}
            <div className="flex items-center gap-3 mb-4">
              <div className="w-11 h-11 rounded-xl bg-[#FFF9ED] flex items-center justify-center shadow-lg border border-white/50 overflow-hidden p-1">
                <img src="/bus-icon-192.png" alt="SKH Transit" className="w-full h-full object-contain" />
              </div>
              <div>
                <span className="text-xl font-bold tracking-tight">SKH Transit</span>
                <p className="text-[10px] text-[#35433B]/65 font-medium leading-tight">Powered by YellowBird</p>
              </div>
            </div>

            {/* Tagline */}
            <h2 className="text-2xl font-bold leading-snug mb-2">
              Real-Time School Bus<br />
              Tracking Platform
            </h2>
            <p className="text-[#35433B]/75 text-sm leading-relaxed max-w-sm mb-5">
              Track every bus in real-time. No GPS hardware required.
            </p>

            {/* Horizontal scroll feature pills on mobile */}
            <div className="flex gap-2 overflow-x-auto pb-1 -mx-1 px-1 scrollbar-hide">
              {features.map(({ icon: Icon, label }) => (
                <span
                  key={label}
                  className="flex items-center gap-1.5 px-3 py-1.5 rounded-full bg-white/45 backdrop-blur-sm text-xs font-medium whitespace-nowrap border border-white/50 text-[#35433B]"
                >
                  <Icon className="w-3 h-3 flex-shrink-0" />
                  {label}
                </span>
              ))}
            </div>
          </motion.div>
        </div>

        {/* Curved bottom edge for smooth transition to form */}
        <div className="absolute bottom-0 left-0 right-0 h-6 bg-[#FFFDF8] rounded-t-[28px]" />
      </div>

      {/* ====================== RIGHT PANEL — Login Form ====================== */}
      <div className="flex-1 flex items-center justify-center px-5 sm:px-8 py-8 lg:py-0 bg-[#FFFDF8]">
        <motion.div
          initial={{ opacity: 0, y: 16 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.5, delay: 0.15 }}
          className="w-full max-w-md"
        >
          {/* Heading */}
          <h1 className="text-2xl sm:text-3xl font-bold text-[#35433B] mb-1.5">
            {appMode === 'admin' ? 'Admin Portal' : 'Welcome back'}
          </h1>
          <p className="text-[#817A6D] text-sm sm:text-base mb-7">
            {appMode === 'admin' ? 'Sign in with your administrator account' : 'Sign in to your account to continue'}
          </p>

          {/* Role Error Alert */}
          {roleError && (
            <motion.div
              initial={{ opacity: 0, y: -8 }}
              animate={{ opacity: 1, y: 0 }}
              className="flex items-start gap-3 p-4 rounded-xl bg-amber-50 dark:bg-amber-500/10 border border-amber-200 dark:border-amber-500/20 mb-5"
            >
              <AlertCircle className="w-5 h-5 text-amber-500 flex-shrink-0 mt-0.5" />
              <p className="text-sm text-amber-700 dark:text-amber-400">{roleError}</p>
            </motion.div>
          )}

          {/* Error Alert */}
          {error && (
            <motion.div
              initial={{ opacity: 0, y: -8 }}
              animate={{ opacity: 1, y: 0 }}
              className="flex items-start gap-3 p-4 rounded-xl bg-red-50 dark:bg-red-500/10 border border-red-200 dark:border-red-500/20 mb-5"
            >
              <AlertCircle className="w-5 h-5 text-red-500 flex-shrink-0 mt-0.5" />
              <p className="text-sm text-red-600 dark:text-red-400">{error}</p>
            </motion.div>
          )}

          {/* Login Form */}
          <form onSubmit={handleSubmit(onSubmit)} className="space-y-5">
            {/* Email */}
            <div>
              <label className="block text-sm font-medium text-[#514D43] mb-2">
                Email Address
              </label>
              <div className="relative">
                <input
                  type="email"
                  {...register('email')}
                  className="w-full px-4 py-3.5 sm:py-3 rounded-xl border border-[#E7DFD0] bg-[#FFFEFA] text-[#35433B] text-sm sm:text-base outline-none focus:ring-2 focus:ring-brand-500/30 focus:border-brand-500 focus:bg-white transition-all placeholder:text-gray-400"
                  placeholder="you@school.edu"
                  autoComplete="email"
                  inputMode="email"
                />
              </div>
              {errors.email && (
                <p className="mt-1.5 text-xs text-red-500 flex items-center gap-1">
                  <AlertCircle className="w-3 h-3" />
                  {errors.email.message}
                </p>
              )}
            </div>

            {/* Password */}
            <div>
              <div className="flex items-center justify-between mb-2">
                <label className="text-sm font-medium text-[#514D43]">
                  Password
                </label>
                <button
                  type="button"
                  onClick={() => navigate(appMode === 'admin' ? '/admin/forgot-password' : '/forgot-password')}
                  className="text-xs text-brand-600 hover:text-brand-700 dark:text-brand-400 font-medium transition-colors"
                >
                  Forgot password?
                </button>
              </div>
              <div className="relative">
                <input
                  type={showPassword ? 'text' : 'password'}
                  {...register('password')}
                  className="w-full px-4 py-3.5 sm:py-3 rounded-xl border border-gray-300 dark:border-gray-700 bg-gray-50 dark:bg-gray-800/60 text-gray-900 dark:text-white text-sm sm:text-base outline-none focus:ring-2 focus:ring-brand-500/30 focus:border-brand-500 focus:bg-white dark:focus:bg-gray-800 transition-all pr-12 placeholder:text-gray-400"
                  placeholder="••••••••"
                  autoComplete="current-password"
                />
                <button
                  type="button"
                  onClick={() => setShowPassword(!showPassword)}
                  className="absolute right-3 top-1/2 -translate-y-1/2 p-1.5 rounded-lg text-gray-400 hover:text-gray-600 dark:hover:text-gray-300 hover:bg-gray-100 dark:hover:bg-gray-700 transition-all"
                >
                  {showPassword ? <EyeOff className="w-4 h-4" /> : <Eye className="w-4 h-4" />}
                </button>
              </div>
              {errors.password && (
                <p className="mt-1.5 text-xs text-red-500 flex items-center gap-1">
                  <AlertCircle className="w-3 h-3" />
                  {errors.password.message}
                </p>
              )}
            </div>

            {/* Submit */}
            <motion.button
              type="submit"
              disabled={isLoading}
              whileTap={{ scale: 0.98 }}
              className="w-full flex items-center justify-center gap-2 py-3.5 sm:py-3 rounded-xl bg-[#35433B] hover:bg-[#27342D] text-white font-semibold text-sm sm:text-base transition-all disabled:opacity-60 disabled:cursor-not-allowed shadow-lg shadow-[#35433B]/15 hover:shadow-xl hover:shadow-[#35433B]/20 active:shadow-md"
            >
              {isLoading ? (
                <div className="w-5 h-5 border-2 border-white/30 border-t-white rounded-full animate-spin" />
              ) : (
                <>
                  Sign In <ArrowRight className="w-4 h-4" />
                </>
              )}
            </motion.button>
          </form>

          {/* New School Registration Link */}
          <div className="mt-4 pt-4 border-t border-gray-100 dark:border-gray-800 text-center">
            <p className="text-xs sm:text-sm text-gray-600 dark:text-gray-400">
              New School Institution?{' '}
              <button
                type="button"
                onClick={() => navigate(appMode === 'admin' ? '/admin/register' : '/register-school')}
                className="font-bold text-brand-600 hover:text-brand-700 dark:text-brand-400 hover:underline inline-flex items-center gap-1"
              >
                Register New School & Admin →
              </button>
            </p>
          </div>

          {/* Download Mobile App Link */}
          <div className="mt-3 text-center">
            <a
              href="/download"
              className="inline-flex items-center gap-1.5 text-xs font-bold bg-amber-500/10 hover:bg-amber-500/20 text-amber-700 dark:text-amber-400 px-3.5 py-1.5 rounded-xl border border-amber-500/30 shadow-sm transition-all"
            >
              <Smartphone className="w-3.5 h-3.5 text-amber-600 dark:text-amber-400" />
              Download Android App (.apk) →
            </a>
          </div>

          {/* Quick Admin Portal Link */}
          {appMode !== 'admin' && (
            <div className="mt-4 text-center">
              <a
                href="/admin"
                className="inline-flex items-center gap-1.5 text-xs font-semibold text-brand-600 hover:text-brand-700 dark:text-brand-400 hover:underline bg-brand-50 dark:bg-brand-500/10 px-3 py-1.5 rounded-lg border border-brand-200 dark:border-brand-500/20 transition-all"
              >
                <Shield className="w-3.5 h-3.5" />
                Switch to Dedicated Admin Portal (/admin) →
              </a>
            </div>
          )}

          {/* Demo Credentials */}
          <div className="mt-6 p-4 rounded-xl bg-gradient-to-br from-gray-50 to-gray-100/50 dark:from-gray-800/60 dark:to-gray-800/30 border border-gray-200 dark:border-gray-700/50">
            <div className="flex items-center justify-between mb-3">
              <p className="text-xs font-semibold text-gray-500 dark:text-gray-400 uppercase tracking-wider flex items-center gap-1.5">
                <Shield className="w-3.5 h-3.5" />
                Demo Credentials
              </p>
              <a href="/admin" className="text-[11px] font-bold text-brand-600 dark:text-brand-400 hover:underline">
                /admin link
              </a>
            </div>
            <div className="grid grid-cols-1 gap-2 text-xs text-gray-600 dark:text-gray-300">
              <div className="flex items-center gap-2 p-2 rounded-lg bg-white/60 dark:bg-gray-700/30">
                <span className="px-2 py-0.5 rounded-md bg-purple-100 dark:bg-purple-500/20 text-purple-700 dark:text-purple-300 font-semibold text-[10px] uppercase">Super</span>
                <span className="truncate">superadmin@smarttransport.com / admin123</span>
              </div>
              <div className="flex items-center gap-2 p-2 rounded-lg bg-white/60 dark:bg-gray-700/30">
                <span className="px-2 py-0.5 rounded-md bg-blue-100 dark:bg-blue-500/20 text-blue-700 dark:text-blue-300 font-semibold text-[10px] uppercase">Admin</span>
                <span className="truncate">admin@greenfield.edu.in / admin123</span>
              </div>
              <div className="flex items-center gap-2 p-2 rounded-lg bg-white/60 dark:bg-gray-700/30">
                <span className="px-2 py-0.5 rounded-md bg-green-100 dark:bg-green-500/20 text-green-700 dark:text-green-300 font-semibold text-[10px] uppercase">Driver</span>
                <span className="truncate">driver1@greenfield.edu.in / driver123</span>
              </div>
              <div className="flex items-center gap-2 p-2 rounded-lg bg-white/60 dark:bg-gray-700/30">
                <span className="px-2 py-0.5 rounded-md bg-amber-100 dark:bg-amber-500/20 text-amber-700 dark:text-amber-300 font-semibold text-[10px] uppercase">Parent</span>
                <span className="truncate">parent1@gmail.com / parent123</span>
              </div>
            </div>
          </div>

          {/* Bottom safe area spacer for mobile */}
          <div className="h-6 lg:h-0" style={{ paddingBottom: 'env(safe-area-inset-bottom, 0px)' }} />
        </motion.div>
      </div>
    </div>
  );
}
