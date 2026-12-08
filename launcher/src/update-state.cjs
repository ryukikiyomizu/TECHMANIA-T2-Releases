const VERSION_PATTERN = /(?:Downloading|to|up to date \()([^).]+(?:\.[^).]+)*)\)?\.?$/i;

function versionFrom(line) {
  const match = line.match(VERSION_PATTERN);
  return match?.[1]?.trim() || null;
}

function classifyUpdaterLine(rawLine) {
  const line = rawLine.replace(/^\[TECHMANIA Updater\]\s*/i, '').trim();
  const normalized = line.toLowerCase();
  const download = normalized.match(/^download progress (\d+) (-?\d+)$/);
  if (download) {
    const received = Number(download[1]);
    const length = Number(download[2]);
    if (!Number.isSafeInteger(received) || !Number.isSafeInteger(length)) return null;
    const totalBytes = length > 0 && length >= received ? length : null;
    return {
      stage: 'download',
      progress: totalBytes && received > 0 ? (received / totalBytes) * 100 : null,
      message: 'Downloading update…',
      downloadedBytes: received,
      totalBytes
    };
  }

  if (normalized.startsWith('checking github releases')) {
    return { stage: 'check', progress: null, message: 'Checking for updates…' };
  }
  if (normalized.startsWith('already up to date')) {
    return { stage: 'ready', progress: 100, message: 'Client and T2 are current.', version: versionFrom(line) };
  }
  if (normalized.startsWith('downloading ')) {
    return { stage: 'download', progress: null, message: 'Downloading update…', version: versionFrom(line) };
  }
  if (normalized.startsWith('verifying the update checksum')) {
    return { stage: 'verify', progress: null, message: 'Verifying update…' };
  }
  if (normalized.startsWith('extracting verified update')) {
    return { stage: 'extract', progress: null, message: 'Extracting update…' };
  }
  if (normalized.startsWith('installing update')) {
    return { stage: 'patch', progress: null, message: 'Installing update…' };
  }
  if (normalized.startsWith('rolling back incomplete update')) {
    return { stage: 'rollback', progress: null, message: 'Restoring the previous installation…' };
  }
  if (normalized.startsWith('updated successfully')) {
    return { stage: 'ready', progress: 100, message: 'Sync complete. Handing off to TECHMANIA…', version: versionFrom(line) };
  }
  if (normalized.startsWith('error:')) {
    return { stage: 'error', progress: 0, message: line.slice(6).trim() || 'The update could not finish.' };
  }
  return null;
}

module.exports = { classifyUpdaterLine, versionFrom };
