(function(root){
'use strict';
const C=typeof module!=='undefined'?require('./engine.js'):root.CalendarCore;
const EPOCH=978307200;
class HolidayUpdater{
 constructor(engine,bridge,changed,now=()=>new Date()){this.engine=engine;this.bridge=bridge;this.changed=changed;this.now=now;this.checks={};this.stopped=false;this.running=null;this.timer=null;}
 async load(){
  const current=C.parts(C.today(this.now()))[0],years=[current,current+1,...Array.from({length:76},(_,i)=>2024+i)].filter((y,i,a)=>y>=2024&&y<=2099&&a.indexOf(y)===i);
  for(let i=0;i<years.length&&!this.stopped;i+=4)await Promise.all(years.slice(i,i+4).map(async y=>{try{const text=await this.bridge.storage.readText(`calendar-data/${y}.json`);if(text!==null&&!this.stopped)this.engine.replace(C.decodeSchedule(text,y));}catch{/* Invalid old cache falls back to the bundled snapshot. */}}));
  try{const text=await this.bridge.storage.readText('calendar-data/checks.json'),checks=JSON.parse(text);if(checks&&typeof checks==='object'&&!Array.isArray(checks))this.checks=checks;}catch{}
  if(!this.stopped)this.changed();
 }
 start(){if(this.stopped)return;if(!this.timer)this.timer=setInterval(()=>this.check(),3600000);return this.check();}
 check(){if(this.stopped)return Promise.resolve();if(!this.running)this.running=this.refresh().finally(()=>{this.running=null;});return this.running;}
 async refresh(){
  const now=this.now(),nowSeconds=now.getTime()/1000-EPOCH,year=C.parts(C.today(now))[0];
  for(const y of [year,year+1].filter(y=>y>=1901&&y<=2099)){
   if(this.stopped)return;
   const next=this.checks[y];if(typeof next==='number'&&Number.isFinite(next)&&next>nowSeconds&&next-nowSeconds<=86400)continue;
   let delay=3600;
   try{
    const response=await this.bridge.network.fetch(`https://raw.githubusercontent.com/NateScarlet/holiday-cn/master/${y}.json`);if(this.stopped)return;
    if(response.status===404)delay=86400;
    else {if(response.status!==200)throw new Error('http_error');const schedule=C.decodeSchedule(response.text,y);await this.bridge.storage.writeText(`calendar-data/${y}.json`,response.text);if(this.stopped)return;this.engine.replace(schedule);this.changed();delay=86400;}
   }catch{if(this.stopped)return;}
   this.checks[y]=nowSeconds+delay;
   try{await this.bridge.storage.writeText('calendar-data/checks.json',JSON.stringify(this.checks));}catch{/* Keep the working schedule even if check-time persistence fails. */}
  }
 }
 stop(){this.stopped=true;clearInterval(this.timer);this.timer=null;}
}
if(typeof module!=='undefined')module.exports=HolidayUpdater;else root.HolidayUpdater=HolidayUpdater;
})(globalThis);
