// Offline end-to-end test of the generated static site, using a fresh headless browser.
const {chromium}=require(process.env.PJD_PLAYWRIGHT || require.resolve('playwright',{paths:[__dirname,require('node:path').dirname(process.execPath)]}));
const assert=require('node:assert/strict'), fs=require('node:fs'),path=require('node:path');
const {pathToFileURL}=require('node:url');
const base=path.resolve('private/windows-report');
const chrome=process.platform==='darwin'
  ? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
  : path.join(process.env.ProgramFiles,'Google/Chrome/Application/chrome.exe');
const out=path.resolve(process.platform==="darwin" ? "private/probe/html-macos" : "private/probe/html");
(async()=>{
 fs.mkdirSync(out,{recursive:true});
 const browser=await chromium.launch({executablePath:chrome,headless:true,args:['--disable-background-networking']});
 try{
  const context=await browser.newContext({viewport:{width:1340,height:900},offline:true});
  const page=await context.newPage(),errors=[];
  page.on('pageerror',e=>errors.push(e.message));
  page.on('request',r=>{if(!r.url().startsWith('file:')) errors.push('external request')});
  page.setDefaultTimeout(8000);
  await page.goto(pathToFileURL(path.join(base,'index.html')).href);
  const records=JSON.parse(fs.readFileSync(path.join(base,'records.json'),'utf8')).records;
  assert.equal(await page.locator('tbody tr').count(),records.length);
  await page.screenshot({path:path.join(out,'list.png')});
  const groupTotals=records.filter(r=>r.pack.endsWith("Pack"));
  assert.equal(groupTotals.length, records.filter(r=>r.slot || r.hold).length);
  assert.ok((await page.locator('main>p').textContent()).includes(groupTotals.length+' 首新曲'));
  await page.setViewportSize({width:390,height:844});
  await page.selectOption('#filter','hold');
  assert.equal(await page.locator('tbody tr:visible').count(),records.filter(r=>r.hold).length);
  assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth &&
      document.querySelector('.scroll').scrollWidth<=document.querySelector('.scroll').clientWidth));
  await page.screenshot({path:path.join(out,'list-compact.png')});
  await page.setViewportSize({width:1340,height:900});
  await page.selectOption('#filter','2');
  assert.equal(await page.locator('tbody tr:visible audio').count(),10);
  for(const player of await page.locator('tbody tr:visible audio').all()){
    const duration=await player.evaluate(a=>new Promise((resolve,reject)=>{
      a.onloadedmetadata=()=>resolve(a.duration); a.onerror=()=>reject(Error('Core audio metadata')); a.load();
    }));
    assert(Number.isFinite(duration)&&duration>1);
  }
  await page.selectOption("#filter","1");
  await page.selectOption("#group","EdenClubMixPack");
  await page.fill("#q","１３６９ ９００");
  assert.equal(await page.locator('tbody tr:visible').count(),1);
  await page.locator('tbody tr:visible a').click();
  await page.waitForFunction(()=>document.querySelector("#sound").readyState>=1);
  assert.match(page.url(),/#900$/);
  const sel=page.locator('#song'),audio=page.locator('#sound');
  assert.equal(await page.locator('#song option').count(),records.filter(r=>r.slot).length);
  for(const [key,pv] of [['837','1027'],['838','1219'],['839','1125'],['840','1361'],['843','803'],
                          ['846','818'],['849','827'],['877','1216'],['879','1286'],['895','1357'],
                          ['896','1365'],['897','1319'],['898','1378']]){
    await sel.selectOption(key);
    await page.waitForFunction(label=>document.querySelector('#id').textContent.includes(label)
         &&document.querySelector('#sound').readyState>=1,pv);
  }
  await sel.selectOption('900');
  await page.waitForFunction(()=>document.querySelector('#id').textContent.includes('1369')
      &&document.querySelector('#sound').readyState>=1);
  assert.equal(await page.locator('#chart option').count(),4);
  await page.screenshot({path:path.join(out,'listen.png')});
  await page.locator('#seek').fill('500');
  await page.waitForFunction(()=>document.querySelector('#sound').currentTime>1);
  await audio.evaluate(async a=>{ a.muted=true;await a.play() });
  await page.waitForFunction(()=>!document.querySelector('#sound').paused);
  await audio.evaluate(a=>a.pause());
  await sel.selectOption('854');
  await page.waitForFunction(()=>document.querySelector('#id').textContent.includes('1014')
    &&document.querySelector('#sound').readyState>=1);
  assert.equal(await page.locator('#chart option').count(),4);
  await page.selectOption('#track','1');
  await page.waitForFunction(()=>document.querySelector('#sound').readyState>=1);
  assert.match(await page.locator('#sync').textContent(),/五段节奏对照/);
  assert.equal(await audio.evaluate(a=>a.paused),true);
  await page.selectOption('#chart','1');
  await page.setViewportSize({width:390,height:844});
  await page.screenshot({path:path.join(out,'phone.png'),fullPage:true});
  assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
  const counts=await page.evaluate(async()=>{
    let songs=0,tracks=0,charts=0;
    const s=JSON.parse(document.querySelector('#data').textContent);
    for(const [id,row] of Object.entries(s)){
      const img=new Image();
      img.src=row.image;
      await img.decode();
      if(!img.naturalHeight) throw Error("frame "+id);
      for (const tr of row.audio){
        const a=new Audio();
        a.preload="metadata";
        await new Promise((ok,no)=>{
          a.onerror=()=>no(Error("OGG "+id));
          a.onloadedmetadata=()=>Number.isFinite(a.duration)&&a.duration>0?ok():no(Error('duration '+id));
          a.src=tr.file;
        });
        a.onerror=null;a.onloadedmetadata=null;a.removeAttribute('src');a.load();tracks++;
      }
      for(const c of row.charts){
        if(c.counts.reduce((x,y)=>x+y,0)!==c.targets||c.end<=c.cue)throw Error("chart "+id);
        charts++;
      }
      songs++;
    }
    return {songs,tracks,charts};
  });
  assert.deepEqual(errors,[]);
  console.log("Offline Chrome: filters, seek, muted play, mobile layout, all artwork, Vorbis metadata and timelines passed",counts);
 }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
