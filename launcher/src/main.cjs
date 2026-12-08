const { app, BrowserWindow, ipcMain, shell } = require('electron');
const { spawn } = require('node:child_process');
const { once } = require('node:events');
const fs = require('node:fs');
const path = require('node:path');
const readline = require('node:readline');
const { setTimeout: delay } = require('node:timers/promises');
const { powerShell, stopRunningGame } = require('./game-process.cjs');
const { classifyUpdaterLine } = require('./update-state.cjs');

const APP_ID = 'gg.mxgg.techmania.launcher';
let mainWindow;
let operationInProgress = false;

function executablePath() {
  return process.env.PORTABLE_EXECUTABLE_FILE || process.execPath;
}

function gameRoot() {
  const arg = process.argv.find((value) => value.startsWith('--game-root='));
  if (arg) return path.resolve(arg.slice('--game-root='.length));
  if (process.env.MXGG_GAME_ROOT) return path.resolve(process.env.MXGG_GAME_ROOT);
  return app.isPackaged ? path.dirname(executablePath()) : path.resolve(__dirname, '..', '..', '..');
}

function paths() {
  const root = gameRoot();
  return {
    root,
    game: path.join(root, 'TECHMANIA.exe'),
    updater: path.join(root, 'TECHMANIA-Updater.ps1'),
    release: path.join(root, '.techmania-release'),
    log: path.join(root, 'TECHMANIA-Launcher.log')
  };
}

function writeLog(message) {
  const line = `${new Date().toISOString()} ${message}\n`;
  try {
    fs.appendFileSync(paths().log, line, 'utf8');
  } catch {
    // The renderer will still show the actionable error if the cabinet path is read-only.
  }
}

function sendState(state) {
  if (mainWindow && !mainWindow.isDestroyed()) mainWindow.webContents.send('launcher:state', state);
}

function installedVersion() {
  try {
    return fs.readFileSync(paths().release, 'utf8').trim() || 'not recorded';
  } catch {
    return 'not recorded';
  }
}

async function closeRunningGame(target) {
  try {
    const { stdout } = await stopRunningGame(target.game);
    if (stdout.trim()) writeLog(stdout.trim());
  } catch (error) {
    writeLog(`Could not clear running TECHMANIA: ${error.message}`);
    throw new Error('Could not close the previous TECHMANIA instance. Close it and try again.');
  }
}

async function launchGame(target, offline) {
  if (!fs.existsSync(target.game)) {
    throw new Error('TECHMANIA.exe is missing. Put the launcher beside the game executable.');
  }

  sendState({ stage: 'launching', progress: 100, message: offline ? 'Starting TECHMANIA offline…' : 'Starting TECHMANIA…' });
  await delay(600);
  if (mainWindow.isDestroyed()) return app.quit();
  await closeRunningGame(target);
  if (mainWindow.isDestroyed()) return app.quit();
  writeLog('Launching TECHMANIA.exe');
  try {
    const child = spawn(target.game, [], { cwd: target.root, detached: true, stdio: 'ignore' });
    await once(child, 'spawn');
    child.unref();
  } catch (error) {
    writeLog(`TECHMANIA failed to start: ${error.message}`);
    throw new Error('TECHMANIA could not start. Open the log for details.');
  }
  setTimeout(() => app.quit(), 300);
}

function registerStartup() {
  if (!app.isPackaged) return;
  const target = executablePath();
  try {
    app.setLoginItemSettings({ openAtLogin: true, path: target, args: ['--autostart'] });
    writeLog(`Startup registration enabled for ${target}`);
  } catch (error) {
    writeLog(`Startup registration failed: ${error.message}`);
  }
}

async function runUpdater(target) {
  if (!fs.existsSync(target.updater)) {
    throw new Error('TECHMANIA-Updater.ps1 is missing. Keep the launcher beside the TECHMANIA files.');
  }
  sendState({ stage: 'check', progress: null, message: 'Checking for updates…', version: installedVersion() });
  await closeRunningGame(target);
  const child = spawn(powerShell, ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', target.updater], {
    cwd: target.root,
    windowsHide: true
  });
  let updaterError;

  const output = readline.createInterface({ input: child.stdout });
  output.on('line', (line) => {
    const state = classifyUpdaterLine(line);
    if (state?.downloadedBytes === undefined) writeLog(line);
    if (state) {
      if (state.stage === 'error') updaterError = state.message;
      else sendState(state);
    }
  });
  child.stderr.on('data', (chunk) => writeLog(chunk.toString().trim()));

  child.on('error', (error) => {
    writeLog(`Updater failed to start: ${error.message}`);
    updaterError = 'Windows could not start the updater. Open the log for details.';
  });

  const code = await new Promise((resolve) => child.once('close', resolve));
  if (code === 2) return false;
  if (code !== 0) throw new Error(updaterError || 'The update stopped before installation finished. Retry, or launch the installed build offline.');
  sendState({ stage: 'ready', progress: 100, message: 'Client and T2 are ready.', version: installedVersion() });
  await delay(550);
  return true;
}

function startGame(update) {
  if (operationInProgress) return false;
  operationInProgress = true;
  const target = paths();
  writeLog(`Launcher started in ${target.root}`);
  (async () => {
    if (!fs.existsSync(target.game)) {
      throw new Error('TECHMANIA.exe is missing. Put the launcher beside the game executable.');
    }
    const online = update && await runUpdater(target);
    await launchGame(target, !online);
  })().catch((error) => {
    operationInProgress = false;
    if (mainWindow.isDestroyed()) app.quit();
    else sendState({ stage: 'error', progress: 0, message: error.message });
  });
  return true;
}

function createWindow() {
  mainWindow = new BrowserWindow({
    width: 360,
    height: 360,
    minWidth: 360,
    minHeight: 360,
    maxWidth: 360,
    maxHeight: 360,
    backgroundColor: '#17191f',
    show: false,
    frame: false,
    resizable: false,
    maximizable: false,
    fullscreenable: false,
    center: true,
    autoHideMenuBar: true,
    webPreferences: {
      preload: path.join(__dirname, 'preload.cjs'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true
    }
  });
  mainWindow.loadFile(path.join(__dirname, 'renderer', 'index.html'));
  mainWindow.once('ready-to-show', () => mainWindow.show());
  mainWindow.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
  mainWindow.webContents.on('will-navigate', (event) => event.preventDefault());
}

if (app.requestSingleInstanceLock()) {
  app.on('second-instance', () => {
    if (!mainWindow || mainWindow.isDestroyed()) return;
    if (mainWindow.isMinimized()) mainWindow.restore();
    mainWindow.focus();
  });

  app.whenReady().then(() => {
    app.setAppUserModelId(APP_ID);
    registerStartup();
    createWindow();
    ipcMain.handle('launcher:info', () => ({ installedVersion: installedVersion(), startupEnabled: app.isPackaged, root: paths().root }));
    ipcMain.handle('launcher:start', () => ({ started: startGame(true) }));
    ipcMain.handle('launcher:launch-offline', () => startGame(false));
    ipcMain.handle('launcher:open-log', async () => {
      if (!fs.existsSync(paths().log)) fs.writeFileSync(paths().log, '', 'utf8');
      return shell.openPath(paths().log);
    });
  });

  app.on('window-all-closed', () => {
    if (!operationInProgress) app.quit();
  });
} else {
  app.quit();
}
