(function (root) {
  'use strict';
  const T = root.Translator;
  class TranslationSession {
    constructor(bridge, client, changed = () => {}) {
      this.bridge = bridge; this.client = client; this.changed = changed;
      this.text = ''; this.source = 'auto'; this.target = 'smart'; this.settings = {};
      this.cards = []; this.note = ''; this.clipboardRevision = 0; this.batch = 0; this.closed = false;
    }
    signature() { const d = T.direction(this.text, this.source, this.target); return JSON.stringify([this.text, d.from, d.to, T.channels(this.settings).map(p => [p.id,p.revision || 0,p.ready !== false]).sort()]); }
    edit(text, source = this.source, target = this.target) {
      if (text === this.text && source === this.source && target === this.target) return;
      // Publish the new text before stop() notifies the view, preserving the browser's marked text.
      this.clipboardRevision++; this.text = text; this.source = source; this.target = target; this.note = ''; this.stop();
    }
    configure(settings) {
      this.clipboardRevision++;
      const before = this.signature(), oldTarget = this.settings.defaultTarget || 'smart'; this.settings = {...settings};
      const nextTarget = this.settings.defaultTarget || 'smart';
      if (oldTarget !== nextTarget && ['smart','zh','en','ja','ko','fr','de','es','ru'].includes(nextTarget)) this.target = nextTarget;
      if (this.signature() !== before) this.stop();
      const current = T.channels(this.settings);
      for (const card of this.cards) {
        const model = current.find(p => p.id === card.provider.id);
        if (model && model.revision === card.provider.revision) card.provider = model;
      }
      this.changed();
    }
    async open(event) {
      const revision = ++this.clipboardRevision;
      if (this.closed || !event.readClipboard || this.settings.readClipboardOnOpen !== 'true') return;
      try {
        const text = await this.bridge.clipboard.readText(event.id);
        if (this.closed || revision !== this.clipboardRevision || this.settings.readClipboardOnOpen !== 'true') return;
        T.validate(text); this.edit(text); this.note = 'clipboard_loaded'; this.translate(true);
      } catch (error) {
        if (!this.closed && revision === this.clipboardRevision) {
          const code = error.code || error.message || 'clipboard_failed';
          this.note = ['empty','clipboard_empty'].includes(code) ? '' : code; this.changed();
        }
      }
    }
    translate(reuse = false) {
      this.clipboardRevision++;
      try { T.validate(this.text); } catch (error) { this.note = error.code; this.changed(); return; }
      const key = this.signature(), providers = T.channels(this.settings);
      if (!providers.length) { this.note = 'no_channels'; this.changed(); return; }
      if (this.cards.length && this.cards.every(c => c.key === key) && this.cards.some(c => ['loading','queued'].includes(c.status))) return;
      if (reuse && this.cards.length && this.cards.every(c => c.key === key && ['success','loading','queued'].includes(c.status))) return;
      const previous = this.cards; this.stop(); const batch = ++this.batch;
      const direction = T.direction(this.text, this.source, this.target), text = this.text;
      this.cards = providers.map(provider => {
        const old = reuse && previous.find(c => c.provider.id === provider.id && c.key === key && c.status === 'success');
        return old || {provider, key, ...direction, status:'queued', text:'', error:'', controller:null};
      });
      this.pump = () => {
        if (this.closed || batch !== this.batch) return;
        let active = this.cards.filter(c => c.status === 'loading').length;
        for (const card of this.cards) {
          if (active >= 3) break;
          if (card.status !== 'queued') continue;
          if (card.provider.key && !card.provider.ready) { card.status = 'error'; card.error = 'credential_missing'; continue; }
          active++; card.status = 'loading'; const controller = new AbortController(), start = Date.now(); card.controller = controller;
          this.client.translate(card.provider, text, direction.from, direction.to, controller.signal).then(result => {
            if (batch !== this.batch || card.controller !== controller || card.status !== 'loading') return;
            card.status = 'success'; card.text = result; card.ms = Date.now() - start;
          }).catch(error => {
            if (batch !== this.batch || card.controller !== controller || card.status !== 'loading') return;
            card.status = 'error'; card.error = error.code || error.message || 'service_unavailable'; card.errorInfo = error.info;
          }).finally(() => { if (batch === this.batch && !this.closed) { this.pump(); this.changed(); } });
        }
        this.changed();
      };
      this.pump();
    }
    stop(id) {
      for (const card of this.cards) if ((!id || card.provider.id === id) && ['loading','queued'].includes(card.status)) {
        card.status = 'stopped'; card.controller?.abort();
      }
      this.changed();
    }
    retry(id) {
      const card = this.cards.find(c => c.provider.id === id);
      if (!card || card.key !== this.signature() || !T.channels(this.settings).some(p => p.id === id) || ['loading','queued'].includes(card.status)) return;
      card.status = 'queued'; card.error = ''; card.errorInfo = undefined; this.pump?.();
    }
    close() { this.closed = true; this.clipboardRevision++; this.stop(); this.batch++; this.text = ''; this.cards = []; }
  }
  root.TranslationSession = TranslationSession;
  if (typeof module !== 'undefined') module.exports = TranslationSession;
})(globalThis);
