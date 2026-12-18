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
  const result=await page.evaluate(mobile=>{
    S.sel='fixture'; S.model={id:'test',name:'Test',provider:'codex'};
    const messages=Array.from({length:10000},(_,i)=>({id:String(i),role:i%2?'agent':'user',text:'Message '+i,done:true}));
    const c={id:S.sel,title:'Large chat',model:S.model,folder:'/tmp',messages};
    if(mobile) S.sessions={fixture:c}; else {S.chats={fixture:c};S.tabs=['fixture'];}
    const start=performance.now();
    if(mobile) render(); else draw();
    const scroller=document.querySelector(mobile?'#msgs':'#scroll');
    const height=scroller.scrollHeight;
    const elapsed=performance.now()-start;
    const selector=mobile?'[data-message]':'#log [data-m]';
    const rows=document.querySelectorAll(selector).length;
    const update=performance.now();
    for(let i=0;i<30;i++){
      messages.at(-1).text+='x';
      if(mobile)renderLast();else drawReply();
      void scroller.scrollHeight;
    }
    const updates=performance.now()-update;
    if (rows!==40 || !document.querySelector('[data-m="9999"]').textContent.includes('x'.repeat(30))) throw Error('stream page');
    scroller.scrollTop=0;
    const anchor=()=>document.querySelector('[data-m="9960"]').getBoundingClientRect().top;
    const before=anchor();
    document.querySelector('[data-earlier]').click();
    if(document.querySelectorAll(selector).length!==80 || Math.abs(anchor()-before)>2) throw Error('page anchor');
    if(messages.length!==10000) throw Error('history changed');
    return {mobile,elapsed,rows,updates,height};
  },mobile);
  console.log(result);
  await page.close();
 }
 await browser.close();
})().catch(e=>{console.error(e.message);process.exit(1)});
