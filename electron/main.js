/**
 * Electron Main Process for YellowBird Admin Portal.
 * Launches the desktop application window for school administrators.
 */

const { app, BrowserWindow, Menu, shell } = require('electron');
const path = require('path');

let mainWindow = null;

const isDev = process.env.NODE_ENV === 'development';
const ADMIN_WEB_URL = process.env.ADMIN_URL || 'https://yellow-bird-eosin.vercel.app/admin';

let docsWindow = null;

function getDocumentationUrl() {
  if (isDev) {
    return 'http://localhost:5173/admin/documentation';
  }
  const baseUrl = ADMIN_WEB_URL.replace(/\/admin\/?$/, '');
  return `${baseUrl}/admin/documentation`;
}

function openDocumentationWindow() {
  if (docsWindow && !docsWindow.isDestroyed()) {
    if (docsWindow.isMinimized()) docsWindow.restore();
    docsWindow.focus();
    return;
  }

  docsWindow = new BrowserWindow({
    width: 1120,
    height: 800,
    minWidth: 720,
    minHeight: 540,
    title: 'SKH Transit Documentation — Powered by YellowBird',
    icon: path.join(__dirname, 'icon.ico'),
    backgroundColor: '#ffffff',
    autoHideMenuBar: true,
    webPreferences: {
      nodeIntegration: false,
      contextIsolation: true,
      sandbox: true,
    },
  });

  docsWindow.setMenuBarVisibility(false);

  docsWindow.webContents.setWindowOpenHandler(({ url }) => {
    if (url.startsWith('http://') || url.startsWith('https://') || url.startsWith('mailto:')) {
      shell.openExternal(url);
    }
    return { action: 'deny' };
  });

  let loadedOfflineFallback = false;
  docsWindow.webContents.on('did-fail-load', () => {
    if (loadedOfflineFallback || !docsWindow || docsWindow.isDestroyed()) return;
    loadedOfflineFallback = true;
    const offlineHtml = [
      '<!doctype html><html><head><meta charset="utf-8">',
      '<title>SKH Transit Documentation</title>',
      '<style>',
      'body{margin:0;padding:48px 24px;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;background:#fff;color:#0f172a;line-height:1.6}',
      'main{max-width:860px;margin:0 auto}',
      'h1{font-size:28px;margin:0 0 8px}',
      'h2{font-size:18px;margin:28px 0 10px;border-bottom:1px solid #e2e8f0;padding-bottom:6px}',
      '.muted{color:#475569;font-size:14px}',
      '.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(240px,1fr));gap:12px}',
      '.card{border:1px solid #e2e8f0;border-radius:12px;padding:16px;background:#fff}',
      'ul{margin:8px 0;padding-left:20px;font-size:14px;color:#334155}',
      'footer{margin-top:32px;padding-top:16px;border-top:1px solid #e2e8f0;font-size:13px;color:#475569}',
      '</style></head><body><main>',
      '<h1>SKH Transit — Documentation</h1>',
      '<p class="muted">Sapkal Knowledge Hub &bull; Powered by YellowBird &bull; Offline Summary (reconnect to view the full interactive manual)</p>',
      '<h2>User Roles</h2>',
      '<div class="grid">',
      '<div class="card"><strong>School Admin</strong><p class="muted">Manage Buses, Drivers, Students, Staff (including bulk Excel upload), Routes, Bus Stops, Live Tracking, Trip Replay, and Institution Settings.</p></div>',
      '<div class="card"><strong>Bus Coordinator</strong><p class="muted">Create and reorder route stops live with immediate sync to Drivers, Students, and Staff.</p></div>',
      '<div class="card"><strong>Driver</strong><p class="muted">Start/end Pickup and Dropoff trips on SKH Transit Android APK (v1.0.18) with background GPS telemetry.</p></div>',
      '<div class="card"><strong>Student &amp; Staff</strong><p class="muted">Track buses live on map and stop rail timelines and receive automated trip-start and 2nd-stop approach alerts.</p></div>',
      '</div>',
      '<h2>Project Credits &amp; Support</h2>',
      '<ul>',
      '<li>Developers: Sanket D. Zinjurke &amp; Vinod S. Wagh (B.E. AI &amp; DS, Academic Year 2026&ndash;27)</li>',
      '<li>Guidance: Prof. Seema R. Baji &mdash; Project Guide (Head of Dept. AI &amp; Data Science) &amp; Prof. Ramesh K. Admane &mdash; Project Co-ordinator</li>',
      '<li>Support: Sanketzinjurke83@gmail.com &bull; waghv4339@gmail.com</li>',
      '</ul>',
      '<footer>&copy; 2026 YellowBird. All Rights Reserved.</footer>',
      '</main></body></html>',
    ].join('');
    docsWindow.loadURL(`data:text/html;charset=utf-8,${encodeURIComponent(offlineHtml)}`);
  });

  docsWindow.loadURL(getDocumentationUrl());
  docsWindow.on('closed', () => {
    docsWindow = null;
  });
}

