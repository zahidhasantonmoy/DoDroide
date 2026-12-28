(function () {
  const token = localStorage.getItem('dodroide_token') || '';
  if (!token) {
    window.location.replace('/pair');
    return;
  }

  let lang = localStorage.getItem('dodroide_lang') || 'en';
  let lastSeenSeq = Number(localStorage.getItem('dodroide_last_seq') || '0');
  let activeGoal = null;
  let activeFilePath = null;
  let activeTerminalId = null;
  let terminalSessions = [];
  let ws = null;
  let editor = null;
  let term = null;
  let allLogs = [];

  const $ = (id) => document.getElementById(id);

  function authHeaders() {
    return {
      'Content-Type': 'application/json',
      Authorization: 'Bearer ' + token,
    };
  }

  async function apiGet(path) {
    const res = await fetch(path, { headers: authHeaders() });
    if (res.status === 401) {
      localStorage.removeItem('dodroide_token');
      window.location.replace('/pair');
      throw new Error('Unauthorized');
    }
    return res.json();
  }

  async function sendCommand(action, params) {
    if (ws && ws.readyState === WebSocket.OPEN) {
      ws.send(JSON.stringify({ type: 'command', action, params: params || {} }));
      return { ok: true };
    }
    const res = await fetch('/api/command', {
      method: 'POST',
      headers: authHeaders(),
      body: JSON.stringify({ action, params: params || {} }),
    });
    return res.json();
  }

  function applyI18n() {
    const dict = (window.DODROIDE_I18N && window.DODROIDE_I18N[lang]) || {};
    document.querySelectorAll('[data-i18n]').forEach((el) => {
      const k = el.getAttribute('data-i18n');
      if (dict[k]) el.textContent = dict[k];
    });
  }

  function switchTab(tab) {
    document.querySelectorAll('.nav-btn').forEach((b) => {
      b.classList.toggle('active', b.dataset.tab === tab);
    });
    document.querySelectorAll('.tab-panel').forEach((p) => {
      p.classList.toggle('active', p.id === 'tab-' + tab);
    });
    if (tab === 'code') loadFiles('');
    if (tab === 'settings') loadMaskedModels();
  }

  document.querySelectorAll('.nav-btn').forEach((btn) => {
    btn.addEventListener('click', () => switchTab(btn.dataset.tab));
  });

  $('lang-toggle').addEventListener('click', () => {
    lang = lang === 'en' ? 'bn' : 'en';
    localStorage.setItem('dodroide_lang', lang);
    applyI18n();
  });

  $('chat-form').addEventListener('submit', async (e) => {
    e.preventDefault();
    const input = $('chat-input');
    const text = input.value.trim();
    if (!text) return;
    const mode = $('mode-select').value;
    input.value = '';
    if (mode === 'goal') {
      await sendCommand('goal.start', { goal: text });
    } else if (activeGoal && activeGoal.status === 'running') {
      await sendCommand('inbox.send', { message: text, urgent: false });
    } else {
      await sendCommand('chat.send', { message: text, mode });
    }
  });

  $('mode-select').addEventListener('change', (e) => {
    const mode = e.target.value;
    $('mode-pill').textContent = mode;
    $('mode-pill').className = mode === 'goal' ? 'chip chip-goal' : 'chip chip-neutral';
    $('chat-input').placeholder =
      mode === 'goal' ? 'Describe your goal…' : 'Ask DoDroide or type / for skills…';
    sendCommand('mode.set', { mode });
  });

  $('chat-stop').addEventListener('click', () => sendCommand('chat.stop', {}));
  $('new-goal-btn').addEventListener('click', () => {
    const goal = prompt('Describe your goal:');
    if (goal && goal.trim()) sendCommand('goal.start', { goal: goal.trim() });
  });

  $('code-diff-btn').addEventListener('click', async () => {
    if (!activeFilePath || !editor) return;
    const res = await fetch('/api/files/diff', {
      method: 'POST',
      headers: authHeaders(),
      body: JSON.stringify({ path: activeFilePath, content: editor.getValue() }),
    });
    const data = await res.json();
    const box = $('code-diff-preview');
    box.textContent = data.unified || 'No changes';
    box.classList.remove('hidden');
  });

  $('code-save-btn').addEventListener('click', async () => {
    if (!activeFilePath || !editor) return;
    await sendCommand('file.save', { path: activeFilePath, content: editor.getValue() });
  });

  $('code-ask-btn').addEventListener('click', () => {
    if (!activeFilePath) return;
    sendCommand('file.ask_agent', { path: activeFilePath });
    switchTab('chat');
  });

  async function uploadFile(file) {
    const buf = await file.arrayBuffer();
    const bytes = new Uint8Array(buf);
    let binary = '';
    for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
    const b64 = btoa(binary);
    await sendCommand('file.upload', { path: file.name, base64: b64 });
    loadFiles('');
  }

  $('file-upload-input').addEventListener('change', (e) => {
    const f = e.target.files && e.target.files[0];
    if (f) uploadFile(f);
  });

  const dz = $('drop-zone');
  dz.addEventListener('dragover', (e) => { e.preventDefault(); dz.classList.add('drag'); });
  dz.addEventListener('dragleave', () => dz.classList.remove('drag'));
  dz.addEventListener('drop', (e) => {
    e.preventDefault();
    dz.classList.remove('drag');
    const f = e.dataTransfer && e.dataTransfer.files && e.dataTransfer.files[0];
    if (f) uploadFile(f);
  });

  $('terminal-new-btn').addEventListener('click', () => sendCommand('terminal.create', {}));
  $('browser-pause-btn').addEventListener('click', () => sendCommand('browser.pause', {}));
  $('browser-takeover-btn').addEventListener('click', () => sendCommand('browser.take_over', {}));
  $('browser-stop-btn').addEventListener('click', () => sendCommand('browser.stop', {}));
  $('browser-export-btn').addEventListener('click', () => sendCommand('browser.export_apis', {}));
  $('logs-search').addEventListener('input', renderLogs);
  $('logs-export-btn').addEventListener('click', () => {
    if (!activeGoal) return;
    window.open('/api/logs/' + encodeURIComponent(activeGoal.id) + '/export.zip?token=' + encodeURIComponent(token));
  });

  $('setting-save-btn').addEventListener('click', () => {
    sendCommand('goal.unattended', { enabled: $('setting-unattended').checked });
    sendCommand('goal.limits', {
      maxTasks: Number($('setting-max-tasks').value || 15),
      maxWorkers: Number($('setting-max-workers').value || 2),
    });
  });

  if ($('key-rotate-btn')) {
    $('key-rotate-btn').addEventListener('click', async () => {
      const provider = ($('key-provider-input').value || 'custom').trim();
      const secret = ($('key-secret-input').value || '').trim();
      if (!secret) return;
      $('key-secret-input').value = '';
      await sendCommand('keys.add', { provider, secret });
    });
  }

  if ($('setting-sync-btn')) {
    $('setting-sync-btn').addEventListener('click', async () => {
      await sendCommand('settings.write', { key: 'language', value: $('setting-lang').value });
      await sendCommand('settings.write', { key: 'notifications.quietHoursEnabled', value: $('setting-quiet').checked });
      await sendCommand('settings.write', { key: 'memory.autoLearn', value: $('setting-autolearn').checked });
      await sendCommand('settings.write', { key: 'editor.fimEnabled', value: $('setting-fim').checked });
      await sendCommand('settings.write', { key: 'cost.perGoalCapUsd', value: Number($('setting-cost-cap').value || 0.5) });
      await sendCommand('settings.write', { key: 'power.lowBatteryPct', value: Number($('setting-battery-pct').value || 15) });
    });
  }

  $('away-badge').addEventListener('click', () => $('away-drawer').classList.toggle('hidden'));
  $('away-close').addEventListener('click', () => $('away-drawer').classList.add('hidden'));

  async function loadFiles(dir) {
    try {
      const data = await apiGet('/api/files?dir=' + encodeURIComponent(dir || ''));
      const list = $('file-tree');
      list.innerHTML = '';
      (data.entries || []).forEach((item) => {
        const li = document.createElement('li');
        li.textContent = (item.isDir ? '📁 ' : '📄 ') + item.path;
        li.addEventListener('click', async () => {
          if (item.isDir) {
            loadFiles(item.path);
          } else {
            const fd = await apiGet('/api/files/read?path=' + encodeURIComponent(item.path));
            activeFilePath = fd.path;
            $('editor-file-path').textContent = fd.path;
            $('code-diff-preview').classList.add('hidden');
            editor && editor.setValue(fd.content || '');
          }
        });
        list.appendChild(li);
      });
    } catch (_) {}
  }

  async function loadMaskedModels() {
    try {
      const data = await apiGet('/api/models');
      const box = $('models-masked-list');
      box.innerHTML = '';
      (data.providers || []).forEach((p) => {
        const el = document.createElement('div');
        el.className = 'log-row';
        el.textContent = `${p.id} · ${p.host} · ${p.healthy ? 'healthy' : 'offline'}` +
          (p.keysPool ? ` · pool ${p.keysPool}` : '') +
          (p.tierNote ? ` (${p.tierNote})` : '');
        box.appendChild(el);
      });
    } catch (_) {}
  }

  function renderGoal(goal) {
    activeGoal = goal;
    const slot = $('goal-card-slot');
    if (!goal) {
      slot.classList.add('hidden');
      return;
    }
    slot.classList.remove('hidden');
    const done = (goal.plan || []).filter((t) => t.status === 'done').length;
    const total = (goal.plan || []).length;
    slot.innerHTML = `
      <div class="panel-header">
        <strong>${goal.goal}</strong>
        <span class="chip chip-goal">${done}/${total} · ${goal.status}</span>
      </div>
      <div class="row-actions">
        <button class="btn-ghost" id="gc-pause">Pause</button>
        <button class="btn-ghost" id="gc-resume">Resume</button>
        <button class="btn-ghost" id="gc-stop">Stop</button>
      </div>`;
    $('gc-pause').onclick = () => sendCommand('goal.pause', { goalId: goal.id });
    $('gc-resume').onclick = () => sendCommand('goal.resume', { goalId: goal.id });
    $('gc-stop').onclick = () => sendCommand('goal.stop', { goalId: goal.id });

    const tierBar = $('usage-tier-bar');
    const byTier = goal.tokens_by_tier || {};
    tierBar.innerHTML = ['strong', 'mid', 'cheap', 'local']
      .map((t) => `<span class="chip chip-neutral">${t}: ${byTier[t] || 0}</span>`)
      .join('');
  }

  function appendChat(payload) {
    const feed = $('chat-messages');
    const el = document.createElement('div');
    const role = payload.role || 'assistant';
    el.className = 'msg ' + role;
    el.textContent = `[${role}] ${payload.text || ''}`;
    feed.appendChild(el);
    feed.scrollTop = feed.scrollHeight;
  }

  function renderApprovals(items) {
    const pending = (items || []).filter((a) => !a.decision);
    const badge = $('approvals-count');
    badge.textContent = String(pending.length);
    badge.classList.toggle('hidden', pending.length === 0);
    const host = $('approvals-list');
    host.innerHTML = '';
    pending.forEach((a) => {
      const card = document.createElement('div');
      card.className = 'card';
      card.innerHTML = `
        <div class="panel-header">
          <strong>${a.command_or_path || a.title || 'Action'}</strong>
          <span class="chip chip-warning">Risk ${a.risk_score || 0}</span>
        </div>
        <p class="muted small">${a.reason || ''}</p>
        <div class="row-actions">
          <button class="btn-primary" data-ok="1">Approve</button>
          <button class="btn-ghost" data-ok="0">Deny</button>
        </div>`;
      card.querySelector('[data-ok="1"]').onclick = () =>
        sendCommand('approval.resolve', { goalId: activeGoal && activeGoal.id, approvalId: a.id, approved: true });
      card.querySelector('[data-ok="0"]').onclick = () =>
        sendCommand('approval.resolve', { goalId: activeGoal && activeGoal.id, approvalId: a.id, approved: false });
      host.appendChild(card);
    });
  }

  function renderLogs() {
    const q = ($('logs-search').value || '').toLowerCase();
    const host = $('logs-list');
    host.innerHTML = '';
    allLogs
      .filter((l) => !q || JSON.stringify(l).toLowerCase().includes(q))
      .slice(-150)
      .reverse()
      .forEach((l) => {
        const el = document.createElement('div');
        el.className = 'log-row';
        el.textContent = `[${l.source || 'log'}] ${l.summary || l.type || ''}`;
        host.appendChild(el);
      });
  }

  function handleEvent(ev) {
    if (ev.seq && ev.seq > lastSeenSeq) {
      lastSeenSeq = ev.seq;
      localStorage.setItem('dodroide_last_seq', String(lastSeenSeq));
      if (ws && ws.readyState === WebSocket.OPEN) {
        ws.send(JSON.stringify({ type: 'ack_seq', seq: lastSeenSeq }));
      }
    }
    const ch = ev.channel || '';
    const p = ev.payload || {};
    if (ch === 'chat') appendChat(p);
    else if (ch === 'goal') renderGoal(p.goal || p);
    else if (ch === 'approvals') renderApprovals(p.items || []);
    else if (ch === 'presence') {
      $('presence-chip').textContent = (p.connectedCount || 1) + ' viewer(s)';
      if (p.wifiSsid) $('wifi-chip').textContent = p.wifiSsid;
    } else if (ch === 'browser') {
      if (p.url) $('browser-url').textContent = p.url;
      if (p.dataUrl) $('browser-frame').src = p.dataUrl;
    } else if (ch === 'settings') {
      if (ev.type === 'settings_changed') {
        if (p.key === 'language' && (p.new === 'en' || p.new === 'bn')) {
          lang = p.new;
          applyI18n();
        }
        if (p.lwwToast) {
          const hint = $('editing-presence-hint');
          if (hint) hint.textContent = p.lwwToast;
        }
      } else if (ev.type === 'editing_presence') {
        const hint = $('editing-presence-hint');
        if (hint && (p.editors || []).length > 0) {
          hint.textContent = 'Also editing on: ' + p.editors.join(', ');
        }
      } else if (ev.type === 'keys_changed') {
        loadMaskedModels();
      }
    } else if (ch === 'logs') {
      allLogs.push(p);
      renderLogs();
    } else if (ch.startsWith('terminal:') && term) {
      if (ev.type === 'output' && p.data) {
        if (!activeTerminalId) activeTerminalId = p.sessionId;
        if (p.sessionId === activeTerminalId) term.write(p.data);
      }
    }
  }

  function connectWs() {
    const proto = location.protocol === 'https:' ? 'wss' : 'ws';
    ws = new WebSocket(`${proto}://${location.host}/ws?token=${encodeURIComponent(token)}&last_seen_seq=${lastSeenSeq}`);
    ws.onmessage = (msg) => {
      try {
        const data = JSON.parse(msg.data);
        if (data.type === 'hello') {
          $('view-only-toggle').checked = !!data.viewOnly;
          if (data.missedCount > 0) {
            const b = $('away-badge');
            b.textContent = `While you were away (${data.missedCount})`;
            b.classList.remove('hidden');
            const list = $('away-list');
            list.innerHTML = '';
            (data.missed || []).forEach((m) => {
              const li = document.createElement('li');
              li.textContent = `[${m.channel}] ${m.type}`;
              list.appendChild(li);
            });
          }
          (data.backfill || []).forEach(handleEvent);
        } else if (data.type === 'event' && data.event) {
          handleEvent(data.event);
        }
      } catch (_) {}
    };
    ws.onclose = () => setTimeout(connectWs, 2500);
  }

  editor = new window.OfflineCodeEditor($('codemirror-host'));
  term = new window.OfflineTerminal($('xterm-host'), {
    onData: (d) => activeTerminalId && sendCommand('terminal.input', { sessionId: activeTerminalId, data: d }),
    onResize: (cols, rows) => activeTerminalId && sendCommand('terminal.resize', { sessionId: activeTerminalId, cols, rows }),
  });

  apiGet('/api/state')
    .then((state) => {
      $('wifi-chip').textContent = state.wifiSsid || 'WiFi';
      $('presence-chip').textContent = (state.connectedCount || 1) + ' viewer(s)';
      $('view-only-toggle').checked = !!state.effectiveViewOnly;
      terminalSessions = state.terminalSessions || [];
      if (terminalSessions.length > 0) activeTerminalId = terminalSessions[0].id;
      applyI18n();
      connectWs();
    })
    .catch(() => {});
})();
