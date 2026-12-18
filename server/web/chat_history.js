"use strict";
// Keep only ids in memory. Recheck eligibility after sync, archive or deletion.
class ChatHistory {
  constructor(lookup) {
    this.lookup = lookup;
    this.ids = [];
    this.index = -1;
  }
  eligible(id) {
    const c = this.lookup(id);
    return c && !c.archived && !c.incognito && c.messages?.length;
  }
  visit(id) {
    if (!id || this.ids[this.index] === id || !this.eligible(id)) return;
    this.ids = this.ids.slice(0, this.index + 1).slice(-99);
    this.index = this.ids.push(id) - 1;
  }
  target(step) {
    if (Math.abs(step) !== 1) return -1;
    for (let i = this.index + step; i >= 0 && i < this.ids.length; i += step) {
      if (this.ids[i] !== this.ids[this.index] && this.eligible(this.ids[i])) return i;
    }
    return -1;
  }
  move(step) {
    const i = this.target(step);
    if (i < 0) return;
    this.index = i;
    return this.ids[i];
  }
  controls(cls) {
    return '<div style="display:flex">' + [[-1,"Back"],[1,"Forward"]].map(([step,label]) =>
      `<button class="${cls}" style="flex:1;min-height:44px" data-act="${label.toLowerCase()}" ${this.target(step) < 0 ? "disabled" : ""}>${label}</button>`
    ).join("") + '</div>';
  }
}

// Retain absolute message indices so command disclosures and copy actions stay attached.
class TranscriptPage {
  render(chat, container, scroller, row, redraw) {
    if (this.id !== chat.id) { this.id = chat.id; this.limit = 40; }
    const messages = chat.messages;
    const start = Math.max(0, messages.length - this.limit);
    const visible = messages.slice(start);
    const cut = Math.max(0, visible.findLastIndex(m => m.role === "user"));
    container.dataset.total = String(messages.length);
    container.innerHTML = (start ? '<button type="button" class="btn" data-earlier style="min-height:44px;width:100%">Show earlier messages</button>' : '') +
      visible.map((m,i) => (i === cut ? '<div class="latest-turn">' : '') + row(m, start+i)).join('') + '</div>';
    const button = container.querySelector('[data-earlier]');
    if (button) button.onclick = () => {
      const anchor = '[data-m="' + start + '"]';
      const before = container.querySelector(anchor).getBoundingClientRect().top;
      this.limit += 40;
      redraw();
      const after = container.querySelector(anchor);
      if (after) scroller.scrollTop += after.getBoundingClientRect().top - before;
    };
  }
}
