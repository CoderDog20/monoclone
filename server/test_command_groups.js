// Exercise the actual browser helpers without starting the app or making network requests.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
for (const file of ['app.js', 'desktop.js']) {
  const source = fs.readFileSync(`${__dirname}/web/${file}`, 'utf8');
  const start = source.indexOf('// Keep disclosures open');
  const end = source.indexOf(file === 'app.js' ? 'function msgHtml' : 'function messageHTML', start);
  const events = {};
  const ctx = vm.createContext({
    esc: text => String(text).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('"', '&quot;'),
    document: { addEventListener: (name, fn) => { events[name] = fn; } },
  });
  vm.runInContext(source.slice(start, end), ctx);
  const calls = [
    { id: '1', title: 'Bash', detail: 'echo "<hello>"', status: 'completed', at: 0 },
    { id: '2', title: 'Bash', detail: 'pwd', status: 'running', at: 12 },
  ];
  const parts = ctx.commandParts('First done.\nSecond done.', calls);
  assert.deepEqual(JSON.parse(JSON.stringify(parts)), [{calls:[calls[0]]},{words:'First done.'},{calls:[calls[1]]},{words:'Second done.'}]);
  const adjacent = ctx.commandParts('Done.', calls.map(a => ({...a,at:0})));
  assert.equal(adjacent[0].calls.length, 2);
  assert.equal(adjacent[1].words, 'Done.');
  let html = ctx.commandHTML(calls, 'm');
  assert.equal((html.match(/<details/g) || []).length, 3);
  assert.equal((html.match(/<summary/g) || []).length, 3);
  assert(!html.includes(' open'));
  assert(html.includes('2 commands · running'));
  assert(html.includes('&lt;hello>'));
  events.toggle({ target: { dataset: { commandKey: 'm:tools:1:group' }, isConnected: true, open: true } });
  events.toggle({ target: { dataset: { commandKey: 'm:tools:1:1' }, isConnected: true, open: true } });
  html = ctx.commandHTML(calls, 'm');
  assert.equal((html.match(/ open/g) || []).length, 2);
  assert(!ctx.commandHTML(calls, 'different').includes(' open'));
  assert(!ctx.commandHTML([calls[1], {...calls[0],id:'3'}], 'm').includes(' open'));
  assert.equal((ctx.commandHTML(calls.slice(0, 1), 'single').match(/<details/g) || []).length, 1);
  assert.equal(ctx.commandParts('No commands', [])[0].words, 'No commands');
  events.toggle({ target: { dataset: { commandKey: 'm:tools:1:group' }, isConnected: true, open: false } });
  assert(!ctx.commandHTML(calls, 'm').includes('data-command-key="m:tools:1:group" open'));
  // Hit area: padding must sit on the summary, not the details, so the whole tag toggles.
  const css = fs.readFileSync(`${__dirname}/web/${file === 'app.js' ? 'style.css' : 'desktop.css'}`, 'utf8');
  assert(/\.command-group, \.command \{[^}]*padding: 0;/.test(css), `${file}: details padding must be 0`);
  assert(/\.command-group > summary, \.command > summary \{[^}]*padding: 8px;/.test(css), `${file}: summary must carry the padding`);
  console.log(`${file}: grouped commands, nested details, escaping and streaming disclosure state passed`);
}