function createWindow() {
  const iconPath = path.join(__dirname, 'icon.ico');

  mainWindow = new BrowserWindow({
    width: 1366,
    height: 868,
    minWidth: 1024,
    minHeight: 700,
    title: 'SKH Transit Admin Portal',
    backgroundColor: '#0f172a',
    show: false,
    icon: iconPath,
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      nodeIntegration: false,
      contextIsolation: true,
      sandbox: true,
    },
  });

  /**
   * Admin-only session guard — clears any stale parent/driver tokens
   * from localStorage before the admin portal loads. This prevents
   * the desktop .exe from ever showing a parent or driver dashboard.
   */
  mainWindow.webContents.on('did-finish-load', () => {
    mainWindow.webContents.executeJavaScript(`
      try {
        var u = localStorage.getItem('user');
        if (u) {
          var role = JSON.parse(u).role;
          if (role === 'driver' || role === 'parent' || role === 'student' || role === 'staff' || role === 'bus_coordinator') {
            localStorage.removeItem('access_token');
            localStorage.removeItem('user');
            sessionStorage.removeItem('access_token');
            sessionStorage.removeItem('user');
            window.location.reload();
          }
        }
      } catch(e) {
        localStorage.removeItem('access_token');
        localStorage.removeItem('user');
      }
    `);
  });

  // Try loading the cloud admin portal, or local build if offline
  if (isDev) {
    mainWindow.loadURL('http://localhost:5173/admin');
  } else {
    mainWindow.loadURL(ADMIN_WEB_URL).catch(() => {
      // Offline fallback: load local frontend dist
      const localAdminPath = path.join(__dirname, 'dist', 'admin.html');
      mainWindow.loadFile(localAdminPath);
    });
  }

  // Gracefully show window once ready
  mainWindow.once('ready-to-show', () => {
    mainWindow.show();
  });

  // Handle external links safely in system browser
  mainWindow.webContents.setWindowOpenHandler(({ url }) => {
    if (url.startsWith('https://maps.google.com') || url.startsWith('http://maps.google.com')) {
      shell.openExternal(url);
      return { action: 'deny' };
    }
    return { action: 'allow' };
  });

  mainWindow.on('closed', () => {
    mainWindow = null;
  });

  createAppMenu();
}

function createAppMenu() {
  const template = [
    {
      label: 'Portal',
      submenu: [
        {
          label: 'Reload',
          accelerator: 'CmdOrCtrl+R',
          click: () => mainWindow && mainWindow.reload(),
        },
        {
          label: 'Force Reload',
          accelerator: 'CmdOrCtrl+Shift+R',
          click: () => mainWindow && mainWindow.webContents.reloadIgnoringCache(),
        },
        { type: 'separator' },
        {
          label: 'Toggle Full Screen',
          accelerator: 'F11',
          click: () => mainWindow && mainWindow.setFullScreen(!mainWindow.isFullScreen()),
        },
        { type: 'separator' },
        {
          label: 'Create Desktop Shortcut & Add to Start Menu',
          click: () => {
            if (process.platform === 'win32') {
              try {
                const targetPath = process.execPath;
                const workingDir = path.dirname(targetPath);
                const desktopLnk = path.join(app.getPath('desktop'), 'SKH Transit Admin Portal.lnk');
                const startMenuLnk = path.join(app.getPath('appData'), 'Microsoft', 'Windows', 'Start Menu', 'Programs', 'SKH Transit Admin Portal.lnk');
                const iconLocation = path.join(workingDir, 'icon.ico');

                const opts = {
                  target: targetPath,
                  cwd: workingDir,
                  description: 'SKH Transit Admin Portal (Powered by YellowBird)',
                  appUserModelId: 'com.yellowbird.admin',
                  icon: iconLocation,
                  iconIndex: 0,
                };
                shell.writeShortcutLink(desktopLnk, 'create', opts);
                shell.writeShortcutLink(startMenuLnk, 'create', opts);

                const { dialog } = require('electron');
                dialog.showMessageBox(mainWindow, {
                  type: 'info',
                  title: 'Shortcuts Created',
                  message: 'SKH Transit Admin shortcuts created successfully!',
                  detail: '1. Shortcut added to your Desktop.\n2. Added to your Windows Start Menu (you can now search SKH Transit or right-click to Pin to Start).',
                  buttons: ['OK'],
                });
              } catch (e) {
                console.error('Failed to create shortcuts:', e);
              }
            }
          },
        },
        { type: 'separator' },
        {
          label: 'Exit',
          accelerator: 'Alt+F4',
          click: () => app.quit(),
        },
      ],
    },
    {
      label: 'View',
      submenu: [
        { role: 'resetZoom' },
        { role: 'zoomIn' },
        { role: 'zoomOut' },
        { type: 'separator' },
        { role: 'toggledevtools' },
      ],
    },
    {
      label: 'Help',
      submenu: [
        {
          label: 'YellowBird Documentation',
          click: () => openDocumentationWindow(),
        },
        {
          label: 'About SKH Transit Admin',
          click: () => {
            const { dialog } = require('electron');
            dialog.showMessageBox(mainWindow, {
              type: 'info',
              title: 'About SKH Transit Admin',
              message: 'SKH Transit Admin Portal',
              detail: 'Sapkal Knowledge Hub Fleet Management\nPowered by YellowBird\nVersion 1.0.18',
              buttons: ['OK'],
            });
          },
        },
      ],
    },
  ];

  const menu = Menu.buildFromTemplate(template);
  Menu.setApplicationMenu(menu);
}

app.whenReady().then(() => {
  createWindow();

  app.on('activate', () => {
    if (BrowserWindow.getAllWindows().length === 0) {
      createWindow();
    }
  });
});

app.on('window-all-closed', () => {
  if (process.platform !== 'darwin') {
    app.quit();
  }
});
