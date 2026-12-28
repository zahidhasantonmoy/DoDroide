/* Offline LAN CodeMirror-compatible editor (zero CDN). */
(function () {
  class OfflineCodeEditor {
    constructor(host) {
      this.host = host;
      this.root = document.createElement('div');
      this.root.className = 'cm-editor-offline';
      this.gutter = document.createElement('div');
      this.gutter.className = 'cm-gutter';
      this.textarea = document.createElement('textarea');
      this.textarea.id = 'code-editor-textarea';
      this.textarea.name = 'code_editor';
      this.textarea.className = 'cm-textarea';
      this.textarea.spellcheck = false;
      this.root.appendChild(this.gutter);
      this.root.appendChild(this.textarea);
      host.innerHTML = '';
      host.appendChild(this.root);

      this.textarea.addEventListener('input', () => this._updateGutter());
      this.textarea.addEventListener('keydown', (e) => {
        if (e.key === 'Tab') {
          e.preventDefault();
          const s = this.textarea.selectionStart;
          const end = this.textarea.selectionEnd;
          this.textarea.value =
            this.textarea.value.substring(0, s) + '  ' + this.textarea.value.substring(end);
          this.textarea.selectionStart = this.textarea.selectionEnd = s + 2;
          this._updateGutter();
        }
      });
      this._updateGutter();
    }

    setValue(text) {
      this.textarea.value = text || '';
      this._updateGutter();
    }

    getValue() {
      return this.textarea.value;
    }

    _updateGutter() {
      const count = (this.textarea.value.match(/\n/g) || []).length + 1;
      const lines = [];
      for (let i = 1; i <= count; i++) lines.push(String(i));
      this.gutter.textContent = lines.join('\n');
    }
  }

  window.OfflineCodeEditor = OfflineCodeEditor;
})();
