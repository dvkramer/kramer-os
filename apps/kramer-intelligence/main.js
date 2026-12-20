const { app, BrowserWindow, shell } = require("electron");
const path = require("path");

const APP_URL = "https://kramerintel.vercel.app";
const APP_ORIGIN = new URL(APP_URL).origin;
const ICON_PATH = "/usr/share/pixmaps/kramer-intel.png";
const OFFLINE_PAGE = path.join(__dirname, "offline.html");

app.setName("kramer-intelligence");

const gotLock = app.requestSingleInstanceLock();
if (!gotLock) {
  app.quit();
  process.exit(0);
}

let mainWindow = null;

function createWindow() {
  mainWindow = new BrowserWindow({
    title: "Kramer Intelligence",
    width: 1200,
    height: 820,
    minWidth: 640,
    minHeight: 480,
    backgroundColor: "#0b0d16",
    autoHideMenuBar: true,
    icon: ICON_PATH,
    webPreferences: {
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
    },
  });

  mainWindow.webContents.setWindowOpenHandler(({ url }) => {
    try {
      const parsed = new URL(url);
      if (parsed.origin === APP_ORIGIN) {
        return { action: "allow" };
      }
      if (parsed.protocol === "https:" || parsed.protocol === "http:") {
        shell.openExternal(url);
      }
    } catch {
      // ignore malformed URLs
    }
    return { action: "deny" };
  });

  mainWindow.webContents.on("did-fail-load", (_event, errorCode, _desc, _url, isMainFrame) => {
    // Ignore aborted navigations (-3) triggered by redirects/reloads
    if (isMainFrame && errorCode !== -3) {
      mainWindow.loadFile(OFFLINE_PAGE);
    }
  });

  mainWindow.webContents.on("before-input-event", (event, input) => {
    if (input.type !== "keyDown") return;
    if (input.key === "F5" || ((input.control || input.meta) && input.key.toLowerCase() === "r")) {
      event.preventDefault();
      const current = mainWindow.webContents.getURL();
      if (current.startsWith("file://")) {
        mainWindow.loadURL(APP_URL);
      } else {
        mainWindow.webContents.reload();
      }
    }
  });

  mainWindow.loadURL(APP_URL);
  mainWindow.on("closed", () => {
    mainWindow = null;
  });
}

app.on("second-instance", () => {
  if (!mainWindow) return;
  if (mainWindow.isMinimized()) mainWindow.restore();
  mainWindow.focus();
});

app.whenReady().then(() => {
  createWindow();
  app.on("activate", () => {
    if (BrowserWindow.getAllWindows().length === 0) createWindow();
  });
});

app.on("window-all-closed", () => {
  app.quit();
});
