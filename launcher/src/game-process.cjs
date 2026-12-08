const { execFile } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');
const { promisify } = require('node:util');

const run = promisify(execFile);
const powerShell = path.join(process.env.SystemRoot || 'C:\Windows', 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe');

const stopGame = String.raw`
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$instances = Get-Process -Name 'TECHMANIA' -ErrorAction SilentlyContinue
foreach ($game in $instances) {
    try {
        if ($game.HasExited) { continue }
        # Hold the original process handle for the identity check and shutdown.
        $null = $game.Handle
        $runningPath = $game.Path
        if ([string]::IsNullOrEmpty($runningPath)) {
            throw "Cannot verify TECHMANIA PID $($game.Id)."
        }
        if (-not $runningPath.Equals($env:MXGG_TARGET_GAME, [StringComparison]::OrdinalIgnoreCase)) { continue }

        Write-Output "Closing TECHMANIA PID $($game.Id)."
        if (-not ($game.CloseMainWindow() -and $game.WaitForExit(3000)) -and -not $game.HasExited) {
            Write-Output "Stopping unresponsive TECHMANIA PID $($game.Id)."
            $game.Kill()
            if (-not $game.WaitForExit(3000)) { throw "TECHMANIA PID $($game.Id) did not stop." }
        }
    }
    catch {
        if (-not $game.HasExited) { throw }
    }
    finally {
        $game.Dispose()
    }
}
exit 0
`;

function stopRunningGame(gamePath) {
  return run(powerShell, [
    '-NoProfile', '-NonInteractive', '-EncodedCommand', Buffer.from(stopGame, 'utf16le').toString('base64')
  ], {
    env: { ...process.env, MXGG_TARGET_GAME: fs.realpathSync.native(gamePath) },
    windowsHide: true
  });
}

module.exports = { powerShell, stopRunningGame };
