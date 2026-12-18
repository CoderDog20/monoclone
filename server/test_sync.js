// Run the phone web client's actual sync function against deterministic request fixtures.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const source = fs.readFileSync(__dirname + '/web/app.js', 'utf8');
const start = source.indexOf('async function sync()');
const end = source.indexOf('\n// Model, effort', start);
async function run() {
  const chat = {id: 'chat', updated: 1, messages: [{text: 'old'}]};
  const S = {token: 'fixture', sessions: {chat}, dirty: {chat: 1}, running: {}, since: 999999};
  let puts = 0;
  const context = {S, document: {activeElement: null}, persist() {}, render() {}, updateSync() {},
    async jget(path) {
      assert.equal(path, '/api/sessions?since=0');
      return {sessions: [], now: 1000};
    },
    async api(path, options) {
      puts++;
      assert.equal(options.method, 'PUT');
      // The user edits while the request is in flight. The edit must remain pending.
      S.sessions.chat.messages[0].text = 'new';
      return {ok: true, async json() { return {kept: 'client'}; }};
    }};
  vm.createContext(context); vm.runInContext(source.slice(start, end), context);
  await context.sync();
  assert.equal(puts, 1);
  assert.equal(S.dirty.chat, 1);
  assert.equal(S.sessions.chat.messages[0].text, 'new');
  assert.equal(S.syncing, false);
  // Overlapping polls do not duplicate uploads.
  S.syncing = true;
  await context.sync();
  assert.equal(puts, 1);
  S.syncing = false;
  context.api = async () => ({ok: true, async json() { return {kept: 'client'}; }});
  await context.sync();
  assert.equal(S.dirty.chat, undefined);
  // A failed download is retried even after the old cursor would have passed it.
  delete S.sessions.chat;
  context.jget = async path => path.includes('?') ? {sessions: [{id:'chat', updated:1}], now:1000} : chat;
  await context.sync();
  assert.equal(S.sessions.chat.id, 'chat');
  let saves = 0;
  context.persist = () => { saves++; };
  for (let i=0; i<100; i++) await context.sync();
  assert.equal(saves, 0);
  context.jget = async () => ({sessions:[{id:'chat', deleted:true}], now:2000});
  await context.sync();
  assert.equal(saves, 1);
  assert.equal(S.sessions.chat, undefined);
  console.log('web sync: concurrent edit preservation, upload serialization and old-chat reconciliation passed');
}
run().catch(error => { console.error(error); process.exitCode = 1; });
