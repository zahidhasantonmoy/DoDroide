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
  let activeFileHash = null;
  let pendingConflictData = null;
  let pendingChatApproval = null;
  let activeGoalApprovals = [];
  let lastSyncedSettings = {};
  let cachedFilePaths = [];
  let _reqSeq = 0;
  const _pendingAcks = new Map();
  let activeTerminalId = null;
  let terminalSessions = [];
  let projectsCache = [];
  let activeProjectId = null;
  let goalsCache = [];
  let ws = null;
  let editor = null;
  let term = null;
  let allLogs = [];

  const $ = (id) => document.getElementById(id);

  async function copyText(raw, label) {
    const text = String(raw || '');
    try {
      if (navigator.clipboard && window.isSecureContext) {
        await navigator.clipboard.writeText(text);
        showToast((label || 'Copied') + '!', 'success');
        return true;
      }
    } catch (_) {}
    try {
      const ta = document.createElement('textarea');
      ta.value = text;
      ta.setAttribute('readonly', '');
      ta.style.position = 'fixed';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.select();
      const ok = document.execCommand('copy');
      ta.remove();
      showToast(ok ? (label || 'Copied') + '!' : 'Copy failed', ok ? 'success' : 'warning');
      return ok;
    } catch (_) {
      showToast('Copy failed', 'warning');
      return false;
    }
  }

  function showToast(msg, type) {
    const stack = $('toast-stack');
    if (!stack) return;
    const tone = type || 'info';
    const iconName = {
      success: 'check',
      warning: 'warning',
      error: 'error',
      sync: 'sync',
      info: 'info',
    }[tone] || 'info';
    const icons = window.DODROIDE_ICONS || {};
    const item = document.createElement('div');
    item.className = 'toast-item toast-' + tone;
    item.innerHTML = `<span class="ico">${icons[iconName] || ''}</span><span></span>`;
    item.querySelectorAll('span')[1].textContent = msg;
    stack.appendChild(item);
    while (stack.children.length > 4) stack.removeChild(stack.firstChild);
    setTimeout(() => {
      item.style.opacity = '0';
      item.style.transform = 'translateX(12px)';
      item.style.transition = 'opacity 180ms ease, transform 180ms ease';
      setTimeout(() => item.remove(), 200);
    }, 3400);
  }

  let _activityCount = 0;
  function setActivity(active) {
    _activityCount = Math.max(0, _activityCount + (active ? 1 : -1));
    const bar = $('activity-bar');
    if (bar) bar.classList.toggle('hidden', _activityCount === 0);
  }

  function setStatusChip(label, toneClass, live) {
    const chip = $('status-chip');
    if (!chip) return;
    chip.className = 'chip ' + toneClass;
    chip.innerHTML = `<span class="pulse-dot${live ? ' live' : ''}"></span>${label}`;
  }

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
    setActivity(true);
    if (ws && ws.readyState === WebSocket.OPEN) {
      const reqId = 'r_' + (++_reqSeq);
      return await new Promise((resolve) => {
        const timer = setTimeout(() => {
          _pendingAcks.delete(reqId);
          setActivity(false);
          resolve({ ok: false, status: 'timeout', message: 'Timed out waiting for phone: ' + action });
        }, 15000);
        _pendingAcks.set(reqId, (ack) => {
          clearTimeout(timer);
          setActivity(false);
          resolve(ack);
        });
        ws.send(JSON.stringify({ type: 'command', reqId, action, params: params || {} }));
      });
    }
    try {
      const res = await fetch('/api/command', {
        method: 'POST',
        headers: authHeaders(),
        body: JSON.stringify({ action, params: params || {} }),
      });
      const data = await res.json();
      if (!res.ok && data.message && data.status !== 'conflict') showToast(data.message, 'warning');
      return data;
    } finally {
      setActivity(false);
    }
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
    if (tab === 'settings') {
      loadMaskedModels();
      hydrateSettings();
    }
  }

  document.querySelectorAll('.nav-btn').forEach((btn) => {
    btn.addEventListener('click', () => switchTab(btn.dataset.tab));
  });

  $('lang-toggle').addEventListener('click', async () => {
    lang = lang === 'en' ? 'bn' : 'en';
    localStorage.setItem('dodroide_lang', lang);
    if ($('setting-lang')) $('setting-lang').value = lang;
    applyI18n();
    await sendCommand('settings.write', { key: 'language', value: lang });
    showToast('Language synced → ' + lang, 'sync');
  });

  $('view-only-toggle').addEventListener('change', async (e) => {
    const enabled = !!e.target.checked;
    const res = await fetch('/api/command', {
      method: 'POST',
      headers: authHeaders(),
      body: JSON.stringify({ action: 'pc_mode.set_view_only', params: { global: false, viewOnly: enabled } }),
    });
    const data = await res.json();
    if (!res.ok || !data.ok) {
      e.target.checked = !enabled;
      showToast((data && data.message) || 'View-only locked by phone', 'warning');
      return;
    }
    showToast(enabled ? 'View-only enabled for this session' : 'Interactive mode enabled', enabled ? 'warning' : 'success');
  });

  $('chat-form').addEventListener('submit', async (e) => {
    e.preventDefault();
    const input = $('chat-input');
    const text = input.value.trim();
    if (!text) return;
    const mode = $('mode-select').value;
    input.value = '';
    const ind = $('chat-activity-indicator');
    if (ind) ind.classList.remove('hidden');
    if (mode === 'goal') {
      const ack = await sendCommand('goal.start', { goal: text });
      if (!ack || !ack.ok) {
        if (ind) ind.classList.add('hidden');
        showToast((ack && ack.message) || 'Failed to start Goal', 'error');
      }
    } else if (activeGoal && activeGoal.status === 'running') {
      await sendCommand('inbox.send', { message: text, urgent: false });
    } else {
      const ack = await sendCommand('chat.send', { message: text, mode });
      if (!ack || !ack.ok) {
        if (ind) ind.classList.add('hidden');
        showToast((ack && ack.message) || 'Failed to send message', 'error');
      }
    }
    const ta = $('chat-input');
    if (ta) ta.style.height = 'auto';
  });

  // Auto-grow multiline composer + Enter submits / Shift+Enter newline + / & @ pickers (BUG-15).
  const SLASH_CMDS = [
    ['/init', 'Generate project context summary'],
    ['/undo', 'Revert last agent file edit'],
    ['/redo', 'Re-apply last undone edit'],
    ['/compact', 'Compress chat history to save tokens'],
    ['/pull', 'Pull latest commits'],
    ['/commit', 'Stage and commit changes'],
    ['/push', 'Push commit to remote'],
    ['/connect', 'Connect GitHub or API keys'],
    ['/browser', 'Run browser automation task'],
    ['/plan', 'Switch to Plan mode'],
    ['/learn', 'Save note to LEARNINGS.md'],
    ['/clear', 'Clear current chat session'],
  ];
  function hideAutocomplete() {
    const pop = $('composer-autocomplete');
    if (pop) pop.classList.add('hidden');
  }
  function showAutocomplete(items, onPick) {
    const pop = $('composer-autocomplete');
    if (!pop) return;
    if (!items.length) { pop.classList.add('hidden'); return; }
    pop.innerHTML = '';
    items.slice(0, 8).forEach(([label, desc]) => {
      const b = document.createElement('button');
      b.type = 'button';
      b.className = 'autocomplete-item';
      const s1 = document.createElement('span');
      s1.className = 'mono';
      s1.textContent = label;
      const s2 = document.createElement('span');
      s2.className = 'muted small';
      s2.textContent = desc || '';
      b.appendChild(s1);
      b.appendChild(s2);
      b.onclick = () => { onPick(label); hideAutocomplete(); };
      pop.appendChild(b);
    });
    pop.classList.remove('hidden');
  }
  const chatInputEl = $('chat-input');
  document.querySelectorAll('.starter-chip').forEach((chip) => {
    chip.addEventListener('click', () => {
      const prompt = chip.getAttribute('data-prompt') || '';
      if (!prompt || !chatInputEl) return;
      chatInputEl.value = prompt;
      chatInputEl.focus();
      chatInputEl.dispatchEvent(new Event('input'));
    });
  });

  if (chatInputEl) {
    chatInputEl.addEventListener('input', () => {
      chatInputEl.style.height = 'auto';
      const nextH = Math.min(180, chatInputEl.scrollHeight);
      chatInputEl.style.height = nextH + 'px';
      chatInputEl.style.overflowY = chatInputEl.scrollHeight > 180 ? 'auto' : 'hidden';
      const val = chatInputEl.value;
      const slashMatch = val.match(/^\/([a-z]*)$/i);
      const atMatch = val.match(/@([^\s]*)$/);
      if (slashMatch) {
        const q = slashMatch[1].toLowerCase();
        showAutocomplete(
          SLASH_CMDS.filter(([c]) => c.slice(1).startsWith(q)),
          (cmd) => { chatInputEl.value = cmd + ' '; chatInputEl.focus(); }
        );
      } else if (atMatch) {
        const q = atMatch[1].toLowerCase();
        const matches = cachedFilePaths
          .filter((fp) => fp.toLowerCase().includes(q))
          .map((fp) => ['@' + fp, 'file']);
        showAutocomplete(matches, (token) => {
          chatInputEl.value = val.replace(/@([^\s]*)$/, token + ' ');
          chatInputEl.focus();
        });
      } else {
        hideAutocomplete();
      }
    });
    chatInputEl.addEventListener('keydown', (e) => {
      if (e.key === 'Escape') hideAutocomplete();
      if (e.key === 'Enter' && !e.shiftKey) {
        e.preventDefault();
        hideAutocomplete();
        $('chat-form').dispatchEvent(new Event('submit', { cancelable: true }));
      }
    });
  }

  $('mode-select').addEventListener('change', (e) => {
    const mode = e.target.value;
    const label = mode.charAt(0).toUpperCase() + mode.slice(1);
    $('mode-pill').textContent = label;
    $('mode-pill').className = mode === 'goal' ? 'chip chip-goal' : 'chip chip-neutral';
    $('chat-input').placeholder =
      mode === 'goal' ? 'Describe your goal…' : 'Ask DoDroide or type / for skills or @ to mention…';
    sendCommand('mode.set', { mode });
  });

  $('chat-stop').addEventListener('click', () => sendCommand('chat.stop', {}));
  if ($('api-health-pill')) {
    $('api-health-pill').addEventListener('click', () => {
      sendCommand('api.recheck', {});
      showToast('Re-checking all configured APIs on phone…', 'sync');
    });
  }
  $('chat-mic').addEventListener('click', () => {
    showToast('Voice dictation: speak into phone mic or send a text goal here.');
  });

  $('new-project-btn').addEventListener('click', async () => {
    const name = prompt('New project name (lowercase letters, digits, hyphens):');
    if (name && name.trim()) {
      await sendCommand('projects.create', { name: name.trim() });
      showToast('Creating project ' + name.trim());
    }
  });

  $('new-goal-btn').addEventListener('click', () => {
    const goal = prompt('Describe your goal:');
    if (goal && goal.trim()) sendCommand('goal.start', { goal: goal.trim() });
  });

  $('file-new-btn').addEventListener('click', async () => {
    const path = prompt('New file path (relative to project):');
    if (path && path.trim()) {
      await sendCommand('file.create', { path: path.trim(), isDir: false, content: '' });
      setTimeout(() => loadFiles(''), 300);
    }
  });

  $('folder-new-btn').addEventListener('click', async () => {
    const path = prompt('New folder path:');
    if (path && path.trim()) {
      await sendCommand('file.create', { path: path.trim(), isDir: true });
      setTimeout(() => loadFiles(''), 300);
    }
  });

  $('code-rename-btn').addEventListener('click', async () => {
    if (!activeFilePath) return;
    const next = prompt('Rename to:', activeFilePath);
    if (next && next.trim() && next !== activeFilePath) {
      await sendCommand('file.rename', { oldPath: activeFilePath, newPath: next.trim() });
      activeFilePath = next.trim();
      $('editor-file-path').textContent = activeFilePath;
      setTimeout(() => loadFiles(''), 300);
    }
  });

  $('code-delete-btn').addEventListener('click', async () => {
    if (!activeFilePath) return;
    const confirmWord = prompt('Type DELETE to delete ' + activeFilePath);
    if (confirmWord === 'DELETE') {
      await sendCommand('file.delete', { path: activeFilePath });
      activeFilePath = null;
      $('editor-file-path').textContent = 'No file open';
      editor && editor.setValue('');
      setTimeout(() => loadFiles(''), 300);
    }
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

  async function saveActiveFile(forceOverwrite) {
    if (!activeFilePath || !editor) return;
    const ack = await sendCommand('file.save', {
      path: activeFilePath,
      content: editor.getValue(),
      expectedHash: activeFileHash,
      forceOverwrite: !!forceOverwrite,
    });
    if (ack && ack.status === 'conflict') {
      pendingConflictData = ack.data || {};
      const cb = $('file-conflict-banner');
      if (cb) cb.classList.remove('hidden');
      showToast('Conflict detected: file changed on phone.', 'warning');
      return;
    }
    if (ack && ack.ok) {
      if (ack.data && ack.data.versionHash) activeFileHash = ack.data.versionHash;
      const cb = $('file-conflict-banner');
      if (cb) cb.classList.add('hidden');
      pendingConflictData = null;
      showToast('Saved ' + activeFilePath, 'success');
    } else if (ack && ack.message) {
      showToast(ack.message, 'error');
    }
  }
  $('code-save-btn').addEventListener('click', () => saveActiveFile(false));
  if ($('conflict-reload-btn')) {
    $('conflict-reload-btn').addEventListener('click', async () => {
      if (!activeFilePath) return;
      const fd = await apiGet('/api/files/read?path=' + encodeURIComponent(activeFilePath));
      activeFileHash = fd.versionHash || null;
      editor && editor.setValue(fd.content || '');
      $('file-conflict-banner').classList.add('hidden');
      pendingConflictData = null;
      showToast('Reloaded phone version of ' + activeFilePath, 'sync');
    });
  }
  if ($('conflict-diff-btn')) {
    $('conflict-diff-btn').addEventListener('click', () => {
      if (!pendingConflictData) return;
      const box = $('code-diff-preview');
      box.textContent =
        '--- phone (' + (pendingConflictData.diskHash || 'disk') + ')\n' +
        (pendingConflictData.diskContent || '') +
        '\n\n+++ web (unsaved)\n' +
        (editor ? editor.getValue() : '');
      box.classList.remove('hidden');
    });
  }
  if ($('conflict-overwrite-btn')) {
    $('conflict-overwrite-btn').addEventListener('click', () => saveActiveFile(true));
  }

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
  if ($('chat-undo-btn')) {
    $('chat-undo-btn').addEventListener('click', async () => {
      const ack = await sendCommand('checkpoint.rollback', {});
      showToast((ack && ack.message) || 'Rolled back last edit', ack && ack.ok ? 'success' : 'warning');
    });
  }
  if ($('chat-export-btn')) {
    $('chat-export-btn').addEventListener('click', () => {
      window.open('/api/reports/chat.md?token=' + encodeURIComponent(token));
    });
  }
  if ($('chat-clear-btn')) {
    $('chat-clear-btn').addEventListener('click', async () => {
      await sendCommand('chat.clear', {});
      renderedMsgIds.clear();
      renderedMsgNodes.clear();
      const feed = $('chat-messages');
      if (feed) {
        feed.querySelectorAll('.msg').forEach((n) => n.remove());
        const empty = $('chat-empty-state');
        if (empty) empty.classList.remove('hidden');
      }
      showToast('Chat cleared', 'success');
    });
  }
  if ($('auto-approve-toggle')) {
    $('auto-approve-toggle').addEventListener('change', async (e) => {
      const enabled = !!e.target.checked;
      const ack = await sendCommand('chat.set_auto_approve', { enabled });
      if (!ack || !ack.ok) {
        e.target.checked = !enabled;
        showToast((ack && ack.message) || 'Failed to update auto-approve', 'warning');
        return;
      }
      showToast(enabled ? 'Auto-approve ON (deny rules stay enforced)' : 'Auto-approve OFF', enabled ? 'warning' : 'success');
    });
  }

  $('browser-pause-btn').addEventListener('click', () => sendCommand('browser.pause', {}));
  $('browser-takeover-btn').addEventListener('click', () => sendCommand('browser.take_over', {}));
  $('browser-stop-btn').addEventListener('click', () => sendCommand('browser.stop', {}));
  $('browser-export-btn').addEventListener('click', () => sendCommand('browser.export_apis', {}));
  if ($('browser-url-form')) {
    $('browser-url-form').addEventListener('submit', async (e) => {
      e.preventDefault();
      const raw = ($('browser-url-input').value || '').trim();
      if (!raw) return;
      const ack = await sendCommand('browser.open', { url: raw });
      if (!ack || !ack.ok) showToast((ack && ack.message) || 'Failed to open URL', 'warning');
      else showToast('Opening ' + raw, 'sync');
    });
  }
  if ($('browser-scroll-up')) {
    $('browser-scroll-up').addEventListener('click', () => sendCommand('browser.scroll', { direction: 'up', pixels: 500 }));
  }
  if ($('browser-scroll-down')) {
    $('browser-scroll-down').addEventListener('click', () => sendCommand('browser.scroll', { direction: 'down', pixels: 500 }));
  }

  $('gh-refresh-btn').addEventListener('click', () => sendCommand('github.action', { op: 'refresh' }));
  $('gh-sync-btn').addEventListener('click', () => sendCommand('github.action', { op: 'pull' }));
  $('gh-push-btn').addEventListener('click', () => sendCommand('github.action', { op: 'push' }));

  $('logs-search').addEventListener('input', renderLogs);
  $('logs-device-filter').addEventListener('change', renderLogs);
  if ($('logs-export-chat-btn')) {
    $('logs-export-chat-btn').addEventListener('click', () => {
      window.open('/api/reports/chat.md?token=' + encodeURIComponent(token));
    });
  }
  $('logs-export-md-btn').addEventListener('click', () => {
    if (!activeGoal) { showToast('No active goal to export.'); return; }
    window.open('/api/reports/' + encodeURIComponent(activeGoal.id) + '.md?token=' + encodeURIComponent(token));
  });
  $('logs-export-btn').addEventListener('click', () => {
    if (!activeGoal) { showToast('No active goal to export.'); return; }
    window.open('/api/logs/' + encodeURIComponent(activeGoal.id) + '/export.zip?token=' + encodeURIComponent(token));
  });

  $('key-rotate-form').addEventListener('submit', async (e) => {
    e.preventDefault();
    const provider = ($('key-provider-input').value || 'custom').trim();
    const secret = ($('key-secret-input').value || '').trim();
    if (!secret) return;
    $('key-secret-input').value = '';
    await sendCommand('keys.add', { provider, secret });
    showToast('Key added/rotated securely (write-only) for ' + provider);
  });

  if ($('setting-theme')) {
    $('setting-theme').addEventListener('change', (e) => {
      applyTheme(e.target.value);
    });
  }

  if ($('chat-browser-preview')) {
    $('chat-browser-preview').addEventListener('click', () => switchTab('browser'));
  }

  $('setting-sync-btn').addEventListener('click', async () => {
    const writes = [
      ['theme', $('setting-theme').value],
      ['language', $('setting-lang').value],
      ['autopilot.unattended', $('setting-unattended').checked],
      ['autopilot.maxTasks', Number($('setting-max-tasks').value || 15)],
      ['autopilot.maxWorkers', Number($('setting-max-workers').value || 2)],
      ['autopilot.riskThreshold', Number($('setting-risk').value || 40)],
      ['power.lowBatteryPct', Number($('setting-battery-pct').value || 15)],
      ['power.autoResumeOnCharge', $('setting-charge-resume').checked],
      ['diffgate.autopilotLineThreshold', Number($('setting-diff-lines').value || 200)],
      ['cost.perGoalCapUsd', Number($('setting-cost-cap').value || 0.5)],
      ['cost.dailyCapUsd', Number($('setting-daily-cap').value || 2.0)],
      ['notifications.quietHoursEnabled', $('setting-quiet').checked],
      ['voice.ttsEnabled', $('setting-tts').checked],
      ['memory.autoLearn', $('setting-autolearn').checked],
      ['editor.fimEnabled', $('setting-fim').checked],
      ['router.localFirst', $('setting-local-first').checked],
    ];
    let sentCount = 0;
    for (const [k, v] of writes) {
      if (lastSyncedSettings[k] !== v) {
        await sendCommand('settings.write', { key: k, value: v });
        lastSyncedSettings[k] = v;
        sentCount++;
      }
    }
    showToast(sentCount > 0 ? `Synced ${sentCount} changed setting(s) to phone` : 'No setting changes to sync');
  });

  $('setting-stop-wifi').addEventListener('change', (e) => {
    sendCommand('pc_mode.set_stop_on_wifi', { enabled: !!e.target.checked });
  });
  $('pc-regen-btn').addEventListener('click', () => {
    sendCommand('pc_mode.regenerate_code', {});
    showToast('New pairing code generated on phone');
  });
  $('pc-revoke-all-btn').addEventListener('click', () => {
    sendCommand('pc_mode.revoke_all', {});
  });
  $('pc-stop-btn').addEventListener('click', () => {
    sendCommand('pc_mode.stop_server', {});
  });
  $('config-save-btn').addEventListener('click', () => {
    sendCommand('config.save_raw', { content: $('config-raw-editor').value });
    showToast('Saving config.json to phone');
  });

  $('away-badge').addEventListener('click', () => $('away-drawer').classList.toggle('hidden'));
  $('away-close').addEventListener('click', () => $('away-drawer').classList.add('hidden'));

  function renderTerminalTabs() {
    const host = $('terminal-tabs');
    if (!host) return;
    host.innerHTML = '';
    terminalSessions.forEach((s) => {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = s.id === activeTerminalId ? 'btn-primary' : 'btn-ghost';
      btn.textContent = s.title || s.id;
      btn.onclick = () => {
        activeTerminalId = s.id;
        renderTerminalTabs();
      };
      host.appendChild(btn);
    });
  }

  function renderProjectsAndGoals() {
    const pList = $('projects-list');
    pList.innerHTML = '';
    if (projectsCache.length === 0) {
      pList.innerHTML = '<li class="muted small">No projects yet on phone.</li>';
    } else {
      projectsCache.forEach((p) => {
        const li = document.createElement('li');
        li.className = 'list-row-flex';
        const nameSpan = document.createElement('span');
        nameSpan.textContent = (p.id === activeProjectId ? '● ' : '') + p.name + ' (' + (p.branch || 'main') + ')';
        nameSpan.style.cursor = 'pointer';
        nameSpan.style.flex = '1';
        nameSpan.onclick = () => {
          sendCommand('projects.switch', { projectId: p.id });
          activeProjectId = p.id;
          preloadFilePaths();
          renderProjectsAndGoals();
          showToast('Switched to project ' + p.name);
        };
        const actions = document.createElement('div');
        actions.className = 'row-actions';
        const ren = document.createElement('button');
        ren.type = 'button';
        ren.className = 'btn-ghost btn-sm';
        ren.textContent = 'Rename';
        ren.onclick = async (ev) => {
          ev.stopPropagation();
          const next = prompt('Rename project "' + p.name + '" to:', p.name);
          if (next && next.trim() && next.trim() !== p.name) {
            await sendCommand('projects.rename', { projectId: p.id, name: next.trim() });
            showToast('Renamed project → ' + next.trim(), 'success');
          }
        };
        const del = document.createElement('button');
        del.type = 'button';
        del.className = 'btn-ghost btn-sm';
        del.textContent = 'Delete';
        del.onclick = async (ev) => {
          ev.stopPropagation();
          if (prompt('Type DELETE to remove project "' + p.name + '":') === 'DELETE') {
            await sendCommand('projects.delete', { projectId: p.id });
            showToast('Deleted project ' + p.name, 'warning');
          }
        };
        actions.appendChild(ren);
        actions.appendChild(del);
        li.appendChild(nameSpan);
        li.appendChild(actions);
        pList.appendChild(li);
      });
    }
    const gList = $('goals-list');
    gList.innerHTML = '';
    if (goalsCache.length === 0) {
      gList.innerHTML = '<li class="muted small">No goals yet.</li>';
    } else {
      goalsCache.forEach((g) => {
        const li = document.createElement('li');
        li.className = 'list-row-flex';
        const label = document.createElement('span');
        label.textContent = `${g.goal || g.id} · ${g.status || ''}`;
        label.style.flex = '1';
        const actions = document.createElement('div');
        actions.className = 'row-actions';
        const toggleBtn = document.createElement('button');
        toggleBtn.type = 'button';
        toggleBtn.className = 'btn-ghost btn-sm';
        toggleBtn.textContent = g.status === 'running' ? 'Pause' : 'Resume';
        toggleBtn.onclick = () =>
          sendCommand(g.status === 'running' ? 'goal.pause' : 'goal.resume', { goalId: g.id });
        const stopBtn = document.createElement('button');
        stopBtn.type = 'button';
        stopBtn.className = 'btn-ghost btn-sm';
        stopBtn.textContent = 'Stop';
        stopBtn.onclick = () => sendCommand('goal.stop', { goalId: g.id });
        actions.appendChild(toggleBtn);
        actions.appendChild(stopBtn);
        li.appendChild(label);
        li.appendChild(actions);
        gList.appendChild(li);
      });
    }
  }

  function applyTheme(theme) {
    const t = theme === 'light' ? 'light' : 'dark';
    document.documentElement.dataset.theme = t;
  }

  function applySettingsToDom(s) {
    if (!s) return;
    Object.assign(lastSyncedSettings, s);
    if (s.theme) {
      if ($('setting-theme')) $('setting-theme').value = s.theme;
      applyTheme(s.theme);
    }
    if (s.language && $('setting-lang')) {
      $('setting-lang').value = s.language;
      lang = s.language;
      applyI18n();
    }
    if (s['autopilot.unattended'] !== undefined) $('setting-unattended').checked = !!s['autopilot.unattended'];
    if (s['autopilot.maxTasks'] !== undefined) $('setting-max-tasks').value = s['autopilot.maxTasks'];
    if (s['autopilot.maxWorkers'] !== undefined) $('setting-max-workers').value = s['autopilot.maxWorkers'];
    if (s['autopilot.riskThreshold'] !== undefined) $('setting-risk').value = s['autopilot.riskThreshold'];
    if (s['power.lowBatteryPct'] !== undefined) $('setting-battery-pct').value = s['power.lowBatteryPct'];
    if (s['power.autoResumeOnCharge'] !== undefined) $('setting-charge-resume').checked = !!s['power.autoResumeOnCharge'];
    if (s['diffgate.autopilotLineThreshold'] !== undefined) $('setting-diff-lines').value = s['diffgate.autopilotLineThreshold'];
    if (s['cost.perGoalCapUsd'] !== undefined) $('setting-cost-cap').value = s['cost.perGoalCapUsd'];
    if (s['cost.dailyCapUsd'] !== undefined) $('setting-daily-cap').value = s['cost.dailyCapUsd'];
    if (s['notifications.quietHoursEnabled'] !== undefined) $('setting-quiet').checked = !!s['notifications.quietHoursEnabled'];
    if (s['voice.ttsEnabled'] !== undefined) $('setting-tts').checked = !!s['voice.ttsEnabled'];
    if (s['memory.autoLearn'] !== undefined) $('setting-autolearn').checked = !!s['memory.autoLearn'];
    if (s['editor.fimEnabled'] !== undefined) $('setting-fim').checked = !!s['editor.fimEnabled'];
    if (s['router.localFirst'] !== undefined) $('setting-local-first').checked = !!s['router.localFirst'];
    if (s['pcMode.stopOnWifiChange'] !== undefined) $('setting-stop-wifi').checked = !!s['pcMode.stopOnWifiChange'];
  }

  async function hydrateSettings() {
    try {
      const data = await apiGet('/api/settings');
      applySettingsToDom(data.settings);
      if (data.pcMode && Array.isArray(data.pcMode.sessions)) {
        const sList = $('pc-sessions-list');
        sList.innerHTML = '';
        data.pcMode.sessions.forEach((sess) => {
          const li = document.createElement('li');
          li.className = 'list-row-flex';
          const info = document.createElement('span');
          info.textContent = `${sess.deviceLabel || sess.id} · ${sess.connected ? 'online' : 'offline'}`;
          const rev = document.createElement('button');
          rev.type = 'button';
          rev.className = 'btn-ghost btn-sm';
          rev.textContent = 'Revoke';
          rev.onclick = async () => {
            await sendCommand('pc_mode.revoke_session', { sessionId: sess.id });
            showToast('Revoked session ' + (sess.deviceLabel || sess.id), 'warning');
            hydrateSettings();
          };
          li.appendChild(info);
          li.appendChild(rev);
          sList.appendChild(li);
        });
      }
      if (Array.isArray(data.settingsAudit)) {
        data.settingsAudit.forEach((e) => pushUniqueLog(e));
        renderLogs();
      }
    } catch (_) {}
  }

  async function loadFiles(dir) {
    try {
      const data = await apiGet('/api/files?dir=' + encodeURIComponent(dir || ''));
      const banner = $('code-empty-banner');
      if (data.noActiveProject) {
        banner.classList.remove('hidden');
        $('file-tree').innerHTML = '';
        return;
      }
      banner.classList.add('hidden');
      const list = $('file-tree');
      list.innerHTML = '';
      if (dir) {
        const up = document.createElement('li');
        up.textContent = '📁 ..';
        up.style.cursor = 'pointer';
        up.onclick = () => loadFiles(dir.split('/').slice(0, -1).join('/'));
        list.appendChild(up);
      }
      (data.entries || []).forEach((item) => {
        if (!item.isDir && !cachedFilePaths.includes(item.path)) {
          cachedFilePaths.push(item.path);
        }
        const li = document.createElement('li');
        li.textContent = (item.isDir ? '📁 ' : '📄 ') + item.path;
        li.style.cursor = 'pointer';
        li.addEventListener('click', async () => {
          if (item.isDir) {
            loadFiles(item.path);
          } else {
            const fd = await apiGet('/api/files/read?path=' + encodeURIComponent(item.path));
            activeFilePath = fd.path;
            activeFileHash = fd.versionHash || null;
            pendingConflictData = null;
            const cb = $('file-conflict-banner');
            if (cb) cb.classList.add('hidden');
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

  async function preloadFilePaths() {
    try {
      const data = await apiGet('/api/files?dir=');
      if (data && !data.noActiveProject && Array.isArray(data.entries)) {
        cachedFilePaths = data.entries
          .filter((item) => !item.isDir && item.path)
          .map((item) => item.path);
      }
    } catch (_) {}
  }

  function renderGoal(goal) {
    activeGoal = goal;
    const slot = $('goal-card-slot');
    if (!goal) {
      slot.classList.add('hidden');
      return;
    }
    if (goal.id) {
      const idx = goalsCache.findIndex((g) => g && g.id === goal.id);
      if (idx >= 0) goalsCache[idx] = goal;
      else goalsCache.unshift(goal);
      renderProjectsAndGoals();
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

  function updateWarmupPill(w) {
    const pill = $('api-health-pill');
    const lbl = $('api-health-label');
    if (!pill || !lbl || !w) return;
    if (w.isRunning) {
      pill.className = 'chip chip-warning';
      lbl.textContent = 'APIs: probing…';
      return;
    }
    const ok = w.healthyCount || 0;
    const total = w.totalCount || 0;
    const ms = w.fastestLatencyMs != null ? ` · ${w.fastestLatencyMs}ms` : '';
    if (total === 0) {
      pill.className = 'chip chip-neutral';
      lbl.textContent = 'APIs: idle';
    } else if (ok > 0) {
      pill.className = 'chip chip-success';
      lbl.textContent = `APIs: ${ok}/${total} OK${ms}`;
    } else {
      pill.className = 'chip chip-error';
      lbl.textContent = `APIs: 0/${total} OK`;
    }
  }

  function renderRichText(target, rawText) {
    const text = String(rawText || '');
    const parts = text.split(/(```[\s\S]*?```)/g);
    parts.forEach((part) => {
      if (part.startsWith('```') && part.endsWith('```')) {
        const inner = part.slice(3, -3).replace(/^[a-zA-Z0-9_-]*\n/, '');
        const pre = document.createElement('pre');
        pre.className = 'code-block';
        pre.textContent = inner;
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'code-copy-btn';
        btn.textContent = 'Copy';
        btn.onclick = () => copyText(inner, 'Code copied');
        pre.appendChild(btn);
        target.appendChild(pre);
      } else {
        const span = document.createElement('span');
        span.innerHTML = part
          .replace(/&/g, '&amp;')
          .replace(/</g, '&lt;')
          .replace(/>/g, '&gt;')
          .replace(/\*\*([^*\n]+)\*\*/g, '<strong>$1</strong>')
          .replace(/`([^`]+)`/g, '<code class="inline-code">$1</code>')
          .replace(/\n/g, '<br>');
        target.appendChild(span);
      }
    });
  }

  const renderedMsgIds = new Set();
  const renderedMsgNodes = new Map();
  function appendChat(payload) {
    if (payload.id && renderedMsgIds.has(payload.id)) {
      const existing = renderedMsgNodes.get(payload.id);
      if (existing) {
        existing.dataset.rawText = String(payload.text || '');
        const body = existing.querySelector('.msg-body');
        if (body) {
          body.innerHTML = '';
          renderRichText(body, payload.text || '');
        }
        if (payload.isInProgress === false) {
          const ind = $('chat-activity-indicator');
          if (ind) ind.classList.add('hidden');
        }
      }
      return;
    }
    if (payload.id) renderedMsgIds.add(payload.id);
    const emptyState = $('chat-empty-state');
    if (emptyState) emptyState.classList.add('hidden');
    const feed = $('chat-messages');
    const el = document.createElement('div');
    const role = payload.role || 'assistant';
    el.className = 'msg ' + role;
    el.dataset.rawText = String(payload.text || '');
    const hdr = document.createElement('div');
    hdr.className = 'msg-header';
    const tag = document.createElement('span');
    tag.className = 'msg-role-tag';
    tag.textContent = role === 'user' ? 'You' : (role === 'assistant' ? 'DoDroide' : role);
    const copyBtn = document.createElement('button');
    copyBtn.type = 'button';
    copyBtn.className = 'msg-copy-btn';
    copyBtn.textContent = 'Copy';
    copyBtn.onclick = () => copyText(el.dataset.rawText || '', role === 'user' ? 'Prompt copied' : 'Copied');
    hdr.appendChild(tag);
    hdr.appendChild(copyBtn);
    el.appendChild(hdr);
    const body = document.createElement('div');
    body.className = 'msg-body';
    renderRichText(body, payload.text || '');
    el.appendChild(body);
    if (payload.id) renderedMsgNodes.set(payload.id, el);
    feed.appendChild(el);
    feed.scrollTop = feed.scrollHeight;
    if (role !== 'user' && payload.isInProgress !== true) {
      const ind = $('chat-activity-indicator');
      if (ind) ind.classList.add('hidden');
    }
  }

  function updateChatMeta(meta) {
    const bar = $('chat-meta-bar');
    if (!bar || !meta) return;
    bar.classList.remove('hidden');
    const prov = meta.provider || '—';
    const used = meta.tokenUsed || 0;
    const budget = meta.tokenBudget || 0;
    if ($('chat-provider-pill')) $('chat-provider-pill').textContent = 'Provider: ' + prov;
    if ($('chat-context-pill')) $('chat-context-pill').textContent = budget > 0 ? `Tokens: ${used}/${budget}` : `Tokens: ${used}`;
    if (meta.autoApprove !== undefined && $('auto-approve-toggle')) {
      $('auto-approve-toggle').checked = !!meta.autoApprove;
    }
    window._lastChatTokens = used;
    if (!activeGoal) renderUsageTierBar(null);
  }

  function renderBrowserState(p) {
    if (!p) return;
    const hasSession = !!(p.url && p.url !== 'about:blank') || p.agentIsDriving || (p.actions && p.actions.length > 0);
    const previewCard = $('chat-browser-preview');
    if (previewCard) {
      const showPreview = hasSession || !!p.agentActivity || !!p.snapshot || !!p.isLoading;
      previewCard.classList.toggle('hidden', !showPreview);
      previewCard.classList.toggle('is-driving', !!p.agentIsDriving);
      if (showPreview) {
        const snapTitle = (p.snapshot && p.snapshot.title) ? p.snapshot.title : '';
        const elCount = (p.snapshot && Array.isArray(p.snapshot.elements)) ? p.snapshot.elements.length : 0;
        if ($('chat-browser-preview-title')) {
          $('chat-browser-preview-title').textContent = snapTitle || 'Browser Preview';
        }
        if ($('chat-browser-preview-url')) {
          $('chat-browser-preview-url').textContent = p.url || 'about:blank';
        }
        if ($('chat-browser-preview-status')) {
          $('chat-browser-preview-status').textContent = p.isLoading ? 'Loading…' : (p.agentIsDriving ? 'Active' : 'Ready');
          $('chat-browser-preview-status').className = p.agentIsDriving ? 'chip chip-success' : 'chip chip-neutral';
        }
        if ($('chat-browser-preview-activity')) {
          $('chat-browser-preview-activity').textContent = p.agentActivity || (elCount > 0 ? `${elCount} interactive DOM elements` : 'Click to open live Browser view');
        }
        const thumb = $('chat-browser-preview-thumb');
        const ico = $('chat-browser-preview-icon');
        if (thumb && ico) {
          if (p.dataUrl) {
            thumb.src = p.dataUrl;
            thumb.classList.remove('hidden');
            ico.classList.add('hidden');
          } else {
            thumb.classList.add('hidden');
            ico.classList.remove('hidden');
          }
        }
      }
    }
    ['browser-pause-btn', 'browser-takeover-btn', 'browser-stop-btn', 'browser-export-btn'].forEach((id) => {
      const btn = $(id);
      if (btn) btn.disabled = !hasSession;
    });
    if ($('browser-pause-btn')) $('browser-pause-btn').textContent = p.isPaused ? 'Resume' : 'Pause';
    if ($('browser-takeover-btn')) $('browser-takeover-btn').textContent = p.isTakeOver ? 'Hand back' : 'Take over';
    if (p.url) {
      if ($('browser-url')) $('browser-url').textContent = p.url;
      if ($('browser-url-input') && document.activeElement !== $('browser-url-input')) {
        $('browser-url-input').value = p.url;
      }
    }
    const actBanner = $('browser-activity-banner');
    if (actBanner) {
      if (p.agentActivity) {
        $('browser-activity-text').textContent = p.agentActivity;
        actBanner.classList.remove('hidden');
      } else {
        actBanner.classList.add('hidden');
      }
    }
    if (p.dataUrl) {
      $('browser-frame').src = p.dataUrl;
      $('browser-frame').classList.remove('hidden');
      $('browser-idle-placeholder').classList.add('hidden');
    }
    if (p.snapshot) {
      const snap = p.snapshot;
      $('browser-idle-placeholder').classList.add('hidden');
      const domPanel = $('browser-dom-panel');
      if (domPanel) domPanel.classList.remove('hidden');
      if ($('browser-dom-title')) {
        $('browser-dom-title').textContent = snap.title ? `Live DOM · ${snap.title}` : 'Live Page DOM';
      }
      const blk = $('browser-blocker-banner');
      if (blk) {
        if (snap.blocker) {
          blk.textContent = 'Blocker detected: ' + snap.blocker + ' — click Take over to complete it on your phone.';
          blk.classList.remove('hidden');
        } else {
          blk.classList.add('hidden');
        }
      }
      const elsHost = $('browser-dom-elements');
      if (elsHost) {
        elsHost.innerHTML = '';
        (snap.elements || []).slice(0, 30).forEach((el) => {
          const row = document.createElement('div');
          row.className = 'dom-el-row';
          const refBadge = document.createElement('span');
          refBadge.className = 'dom-el-ref';
          refBadge.textContent = '[' + el.ref + '] <' + (el.tag || 'el') + '>';
          const lbl = document.createElement('span');
          lbl.className = 'dom-el-label';
          lbl.title = el.href || el.label || '';
          lbl.textContent = el.label || el.href || '(element)';
          row.appendChild(refBadge);
          row.appendChild(lbl);
          if ((el.tag || '').toLowerCase() === 'input' || (el.tag || '').toLowerCase() === 'textarea') {
            const typeBtn = document.createElement('button');
            typeBtn.type = 'button';
            typeBtn.className = 'btn-ghost btn-sm';
            typeBtn.textContent = 'Type';
            typeBtn.onclick = () => {
              const txt = prompt('Type into [' + el.ref + '] ' + (el.label || 'input') + ':');
              if (txt !== null) {
                sendCommand('browser.type', { ref: el.ref, text: txt, submit: false });
              }
            };
            row.appendChild(typeBtn);
          }
          const clkBtn = document.createElement('button');
          clkBtn.type = 'button';
          clkBtn.className = 'btn-primary btn-sm';
          clkBtn.textContent = 'Click';
          clkBtn.onclick = () => sendCommand('browser.click', { ref: el.ref });
          row.appendChild(clkBtn);
          elsHost.appendChild(row);
        });
      }
      if ($('browser-dom-text')) {
        $('browser-dom-text').textContent = snap.visibleText || '';
      }
    }
    if (Array.isArray(p.actions)) {
      const ul = $('browser-actions');
      ul.innerHTML = '';
      p.actions.forEach((a) => {
        const li = document.createElement('li');
        li.textContent = `${a.kind}: ${a.detail || ''}`;
        ul.appendChild(li);
      });
    }
    if (Array.isArray(p.capturedApis)) {
      const ul = $('browser-apis');
      ul.innerHTML = '';
      p.capturedApis.forEach((a) => {
        const li = document.createElement('li');
        li.textContent = `${a.method} ${a.url} (${a.status || ''})`;
        ul.appendChild(li);
      });
    }
  }

  function updateToolchainBanner(tc) {
    const b = $('terminal-toolchain-banner');
    if (!b || !tc) return;
    const missing = [];
    if (!tc.hasGit) missing.push('git');
    if (!tc.hasPython) missing.push('python');
    if (!missing.length) { b.classList.add('hidden'); return; }
    b.innerHTML = '';
    const strong = document.createElement('strong');
    strong.textContent = 'Missing on-device runtime(s): ' + missing.join(', ') + '. ';
    const span = document.createElement('span');
    span.className = 'muted small';
    span.textContent = 'Install Termux (or configure a remote shell) to run these tools on this phone.';
    b.appendChild(strong);
    b.appendChild(span);
    b.classList.remove('hidden');
  }

  function renderChatApproval(pa) {
    pendingChatApproval = pa || null;
    const banner = $('chat-approval-banner');
    if (banner) {
      if (!pendingChatApproval) {
        banner.classList.add('hidden');
        banner.innerHTML = '';
      } else {
        banner.classList.remove('hidden');
        banner.innerHTML = '';
        const hdr = document.createElement('div');
        hdr.className = 'panel-header';
        const st = document.createElement('strong');
        st.textContent = 'Approval needed: ' + (pendingChatApproval.toolName || 'tool');
        const chip = document.createElement('span');
        chip.className = 'chip chip-warning';
        chip.textContent = 'Chat / Build';
        hdr.appendChild(st);
        hdr.appendChild(chip);
        const desc = document.createElement('p');
        desc.className = 'mono small';
        desc.style.margin = '6px 0';
        desc.textContent = pendingChatApproval.summary || '';
        const actions = document.createElement('div');
        actions.className = 'row-actions';
        const okBtn = document.createElement('button');
        okBtn.className = 'btn-primary';
        okBtn.textContent = 'Approve';
        okBtn.onclick = () => sendCommand('chat.approve', { approved: true });
        const denyBtn = document.createElement('button');
        denyBtn.className = 'btn-ghost';
        denyBtn.textContent = 'Deny';
        denyBtn.onclick = () => sendCommand('chat.approve', { approved: false });
        actions.appendChild(okBtn);
        actions.appendChild(denyBtn);
        banner.appendChild(hdr);
        banner.appendChild(desc);
        banner.appendChild(actions);
      }
    }
    renderApprovals(activeGoalApprovals);
  }

  function renderApprovals(items) {
    if (Array.isArray(items)) activeGoalApprovals = items;
    const pending = activeGoalApprovals.filter((a) => !a.decision);
    const totalPending = pending.length + (pendingChatApproval ? 1 : 0);
    const badge = $('approvals-count');
    badge.textContent = String(totalPending);
    badge.classList.toggle('hidden', totalPending === 0);
    const host = $('approvals-list');
    host.innerHTML = '';
    if (totalPending === 0) {
      host.innerHTML = '<div class="card muted small">All clear — No pending approvals or Tier-2 hard stops right now.</div>';
      return;
    }
    if (pendingChatApproval) {
      const card = document.createElement('div');
      card.className = 'card approval-banner';
      const title = document.createElement('strong');
      title.textContent = 'Approval needed: ' + (pendingChatApproval.toolName || 'tool');
      const p = document.createElement('p');
      p.className = 'mono small';
      p.textContent = pendingChatApproval.summary || '';
      const row = document.createElement('div');
      row.className = 'row-actions';
      const ok = document.createElement('button');
      ok.className = 'btn-primary';
      ok.textContent = 'Approve';
      ok.onclick = () => sendCommand('chat.approve', { approved: true });
      const deny = document.createElement('button');
      deny.className = 'btn-ghost';
      deny.textContent = 'Deny';
      deny.onclick = () => sendCommand('chat.approve', { approved: false });
      row.appendChild(ok);
      row.appendChild(deny);
      card.appendChild(title);
      card.appendChild(p);
      card.appendChild(row);
      host.appendChild(card);
    }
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

  function pushUniqueLog(entry) {
    if (!entry) return;
    const sig = `${entry.ts || ''}|${entry.source || entry.type || ''}|${entry.key || ''}|${entry.new || ''}|${entry.summary || ''}`;
    if (allLogs.some((x) => `${x.ts || ''}|${x.source || x.type || ''}|${x.key || ''}|${x.new || ''}|${x.summary || ''}` === sig)) {
      return;
    }
    allLogs.push(entry);
  }

  function renderUsageTierBar(goal) {
    const tierBar = $('usage-tier-bar');
    if (!tierBar) return;
    const byTier = (goal && goal.tokens_by_tier) || {};
    const chips = ['strong', 'mid', 'cheap', 'local']
      .map((t) => `<span class="chip chip-neutral">${t}: ${byTier[t] || 0}</span>`);
    const chatTokens = window._lastChatTokens || 0;
    if (chatTokens > 0) {
      chips.unshift(`<span class="chip chip-primary">chat: ${chatTokens}</span>`);
    }
    tierBar.innerHTML = chips.join('');
  }

  function renderLogs() {
    const q = ($('logs-search').value || '').toLowerCase();
    const dev = $('logs-device-filter').value;
    const host = $('logs-list');
    host.innerHTML = '';
    allLogs
      .filter((l) => {
        if (dev && dev !== 'all' && l.device_id && l.device_id !== dev) return false;
        return !q || JSON.stringify(l).toLowerCase().includes(q);
      })
      .slice(-150)
      .reverse()
      .forEach((l) => {
        const el = document.createElement('div');
        el.className = 'log-row';
        const who = l.device_label ? `[${l.device_label}] ` : '';
        el.textContent = `${who}[${l.source || l.type || 'log'}] ${l.summary || (l.key ? l.key + ' → ' + l.new : '')}`;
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
    if (ch === 'chat') {
      if (ev.type === 'mode' && p.mode) {
        $('mode-pill').textContent = p.mode.charAt(0).toUpperCase() + p.mode.slice(1);
      } else if (ev.type === 'meta') {
        updateChatMeta(p);
      } else if (ev.type === 'cleared') {
        renderedMsgIds.clear();
        renderedMsgNodes.clear();
        const feed = $('chat-messages');
        if (feed) {
          feed.querySelectorAll('.msg').forEach((n) => n.remove());
          const empty = $('chat-empty-state');
          if (empty) empty.classList.remove('hidden');
        }
      } else {
        appendChat(p);
      }
    } else if (ch === 'goal') renderGoal(p.goal || p);
    else if (ch === 'approvals') {
      if (ev.type === 'chat_approval') renderChatApproval(p.pending);
      else renderApprovals(p.items || []);
    } else if (ch === 'presence') {
      const pl = $('presence-label');
      if (pl) pl.textContent = (p.connectedCount || 1) + ' viewer(s)';
      const wl = $('wifi-label');
      if (wl && p.wifiSsid) wl.textContent = p.wifiSsid;
      if (p.globalViewOnly === true) $('view-only-toggle').checked = true;
    } else if (ch === 'browser') {
      renderBrowserState(p);
    } else if (ch === 'settings') {
      if (ev.type === 'settings_changed') {
        const obj = {};
        obj[p.key] = p.new;
        applySettingsToDom(obj);
        if (p.lwwToast) {
          showToast(p.lwwToast);
          $('editing-presence-hint').textContent = p.lwwToast;
        }
      } else if (ev.type === 'editing_presence') {
        if ((p.editors || []).length > 0) {
          $('editing-presence-hint').textContent = 'Also editing on: ' + p.editors.join(', ');
        }
      } else if (ev.type === 'keys_changed') {
        loadMaskedModels();
      }
    } else if (ch === 'logs') {
      pushUniqueLog(p);
      if (p.warmup) updateWarmupPill(p.warmup);
      if (p.projects) {
        const prevProj = activeProjectId;
        projectsCache = p.projects;
        activeProjectId = p.activeProjectId || activeProjectId;
        const activeP = projectsCache.find((x) => x.id === activeProjectId);
        if ($('sidebar-active-repo') && activeP) {
          $('sidebar-active-repo').textContent = activeP.name || activeP.id || '—';
        }
        if (activeProjectId && activeProjectId !== prevProj) preloadFilePaths();
        renderProjectsAndGoals();
      }
      renderLogs();
    } else if (ch.startsWith('terminal:')) {
      if (ev.type === 'created' && Array.isArray(p.sessions)) {
        terminalSessions = p.sessions;
        if (!activeTerminalId) activeTerminalId = p.sessionId;
        renderTerminalTabs();
      } else if (ev.type === 'closed' && Array.isArray(p.sessions)) {
        terminalSessions = p.sessions;
        if (activeTerminalId === p.sessionId) {
          activeTerminalId = terminalSessions[0] ? terminalSessions[0].id : null;
        }
        renderTerminalTabs();
      } else if (ev.type === 'output' && p.data && term) {
        if (!activeTerminalId) activeTerminalId = p.sessionId;
        if (p.sessionId === activeTerminalId) term.write(p.data);
      }
    }
  }

  function connectWs() {
    const proto = location.protocol === 'https:' ? 'wss' : 'ws';
    ws = new WebSocket(`${proto}://${location.host}/ws?token=${encodeURIComponent(token)}&last_seen_seq=${lastSeenSeq}`);
    ws.onopen = () => {
      setStatusChip('Connected', 'chip-success', true);
      showToast('Connected to phone engine', 'success');
    };
    ws.onerror = () => {
      setStatusChip('Error', 'chip-error', false);
    };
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
        } else if (data.type === 'command_ack') {
          if (data.reqId && _pendingAcks.has(data.reqId)) {
            const fn = _pendingAcks.get(data.reqId);
            _pendingAcks.delete(data.reqId);
            fn(data);
          } else if (!data.ok && data.message) {
            showToast(data.message, 'warning');
          }
          if (!data.ok && data.status !== 'conflict') {
            const ind = $('chat-activity-indicator');
            if (ind) ind.classList.add('hidden');
          }
        }
      } catch (_) {}
    };
    ws.onclose = () => {
      setStatusChip('Reconnecting…', 'chip-warning', true);
      setTimeout(connectWs, 2500);
    };
  }

  if (window.injectDodroideIcons) window.injectDodroideIcons();

  editor = new window.OfflineCodeEditor($('codemirror-host'));
  term = new window.OfflineTerminal($('xterm-host'), {
    onData: (d) => activeTerminalId && sendCommand('terminal.input', { sessionId: activeTerminalId, data: d }),
    onResize: (cols, rows) => activeTerminalId && sendCommand('terminal.resize', { sessionId: activeTerminalId, cols, rows }),
  });

  apiGet('/api/state')
    .then((state) => {
      const snap = state.snapshot || {};
      const wl = $('wifi-label');
      if (wl) wl.textContent = snap.wifiSsid || state.wifiSsid || 'WiFi';
      const pl = $('presence-label');
      if (pl) pl.textContent = (state.connectedCount || 1) + ' viewer(s)';
      $('view-only-toggle').checked = !!state.effectiveViewOnly;
      terminalSessions = snap.terminalSessions || state.terminalSessions || [];
      if (terminalSessions.length > 0) {
        activeTerminalId = terminalSessions[0].id;
        if (terminalSessions[0].recent && term) term.write(terminalSessions[0].recent);
      }
      renderTerminalTabs();
      projectsCache = snap.projects || [];
      activeProjectId = snap.activeProjectId || null;
      const activeP = projectsCache.find((x) => x.id === activeProjectId);
      if ($('sidebar-active-repo') && activeP) {
        $('sidebar-active-repo').textContent = activeP.name || activeP.id || '—';
      }
      goalsCache = snap.goals || [];
      renderProjectsAndGoals();
      if (snap.activeGoal) renderGoal(snap.activeGoal);
      else renderUsageTierBar(null);
      if (snap.chatMeta) updateChatMeta(snap.chatMeta);
      if (snap.browser) renderBrowserState(snap.browser);
      if (snap.pendingChatApproval !== undefined) renderChatApproval(snap.pendingChatApproval);
      if (snap.toolchain) updateToolchainBanner(snap.toolchain);
      if (snap.settings) applySettingsToDom(snap.settings);
      if (snap.warmup) updateWarmupPill(snap.warmup);
      if (snap.rawAppConfig && $('config-raw-editor')) $('config-raw-editor').value = snap.rawAppConfig;
      if (snap.github) {
        $('gh-status-bar').textContent = snap.github.connectedUser
          ? `Connected as @${snap.github.connectedUser} · ${snap.github.repoCount || 0} repos`
          : (snap.github.lastMessage || 'Not connected — configure GitHub on phone.');
      }
      if (snap.chatMode) {
        const m = snap.chatMode === 'fast' ? 'build' : snap.chatMode;
        if ($('mode-select')) $('mode-select').value = m;
        $('mode-pill').textContent = m.charAt(0).toUpperCase() + m.slice(1);
      }
      if (Array.isArray(snap.chatMessages)) snap.chatMessages.forEach(appendChat);
      if (Array.isArray(snap.settingsAudit)) {
        snap.settingsAudit.forEach((e) => pushUniqueLog(e));
        renderLogs();
      }
      applyI18n();
      preloadFilePaths();
      connectWs();
    })
    .catch(() => {});
})();
