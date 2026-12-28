/* Offline LAN xterm.js-compatible terminal bridge widget (zero CDN). */
(function () {
  class OfflineTerminal {
    constructor(host, { onData, onResize } = {}) {
      this.host = host;
      this.onData = onData;
      this.onResize = onResize;
      this.screen = document.createElement('pre');
      this.screen.className = 'xterm-screen';
      const row = document.createElement('div');
      row.className = 'xterm-input-row';
      this.input = document.createElement('input');
      this.input.id = 'xterm-command-input';
      this.input.name = 'xterm_command';
      this.input.type = 'text';
      this.input.placeholder = 'Type command and press Enter (Ctrl+C supported)…';
      this.sendBtn = document.createElement('button');
      this.sendBtn.type = 'button';
      this.sendBtn.className = 'btn-primary';
      this.sendBtn.textContent = 'Run';
      row.appendChild(this.input);
      row.appendChild(this.sendBtn);

      host.innerHTML = '';
      host.appendChild(this.screen);
      host.appendChild(row);

      this.input.addEventListener('keydown', (e) => {
        if (e.ctrlKey && e.key.toLowerCase() === 'c') {
          e.preventDefault();
          this.onData && this.onData('\x03');
        } else if (e.key === 'Tab') {
          e.preventDefault();
          this.onData && this.onData('\t');
        } else if (e.key === 'Enter') {
          e.preventDefault();
          this._submit();
        }
      });
      this.sendBtn.addEventListener('click', () => this._submit());
      window.addEventListener('resize', () => this._emitResize());
    }

    _submit() {
      const cmd = this.input.value;
      this.input.value = '';
      this.onData && this.onData(cmd + '\n');
    }

    _emitResize() {
      const cols = Math.max(40, Math.floor(this.screen.clientWidth / 8));
      const rows = Math.max(12, Math.floor(this.screen.clientHeight / 18));
      this.onResize && this.onResize(cols, rows);
    }

    write(chunk) {
      if (!chunk) return;
      const cleaned = String(chunk)
        .replace(/\x1b\[[0-9;]*[A-Za-z]/g, '')
        .replace(/\r\n/g, '\n')
        .replace(/\r/g, '');
      let out = this.screen.textContent;
      for (let i = 0; i < cleaned.length; i++) {
        const ch = cleaned[i];
        if (ch === '\b') out = out.slice(0, -1);
        else out += ch;
      }
      this.screen.textContent = out;
      this.screen.scrollTop = this.screen.scrollHeight;
    }

    clear() {
      this.screen.textContent = '';
    }
  }

  window.OfflineTerminal = OfflineTerminal;
})();
