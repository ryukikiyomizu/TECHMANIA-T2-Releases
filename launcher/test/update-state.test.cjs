const test = require('node:test');
const assert = require('node:assert/strict');
const { classifyUpdaterLine } = require('../src/update-state.cjs');

test('maps updater output to launcher stages', () => {
  assert.deepEqual(classifyUpdaterLine('[TECHMANIA Updater] Checking GitHub Releases...'), {
    stage: 'check', progress: null, message: 'Checking for updates…'
  });
  assert.equal(classifyUpdaterLine('[TECHMANIA Updater] Verifying the update checksum...').stage, 'verify');
  assert.equal(classifyUpdaterLine('[TECHMANIA Updater] Extracting verified update...').stage, 'extract');
  assert.equal(classifyUpdaterLine('[TECHMANIA Updater] Installing update...').stage, 'patch');
  assert.equal(classifyUpdaterLine('[TECHMANIA Updater] Rolling back incomplete update...').stage, 'rollback');
  assert.equal(classifyUpdaterLine('[TECHMANIA Updater] ERROR: checksum mismatch').stage, 'error');
});

test('reports real download percentages only when the archive size is known', () => {
  const progress = (counts) => classifyUpdaterLine('[TECHMANIA Updater] Download progress ' + counts);
  assert.equal(progress('0 8000000').progress, null);
  assert.deepEqual(progress('2000000 8000000'), {
    stage: 'download', progress: 25, message: 'Downloading update…', downloadedBytes: 2000000, totalBytes: 8000000
  });
  assert.equal(progress('8000000 8000000').progress, 100);
  assert.deepEqual(progress('2000000 -1'), {
    stage: 'download', progress: null, message: 'Downloading update…', downloadedBytes: 2000000, totalBytes: null
  });
  assert.equal(progress('10 9').totalBytes, null);
  assert.equal(progress('9007199254740993 1000000'), null);
});

test('extracts release tags from current and updated output', () => {
  assert.equal(classifyUpdaterLine('[TECHMANIA Updater] Already up to date (v2.4.1-t2.20261112.5).').version, 'v2.4.1-t2.20261112.5');
  assert.equal(classifyUpdaterLine('[TECHMANIA Updater] Updated successfully to v2.4.2-t2.20261113.1.').version, 'v2.4.2-t2.20261113.1');
});
