/* Finds logs the retired web version left in this browser and offers them as a
   backup file the iPad app can import. Reads only: nothing is changed, removed
   or sent anywhere. */
(() => {
  const STATE_KEY = 'observer-log-state-v1';
  const DB_NAME = 'observer-log';
  const DB_STORE = 'kv';

  const parse = raw => {
    try {
      const state = typeof raw === 'string' ? JSON.parse(raw) : raw;
      return state && Array.isArray(state.logs) ? state : null;
    } catch (_) {
      return null;
    }
  };

  function fromLocalStorage() {
    try { return parse(localStorage.getItem(STATE_KEY)); } catch (_) { return null; }
  }

  function fromIndexedDb() {
    return new Promise(resolve => {
      let request;
      try { request = indexedDB.open(DB_NAME); } catch (_) { resolve(null); return; }
      // No database here: stop before an empty one is made.
      request.onupgradeneeded = () => request.transaction.abort();
      request.onerror = () => resolve(null);
      request.onblocked = () => resolve(null);
      request.onsuccess = () => {
        const db = request.result;
        const finish = value => { db.close(); resolve(value); };
        if (!db.objectStoreNames.contains(DB_STORE)) { finish(null); return; }
        const get = db.transaction(DB_STORE, 'readonly').objectStore(DB_STORE).get('state');
        get.onsuccess = () => finish(parse(get.result));
        get.onerror = () => finish(null);
      };
    });
  }

  // The web app kept two copies; the one saved last is the one to keep.
  const newest = (a, b) => {
    if (!a || !b) return a || b;
    const time = s => s.savedAt || s.updatedAt || 0;
    return time(a) >= time(b) ? a : b;
  };

  // The web app always kept one blank log, which is nothing to rescue.
  const hasContent = log => ['entries', 'ops', 'observations', 'track'].some(k => Array.isArray(log[k]) && log[k].length)
    || ['sortie', 'missionNumber', 'aircraft', 'callsign', 'notes', 'objectives', 'route']
      .some(k => typeof log[k] === 'string' && log[k].trim())
    || (Array.isArray(log.crew) && log.crew.some(m => m && m.name && m.name.trim()));

  const count = (n, word) => n + ' ' + word + (n === 1 ? '' : 's');

  function backupFile(state) {
    const payload = { app: 'Mission Log', version: 'web', exportedAt: new Date().toISOString(), settings: state.settings };
    if (Array.isArray(state.missions)) payload.missions = state.missions;
    payload.logs = state.logs;
    const name = 'mission-log_web-backup_' + payload.exportedAt.slice(0, 10).replace(/-/g, '') + '.json';
    return new File([JSON.stringify(payload, null, 2)], name, { type: 'application/json' });
  }

  function download(file) {
    const url = URL.createObjectURL(file);
    const link = document.createElement('a');
    link.href = url;
    link.download = file.name;
    document.body.appendChild(link);
    link.click();
    link.remove();
    setTimeout(() => URL.revokeObjectURL(url), 15000);
  }

  // Resolves to false when the person closed the share sheet without saving.
  async function save(file) {
    if (navigator.canShare && navigator.canShare({ files: [file] })) {
      try {
        await navigator.share({ files: [file], title: file.name });
        return true;
      } catch (err) {
        if (err && err.name === 'AbortError') return false;
      }
    }
    download(file);
    return true;
  }

  async function start() {
    const state = newest(fromLocalStorage(), await fromIndexedDb());
    if (!state) return;
    const missions = Array.isArray(state.missions) ? state.missions.filter(m => m && m.number && String(m.number).trim()) : [];
    const sorties = state.logs.filter(log => log && hasContent(log));
    if (!missions.length && !sorties.length) return;

    const found = [missions.length && count(missions.length, 'mission'), sorties.length && count(sorties.length, 'sortie')];
    document.getElementById('rescueCount').textContent = found.filter(Boolean).join(' and ');
    const status = document.getElementById('rescueStatus');
    document.getElementById('rescueExport').addEventListener('click', async () => {
      status.textContent = '';
      try {
        if (await save(backupFile(state))) {
          status.textContent = 'Backup exported. Check that the file is in Files, then import it in the iPad app. Your logs are still here too.';
        }
      } catch (err) {
        status.textContent = 'The export did not work (' + ((err && err.message) || err) + '). Your logs are still here. Try again, or use the feedback form below.';
      }
    });
    document.getElementById('rescue').hidden = false;
  }

  start();
})();
