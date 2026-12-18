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
  await page.evaluate(async mobile=>{
    S.model={id:'test',name:'Test',provider:'codex'};
    S.prefs.projects=[{id:'p',name:'Helper bot',leadChat:'lead'}];
    const lead={id:'lead',title:'Helper bot',updated:1,model:S.model,messages:[{id:'m',role:'user',text:'keep this',done:true}]};
    const other={...lead,id:'other'};
    if(mobile){
      S.sessions={lead,other};
      const html=drawerChatRows();
      if(html.includes('open:lead')||!html.includes('open:other'))throw Error('mobile duplicate or unrelated chat hidden');
      await openProject('p');
      if(cur()!==lead || cur().messages[0]?.text!=='keep this')throw Error('existing lead replaced');
    } else {
      S.list=[lead,other]; S.chats={lead,other};S.sel='lead';
      drawSide();
      if(document.querySelector('#side [data-id="lead"]')||!document.querySelector('#side [data-id="other"]')||!document.querySelector('#side [data-act="openproject"].on'))throw Error('desktop sidebar mismatch');
    }
  },mobile);
  await page.close();
 }
 await browser.close();
 console.log('Project sidebar passed on both web layouts');
})().catch(e=>{console.error(e.message);process.exit(1)});
