const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawn } = require('node:child_process');
const { once } = require('node:events');
const { powerShell, stopRunningGame } = require('../src/game-process.cjs');

test('stops all copies from the selected TECHMANIA path and leaves another installation running', { skip: process.platform !== 'win32' }, async (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'mxgg-game-process-'));
  const target = path.join(root, 'TECHMANIA.exe');
  const otherRoot = fs.mkdtempSync(path.join(root, 'other-'));
  const otherTarget = path.join(otherRoot, 'TECHMANIA.exe');
  const children = [];
  t.after(async () => {
    for (const child of children) {
      if (child.exitCode !== null || child.signalCode !== null) continue;
      const exited = once(child, 'exit');
      child.kill();
      await exited;
    }
    fs.rmSync(root, { recursive: true, force: true });
  });

  const compileFixture = 'Add-Type -TypeDefinition "public static class GameFixture { public static void Main() { System.Threading.Thread.Sleep(30000); } }" -OutputAssembly $env:MXGG_GAME_FIXTURE -OutputType ConsoleApplication';
  execFileSync(powerShell, ['-NoProfile', '-NonInteractive', '-Command', compileFixture], {
    env: { ...process.env, MXGG_GAME_FIXTURE: target }, windowsHide: true
  });
  fs.copyFileSync(target, otherTarget);
  for (const game of [target, target, otherTarget]) {
    const child = spawn(game, [], { windowsHide: true });
    children.push(child);
    await once(child, 'spawn');
  }

  const [first, second, other] = children;
  const firstExit = once(first, 'exit');
  const secondExit = once(second, 'exit');
  const result = await stopRunningGame(target);
  await Promise.all([firstExit, secondExit]);
  assert.ok(result.stdout.includes(`Closing TECHMANIA PID ${first.pid}.`));
  assert.ok(result.stdout.includes(`Closing TECHMANIA PID ${second.pid}.`));
  assert.equal(other.exitCode, null);
  assert.equal(other.signalCode, null);
  const otherExit = once(other, 'exit');
  other.kill();
  await otherExit;
  const cleared = await stopRunningGame(target);
  assert.equal(cleared.stdout.trim(), '');
});
