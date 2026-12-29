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
      this.history = [];
      this.historyIdx = -1;
      this._lineBuf = '';
      this._lines = [''];
      this._lastChunk = '';

      this.input.addEventListener('keydown', (e) => {
        if (e.ctrlKey && e.key.toLowerCase() === 'c') {
          e.preventDefault();
          this.onData && this.onData('\x03');
        } else if (e.key === 'Tab') {
          e.preventDefault();
          this.onData && this.onData('\t');
        } else if (e.key === 'ArrowUp') {
          e.preventDefault();
          if (this.history.length > 0 && this.historyIdx < this.history.length - 1) {
            this.historyIdx++;
            this.input.value = this.history[this.history.length - 1 - this.historyIdx];
          }
        } else if (e.key === 'ArrowDown') {
          e.preventDefault();
          if (this.historyIdx > 0) {
            this.historyIdx--;
            this.input.value = this.history[this.history.length - 1 - this.historyIdx];
          } else {
            this.historyIdx = -1;
            this.input.value = '';
          }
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
      if (cmd.trim()) this.history.push(cmd);
      this.historyIdx = -1;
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
      const raw = String(chunk);
      if (raw === this._lastChunk && raw.includes(' $ ')) return;
      this._lastChunk = raw;
      // Preserve CSI erase-line sequences (\x1b[K, \x1b[0K, \x1b[2K) using
      // private sentinels so mksh prompt redraws don't leave stray prefixes (R2-04).
      const cleaned = raw
        .replace(/\x1b\[2K/g, '\x01')
        .replace(/\x1b\[0?K/g, '\x02')
        .replace(/\x1b\[[0-9;?]*[A-Za-z]/g, '')
        .replace(/\r\n/g, '\n');
      let col = this._lines[this._lines.length - 1].length;
      for (let i = 0; i < cleaned.length; i++) {
        const ch = cleaned[i];
        if (ch === '\x01') {
          this._lines[this._lines.length - 1] = '';
          col = 0;
        } else if (ch === '\x02') {
          const cur = this._lines[this._lines.length - 1];
          this._lines[this._lines.length - 1] = cur.slice(0, col);
        } else if (ch === '\n') {
          this._lines.push('');
          col = 0;
        } else if (ch === '\r') {
          col = 0;
        } else if (ch === '\b') {
          if (col > 0) {
            const cur = this._lines[this._lines.length - 1];
            this._lines[this._lines.length - 1] =
              cur.slice(0, col - 1) + cur.slice(col);
            col--;
          }
        } else {
          const cur = this._lines[this._lines.length - 1];
          this._lines[this._lines.length - 1] =
            cur.slice(0, col) + ch + cur.slice(col + 1);
          col++;
        }
      }
      if (this._lines.length > 500) {
        this._lines = this._lines.slice(this._lines.length - 500);
      }
      this.screen.textContent = this._lines.join('\n');
      this.screen.scrollTop = this.screen.scrollHeight;
    }

    clear() {
      this._lines = [''];
      this._lastChunk = '';
      this.screen.textContent = '';
    }
  }

  window.OfflineTerminal = OfflineTerminal;
})();
