const {chromium} = require('playwright');
const fs = require('fs');
const path = require('path');
(async()=>{
 const browser = await chromium.launch({executablePath:process.env.CHROME_PATH || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',headless:true,args:['--use-angle=swiftshader']});
 for (const mobile of [false,true]) {
  const page=await browser.newPage({viewport:mobile?{width:390,height:844}:{width:1100,height:760}});
  const root=path.join(__dirname,'web');
  await page.route('http://mono.test/**', async route=>{
   const url=new URL(route.request().url());
   const f=path.join(root,url.pathname==='/'?'index.html':url.pathname);
   if(fs.existsSync(f) && fs.statSync(f).isFile()) return route.fulfill({path:f});
   await route.fulfill({json:{}});
  });
  await page.goto('http://mono.test/'+(mobile?'index.html':'desktop.html'));
  await page.evaluate(({mobile})=>{
   S.token='test';S.sel='test';S.model={id:'test',name:'Test',provider:'codex'};
   const chat={id:'test',title:'Delivery',folder:'/tmp',model:S.model,messages:[
    {id:'1',role:'user',text:'Earlier',done:true},{id:'2',role:'agent',text:'Old reply.\n'.repeat(60),done:true},
    {id:'3',role:'user',text:'Run pwd',done:true,systemPrompt:'Read instructions silently.'},
    {id:'4',role:'agent',text:'Returned /tmp. No files changed.',done:true,activities:[{id:'c',title:'Context compacted',detail:'System instructions retained.',status:'completed'}]}
   ]};
   S.slash=[{name:'claude-only',description:'Claude',provider:'claude'},{name:'codex-only',description:'Codex',provider:'codex'}];
   if(mobile){S.sessions={test:chat};render();follow();}
   else {document.querySelector(".login")?.remove();document.querySelector("#app").hidden=false;S.chats={test:chat};S.prefs={enabled:[],favorites:[],folders:[],prompts:{}};S.models={claude:[],codex:[],ollama:[],openrouter:[]};drawLog();toBottom();}
  },{mobile});
  await page.evaluate(({mobile}) => {
   const c=mobile?S.sessions.test:S.chats.test;
   const m=c.messages.at(-1);
   m.text='Before commands.\n\nBetween commands.\n\nAfter commands.';
   const middle=[...m.text].indexOf('B',1), end=[...m.text].indexOf('A');
   m.activities=[{id:'first',title:'First command',status:'completed',at:middle},{id:'second',title:'Second command',status:'running',at:end},{id:'third',title:'Third command',status:'running',at:end}];
   if(mobile)renderLast();else drawReply();
   const reply=document.querySelector(mobile?'.latest-turn .agent':'.latest-turn .agent');
   const content=(reply || document.querySelector('.latest-turn')).textContent;
   const sequence=['Before commands.','First command','Between commands.','Second command','Third command','After commands.'];
   let previous=-1;
   for(const word of sequence){const position=content.indexOf(word);if(position<=previous)throw new Error('Tool ordering: '+word+' in '+content);previous=position;}
   const groups=document.querySelectorAll('.latest-turn .command-group');
   if(groups.length!==1 || !groups[0].textContent.includes('2 commands'))throw new Error('Adjacent grouping');
   const key=groups[0].dataset.commandKey;
   groups[0].open=true;groups[0].dispatchEvent(new Event('toggle'));
   m.activities.at(-1).status='completed';
   if(mobile)renderLast();else drawReply();
   if(!document.querySelector(`[data-command-key="${key}"]`).open)throw new Error('Disclosure lost during stream');
   m.text='Returned /tmp. No files changed.';
   m.activities=[{id:'c',title:'Context compacted',detail:'System instructions retained.',status:'completed'}];
   if(mobile)renderLast();else drawReply();
  },{mobile});
  console.log(JSON.stringify({mobile,checks:'chronological commands, adjacent grouping, disclosure survives stream'}));
  await page.waitForTimeout(150);
  await page.screenshot({path:"/tmp/monoclone-debug-browser.png"});
  const result=await page.evaluate(({mobile})=>{
   const scroll=document.querySelector(mobile?'#msgs':'#scroll');
   const turn=document.querySelector('.latest-turn');
   const gap=turn.getBoundingClientRect().top-scroll.getBoundingClientRect().top;
   if(gap < -2 || gap > 35) throw new Error('Short turn not at top: '+JSON.stringify({gap,scroll:scroll.clientHeight,height:scroll.scrollHeight,top:scroll.scrollTop,turn:turn.clientHeight,main:document.querySelector('#main')?.clientHeight,app:document.querySelector('#app')?.clientHeight}));
   if(!turn.textContent.includes('Context compacted'))throw new Error('Missing compaction notice');
   if (!turn.querySelector('.user')?.textContent.includes('Run pwd')) throw new Error('Missing user bubble');
   if (document.querySelector('.system-prompt') || turn.textContent.includes('Read instructions silently.')) throw new Error('Prompt leaked into transcript');
   if (!cur().messages.some(m=>m.systemPrompt==='Read instructions silently.')) throw new Error('Prompt metadata lost');
   if(mobile){S.text='/';const menu=slashHtml();if(menu.includes('claude-only')||!menu.includes('codex-only'))throw new Error('Provider commands');}
   else {document.querySelector('#text').value='/';drawSlash();const menu=document.querySelector('#slash').innerHTML;if(menu.includes('claude-only')||!menu.includes('codex-only'))throw new Error('Provider commands');}
   return {mobile,gap,promptCount:document.querySelectorAll('.system-prompt').length};
  },{mobile});
  console.log(JSON.stringify(result));
  await page.screenshot({path:'/tmp/monoclone-delivery-'+(mobile?'mobile':'desktop')+'.png'});
  await page.evaluate(({mobile}) => {
   if(elapsedText(301) !== '5m 1s' || elapsedText(60) !== '1m 0s') throw new Error('Elapsed formatter');
   const draft={id:'draft',title:'Unsent fixture',model:S.model,messages:[]};
   if(mobile){ S.sessions.draft=draft; if(drawerHtml().includes('Unsent fixture')) throw new Error('Draft in phone list'); }
   else { S.chats.draft=draft;S.tabs=['test','draft'];drawTabs();if(document.querySelector('#tabs').textContent.includes('Unsent fixture'))throw new Error('Draft in tabs'); }
   const c=mobile?S.sessions.test:S.chats.test;
   c.messages.at(-1).done=false;c.messages.at(-1).created=Date.now()-301000;S.running.test=true;
   if(mobile)renderLast();else drawReply();
   const star=document.querySelector(mobile?'.thinking-star':'.status .spin');
   if(!star || getComputedStyle(star).color === 'rgb(232, 115, 69)')throw new Error('Codex star uses Claude color');
   if(mobile){S.sheet={t:'settings',page:null};const list=sheetHtml();if(!list.includes('data-act="setpage:prompts"')||list.includes('s-sub'))throw new Error('Phone settings should be a list of rows');S.sheet={t:'settings',page:'prompts'};const html=sheetHtml();if(!html.includes('s-sub')||html.includes('s-cloud'))throw new Error('Separate cloud editor');S.sheet=null;}
   else{settingsSheet('System prompts');const keys=[...document.querySelectorAll('[data-prompt]')].map(x=>x.dataset.prompt);if(keys.join(',')!=='subscription,local')throw new Error('Separate cloud editor');}
  },{mobile});
  console.log(JSON.stringify({mobile,checks:'draft hidden, shared prompt, source tint, minutes and seconds'}));
  await page.close();
 }
 await browser.close();
})().catch(e=>{console.error(e);process.exit(1)});
