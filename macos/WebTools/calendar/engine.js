/* Civil dates are integer days; the user's OS time zone never changes calendar arithmetic. */
(function(root){
'use strict';
const lunarLibrary=typeof module!=='undefined'?require('./vendor/lunar.js'):root;
const translations=typeof module!=='undefined'?require('./translations.js'):root.CalendarTranslations;
const DAY=86400000, date=(y,m,d)=>Math.floor(Date.UTC(y,m-1,d)/DAY), parts=n=>{const d=new Date(n*DAY);return [d.getUTCFullYear(),d.getUTCMonth()+1,d.getUTCDate(),d.getUTCDay()];};
const key=n=>new Date(n*DAY).toISOString().slice(0,10), supported=n=>Number.isInteger(n)&&n>=date(1901,1,1)&&n<=date(2099,12,31);
const today=(now=new Date())=>{const p=new Intl.DateTimeFormat('en-US',{timeZone:'Asia/Shanghai',year:'numeric',month:'numeric',day:'numeric'}).formatToParts(now);const get=t=>Number(p.find(x=>x.type===t).value);return date(get('year'),get('month'),get('day'));};
const monthStart=n=>{const [y,m]=parts(n);return date(y,m,1);};
const event=(name,kind='festival')=>({name,english:translations[name]||name,kind});
function easter(y){const a=y%19,b=Math.floor(y/100),c=y%100,d=Math.floor(b/4),e=b%4,f=Math.floor((b+8)/25),g=Math.floor((b-f+1)/3),h=(19*a+b-d-g+15)%30,i=Math.floor(c/4),k=c%4,l=(32+2*e+2*i-h-k)%7,m=Math.floor((a+11*h+22*l)/451),n=h+l-7*m+114;return date(y,Math.floor(n/31),n%31+1);}
function decodeSchedule(text,year){
 if(typeof text!=='string'||new TextEncoder().encode(text).length>128*1024)throw new Error('invalid_schedule');
 const s=JSON.parse(text);
 if(s.year!==year||!Number.isInteger(year)||year<1901||year>2099||!Array.isArray(s.papers)||!s.papers.length||!s.papers.every(p=>{try{const u=new URL(p);return typeof p==='string'&&['http:','https:'].includes(u.protocol)&&(u.hostname==='gov.cn'||u.hostname.endsWith('.gov.cn'));}catch{return false;}})||!Array.isArray(s.days)||!s.days.length||s.days.length>366)throw new Error('invalid_schedule');
 const seen=new Set();
 for(const day of s.days){
  if(typeof day.date!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(day.date)||typeof day.isOffDay!=='boolean'||typeof day.name!=='string'||!day.name.trim()||[...day.name].length>80)throw new Error('invalid_schedule');
  const [y,m,d]=day.date.split('-').map(Number);
  if(y!==year||m<1||m>12||d<1||d>31||key(date(y,m,d))!==day.date||seen.has(day.date))throw new Error('invalid_schedule');
  seen.add(day.date);
 }
 const names=s.days.filter(d=>d.isOffDay).map(d=>d.name).join('、');
 if(!['元旦','春节','清明','劳动','端午','中秋','国庆'].every(n=>names.includes(n)))throw new Error('incomplete_schedule');
 return s;
}
class Engine{
 constructor(schedules){this.years=new Set();this.overrides=new Map();this.cache=new Map();for(const schedule of schedules)this.replace(schedule);}
 replace(s){for(const k of this.overrides.keys())if(k.startsWith(s.year+'-'))this.overrides.delete(k);for(const d of s.days)this.overrides.set(d.date,d);this.years.add(s.year);this.cache.clear();}
 day(n){
  const k=key(n);if(this.cache.has(k))return this.cache.get(k);
  const [y,m,d,w]=parts(n),l=lunarLibrary.Solar.fromYmd(y,m,d).getLunar();
  const events=l.getFestivals().map(n=>event(n));if(l.getJieQi())events.push(event(l.getJieQi(),'solarTerm'));
  const fixed={'1-1':'元旦','5-1':'劳动节','10-1':'国庆节','2-14':'情人节','4-1':'愚人节','10-31':'万圣夜','11-1':'诸圣节','12-24':'平安夜','12-25':'圣诞节'};
  if(fixed[m+'-'+d])events.push(event(fixed[m+'-'+d],['1-1','5-1','10-1'].includes(m+'-'+d)?'festival':'international'));
  if(w===0&&m===5&&d>=8&&d<=14)events.push(event('母亲节（美）','international'));
  if(w===0&&m===6&&d>=15&&d<=21)events.push(event('父亲节（美）','international'));
  if(w===4&&m===11&&d>=22&&d<=28)events.push(event('感恩节（美）','international'));
  if((m===3||m===4)&&n===easter(y))events.push(event('复活节（西方）','international'));
  const result={date:n,key:k,day:d,lunarLabel:l.getDay()===1?l.getMonthInChinese()+'月':l.getDayInChinese(),lunarDescription:l.getMonthInChinese()+'月'+l.getDayInChinese(),lunarNumeric:Math.abs(l.getMonth())+'/'+l.getDay()+(l.getMonth()<0?' (leap)':''),zodiac:l.getYearInGanZhi()+'年 · '+l.getYearShengXiao(),events,holiday:this.overrides.get(k),weekend:w===0||w===6};
  if(this.cache.size>1500)this.cache.clear();this.cache.set(k,result);return result;
 }
 countdown(start,holidaysOnly){for(let offset=0;offset<=370;offset++){
  const n=start+offset;
  if(holidaysOnly){if(!this.years.has(parts(n)[0]))return null;const h=this.overrides.get(key(n));if(h?.isOffDay)return {date:n,days:offset,events:[event(h.name)]};}
  else {if(!supported(n))return null;const events=this.day(n).events.filter(e=>e.kind!=='solarTerm'||e.name==='清明');if(events.length)return {date:n,days:offset,events};}
 }return null;}
}
const api={DAY,date,parts,key,today,supported,monthStart,easter,decodeSchedule,Engine,monthGrid:n=>{const first=monthStart(n),offset=(parts(first)[3]+6)%7;return Array.from({length:42},(_,i)=>first-offset+i);}};
if(typeof module!=='undefined')module.exports=api;else root.CalendarCore=api;
})(globalThis);
