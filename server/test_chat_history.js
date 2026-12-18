const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const read = name => fs.readFileSync(__dirname + "/web/" + name, "utf8");
const History = vm.runInNewContext(read("chat_history.js") + "\nChatHistory");
const chats = {a:{messages:[1]}, b:{messages:[2]}, c:{messages:[3]}, draft:{messages:[]}, private:{incognito:true,messages:[4]}};
const h = new History(id => chats[id]);
for (const id of ["a","b","draft","private","c","c"]) h.visit(id);
assert.equal(h.ids.join(","), "a,b,c");
chats.b.archived = true;
assert.equal(h.move(-1), "a");
assert.equal(h.move(1), "c");
delete chats.b;
assert.equal(h.move(-1), "a");
chats.d = {messages:[1]};
h.visit("d");
assert.equal(h.move(1), undefined);
for(let i=0;i<200;i++) { chats[i]={messages:[1]}; h.visit(String(i)); }
assert.equal(h.ids.length,100);
for(const file of ["index.html","desktop.html"]) {
  assert.ok(read(file).includes('src="chat_history.js"'));
}
const S = {sessions:chats, incognito:{a:{private:true}}, sel:"a"};
const current = vm.runInNewContext(read("app.js").match(/^const cur = .*$/m)[0]+"\ncur", {S});
assert.equal(current(), S.incognito.a);
S.sel="d";
assert.equal(current(), chats.d);
S.sel="absent";
assert.equal(current(), undefined);
console.log("History, privacy, branch, availability and lookup checks passed");
