const body = document.body;
const progress = document.querySelector('.progress-track');
const progressDetail = document.querySelector('#progress-detail');
const activityLabel = document.querySelector('#activity-label');
const retryButton = document.querySelector('#retry-button');
const offlineButton = document.querySelector('#offline-button');
const logButton = document.querySelector('#log-button');

const megabytes = new Intl.NumberFormat(undefined, { maximumFractionDigits: 1 });
const mb = (bytes) => megabytes.format(bytes / 1_000_000);

function renderState(state) {
  body.dataset.stage = state.stage;
  if (activityLabel.textContent !== state.message) activityLabel.textContent = state.message;
  if (Number.isFinite(state.progress)) progress.value = state.progress;
  else progress.removeAttribute('value');

  let detail = '';
  if (state.totalBytes) {
    detail = Math.floor(state.progress ?? 0) + '% · ' + mb(state.downloadedBytes) + ' / ' + mb(state.totalBytes) + ' MB';
  } else if (state.downloadedBytes > 0) {
    detail = mb(state.downloadedBytes) + ' MB downloaded';
  }
  progressDetail.textContent = detail;
}

retryButton.addEventListener('click', () => window.mxgg.start());
offlineButton.addEventListener('click', () => window.mxgg.launchOffline());
logButton.addEventListener('click', () => window.mxgg.openLog());
window.mxgg.onState(renderState);

await window.mxgg.start();
