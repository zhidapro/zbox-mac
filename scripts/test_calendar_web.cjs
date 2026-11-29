/* Run with Node during development only; the shipped light app has no Node dependency. */
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),zlib=require('node:zlib');
const base=path.resolve(__dirname,'../WebTools/calendar'),C=require(base+'/engine.js'),Updater=require(base+'/updater.js');
const schedules=[2024,2025,2026].map(y=>JSON.parse(fs.readFileSync(path.resolve(__dirname,`../Sources/CalendarCore/Resources/${y}.json`),'utf8')));
const engine=()=>new C.Engine(schedules),e=engine();
const date=(m,d,y=2026)=>C.date(y,m,d);
assert.equal(e.day(date(10,23)).lunarDescription,'九月十四');assert.equal(e.day(date(10,23)).events[0].name,'霜降');
assert.ok(e.day(date(7,25,2025)).lunarDescription.startsWith('闰六月'));
assert.deepEqual(new Set(e.day(date(10,1,2020)).events.map(x=>x.name)),new Set(['国庆节','中秋节']));
assert.deepEqual(e.day(date(4,5)).events.map(x=>x.name),['清明','复活节（西方）']);
for(const [m,d,name] of [[2,16,'除夕'],[2,17,'春节'],[5,10,'母亲节（美）'],[6,21,'父亲节（美）'],[11,26,'感恩节（美）']])assert.ok(e.day(date(m,d)).events.some(x=>x.name===name));
assert.equal(e.day(date(10,10)).holiday.isOffDay,false);assert.equal(e.day(date(12,25)).holiday,undefined);
assert.equal(e.countdown(date(10,23),false).days,8);assert.equal(e.countdown(date(10,23),true),null);
assert.equal(e.countdown(date(6,7,2024),true).days,1);assert.equal(e.countdown(date(10,3),true).days,0);
assert.equal(e.countdown(date(12,31),false).days,1);assert.equal(e.countdown(date(12,31,2099),false),null);
assert.equal(C.key(C.today(new Date('2026-10-30T16:01:00Z'))),'2026-10-31');
assert.equal(C.key(C.monthGrid(date(10,23))[0]),'2026-09-28');assert.equal(C.key(C.monthGrid(date(10,23))[41]),'2026-11-08');
for(const y of [1901,2000,2024,2099])for(let m=1;m<=12;m++){const grid=C.monthGrid(C.date(y,m,1));assert.equal(grid.length,42);assert.equal(C.parts(grid[0])[3],1);for(const d of grid)assert.ok(e.day(d).lunarLabel);}
for(const s of schedules)assert.equal(C.decodeSchedule(JSON.stringify(s),s.year).year,s.year);
for(const mutate of [s=>s.year=2027,s=>s.days=[],s=>s.days.push(s.days[0]),s=>s.days[0].date='2026-02-30',s=>s.days[0].isOffDay='true',s=>s.papers=['https://gov.cn.evil.example/'],s=>s.days=s.days.slice(0,2),s=>s.days[0].name=' '.repeat(81)]){
 const s=JSON.parse(JSON.stringify(schedules[2]));mutate(s);assert.throws(()=>C.decodeSchedule(JSON.stringify(s),2026));
}
assert.throws(()=>C.decodeSchedule(' '.repeat(131073),2026));
async function updateTests(){
 const now=()=>new Date('2026-10-23T08:00:00Z'),seconds=now().getTime()/1000-978307200;
 const newSchedule=JSON.parse(JSON.stringify(schedules[2]));newSchedule.year=2027;newSchedule.days.forEach(d=>d.date=d.date.replace('2026','2027'));
 for(const scenario of ['success','404','offline','500','invalid','disk']){
  const current=engine(),files=new Map(),urls=[];let changed=0;
  const bridge={storage:{readText:async k=>files.get(k)??null,writeText:async(k,v)=>{if(scenario==='disk')throw Error('disk');files.set(k,v);}},network:{fetch:async url=>{urls.push(url);if(scenario==='offline')throw Error('offline');const y=Number(url.match(/(\d{4})\.json$/)[1]);return {status:scenario==='404'?404:scenario==='500'?500:200,text:scenario==='invalid'?'{}':JSON.stringify(y===2026?schedules[2]:newSchedule)};}}};
  const u=new Updater(current,bridge,()=>changed++,now);await u.load();await u.refresh();assert.equal(urls.length,2);
  assert.equal(current.years.has(2027),scenario==='success');assert.equal(current.day(date(10,10)).holiday.isOffDay,false);
  if(scenario!=='disk')assert.equal(JSON.parse(files.get('calendar-data/checks.json'))['2027'],seconds+(['success','404'].includes(scenario)?86400:3600));
  await u.refresh();assert.equal(urls.length,2);u.stop();await u.check();assert.equal(urls.length,2);
 }
 // Previously cached years and Swift's 2001 epoch survive offline restarts.
 const files=new Map([['calendar-data/2027.json',JSON.stringify(newSchedule)],['calendar-data/checks.json',JSON.stringify({2026:seconds+3600,2027:seconds+3600})]]);
 let calls=0;const u=new Updater(engine(),{storage:{readText:async k=>files.get(k)??null,writeText:async()=>{}},network:{fetch:async()=>{calls++;throw Error('offline');}}},()=>{},now);
 await u.load();assert.ok(u.engine.years.has(2027));await u.refresh();assert.equal(calls,0);u.checks[2027]=seconds+90000;await u.refresh();assert.equal(calls,1);u.stop();
 // A late download cannot change memory or cache after closing.
 let resolve;let writes=0;const closing=new Updater(engine(),{network:{fetch:()=>new Promise(r=>resolve=r)},storage:{writeText:async()=>writes++}},()=>{},now);
 const request=closing.refresh();closing.stop();resolve({status:200,text:JSON.stringify(schedules[2])});await request;assert.equal(writes,0);
}
(async()=>{
 await updateTests();let count=0,mismatches=[];
 if(process.argv[2])for(const line of fs.readFileSync(process.argv[2],'utf8').trim().split('\n')){
  const expected=JSON.parse(line),[y,m,d]=expected.key.split('-').map(Number),actual=e.day(C.date(y,m,d));
  const result={};for(const name of ['key','lunarLabel','lunarDescription','lunarNumeric','zodiac'])result[name]=actual[name];result.events=actual.events.map(({name,english})=>({name,english}));
  try{assert.deepEqual(result,expected);}catch{if(mismatches.length<30)mismatches.push({expected,actual:result});}count++;
 }
 const source=JSON.parse(fs.readFileSync(base+'/vendor/SOURCE.json')),bytes=fs.readFileSync(base+'/vendor/lunar.js');assert.equal(require('node:crypto').createHash('sha256').update(bytes).digest('hex'),source.sha256);
 const report={status:mismatches.length?'failed':'passed',nativeDaysCompared:count,mismatches,library:{...source,bytes:bytes.length,gzipBytes:zlib.gzipSync(bytes).length},checks:['date boundaries, China time, festivals, lunar leap month, countdown gaps','strict annual validation','success/404/offline/500/invalid/disk failure and cancellation','historical cache and Swift epoch preservation']};console.log(JSON.stringify(report,null,2));if(mismatches.length)process.exitCode=1;
})().catch(e=>{console.error(e);process.exitCode=1;});
