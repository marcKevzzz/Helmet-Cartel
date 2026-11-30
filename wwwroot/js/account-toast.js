import { RealtimeManager } from '/Scripts/realtime.js';

const notice = document.getElementById('account-notice');
if (notice) {
  RealtimeManager.showToast(notice.dataset.message, notice.dataset.type);
  notice.remove();
}
