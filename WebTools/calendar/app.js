/* The page owns calendar rules; all platform access stays behind the shared SDK. */
(()=>{
'use strict';
const C=window.CalendarCore,$=id=>document.getElementById(id),bridge=window.toolbox;
const engine=new C.Engine(window.CalendarSchedules),state={today:C.today(),selected:C.today(),month:C.monthStart(C.today()),english:false,holidaysOnly:false};
let midnight,disposed=false,updater;const subscriptions=[];
const text=(zh,en)=>state.english?en:zh;
const option=(value,label)=>{const o=document.createElement('option');o.value=value;o.textContent=label;return o;};
function labels(){
 document.documentElement.lang=state.english?'en':'zh-CN';document.title=text('中华日历','Zhonghua Calendar');$('calendar').setAttribute('aria-label',document.title);document.body.classList.toggle('en',state.english);
 $('year').replaceChildren(...Array.from({length:199},(_,i)=>option(1901+i,(1901+i)+text('年',''))));
 $('month').replaceChildren(...Array.from({length:12},(_,i)=>option(i+1,text((i+1)+'月',new Date(Date.UTC(2026,i,1)).toLocaleString('en-US',{month:'long',timeZone:'UTC'})))));
 $('mode').replaceChildren(option('0',text('节日倒计时','Next festival')),option('1',text('中国假期倒计时','Next China holiday')));
 $('today').textContent=text('今天','Today');$('grid').setAttribute('aria-label',text('月历','Month calendar'));
 for(const [id,zh,en] of [['mode','倒计时范围','Countdown scope'],['year','年份','Year'],['month','月份','Month'],['previous','上个月','Previous month'],['next','下个月','Next month']])$(id).setAttribute('aria-label',text(zh,en));
 $('weekdays').replaceChildren(...(state.english?['Mon','Tue','Wed','Thu','Fri','Sat','Sun']:['一','二','三','四','五','六','日']).map(t=>{const s=document.createElement('span');s.textContent=t;return s;}));
}
function render(){
 const focused=document.activeElement?.dataset?.date,[year,month]=C.parts(state.month);
 $('year').value=year;$('month').value=month;$('mode').value=state.holidaysOnly?'1':'0';
 $('previous').disabled=state.month<=C.date(1901,1,1);$('next').disabled=state.month>=C.date(2099,12,1);
 $('grid').replaceChildren(...C.monthGrid(state.month).map(date=>{
  const day=engine.day(date),off=day.holiday?.isOffDay,work=off===false,now=date===state.today,selected=date===state.selected;
  const button=document.createElement('button');button.dataset.date=day.key;button.type='button';button.setAttribute('role','gridcell');button.setAttribute('aria-selected',String(selected));button.tabIndex=selected?0:-1;button.disabled=!C.supported(date);
  button.className=['day',off??day.weekend?'red':'',off?'off':'',now?'current':'',selected?'selected':'',C.monthStart(date)!==state.month?'outside':''].join(' ');
  const number=document.createElement('span');number.className='number';number.textContent=day.day;
  const subtitle=document.createElement('span');subtitle.className='subtitle';subtitle.textContent=day.events[0]?text(day.events[0].name,day.events[0].english):text(day.lunarLabel,day.lunarNumeric);button.append(number,subtitle);
  if(day.holiday||now){const badge=document.createElement('span');badge.className='badge '+(work?'work':!off?'now':'');badge.textContent=text(off?'休':work?'班':'今',off?'Off':work?'Work':'Today');button.append(badge);}
  button.title=[day.key,text(day.lunarDescription,'Lunar '+day.lunarNumeric),...day.events.map(e=>text(e.name,e.english)),...(day.holiday?[text(off?'休':'班',off?'Holiday':'Make-up workday')]:[]),...(now?[text('今天','Today')]:[])].join(' · ');button.setAttribute('aria-label',button.title);
  button.onclick=()=>select(date,true);return button;
 }));
 const day=engine.day(state.selected);$('lunar').textContent=text(day.lunarDescription,'Lunar '+day.lunarNumeric);
 const details=[day.key,...(state.english?[]:[day.zodiac])];
 if(day.holiday)details.push(text(day.holiday.name+(day.holiday.isOffDay?' · 放假':' · 调休上班'),day.holiday.isOffDay?'China: holiday':'China: make-up workday'));
 details.push(...day.events.map(e=>text(e.name,e.english)));
 if(!engine.years.has(C.parts(state.selected)[0]))details.push(text('中国调休安排暂未收录','China holiday schedule unavailable'));
 $('detail').textContent=details.join('  ·  ');
 const upcoming=engine.countdown(state.today,state.holidaysOnly);
 if(upcoming){const names=upcoming.events.map(e=>text(e.name,e.english)).join(' / ');$('countdown').textContent=upcoming.days===0?text(state.holidaysOnly?'正在放假 · '+names:'今天是 '+names,state.holidaysOnly?'Holiday today · '+names:'Today · '+names):text(`距离 ${names} 还有 ${upcoming.days} 天`,`${upcoming.days} days until ${names}`);}
 else $('countdown').textContent=text(state.holidaysOnly?'下一次中国假期安排未收录':'已超出节日查询范围',state.holidaysOnly?'Next China holiday schedule unavailable':'Outside the supported festival range');
 if(focused)document.querySelector(`[data-date="${C.key(state.selected)}"]`)?.focus({preventScroll:true});
}
function select(date,focus=false){if(!C.supported(date))return;state.selected=date;state.month=C.monthStart(date);render();if(focus)document.querySelector(`[data-date="${C.key(date)}"]`)?.focus({preventScroll:true});}
function shift(count){const [y,m]=C.parts(state.month);select(C.date(y,m+count,1));}
function refreshClock(){
 if(disposed)return;const value=C.today();if(value!==state.today){if(state.selected===state.today){state.selected=value;state.month=C.monthStart(value);}state.today=value;render();}
 updater?.start();clearTimeout(midnight);const next=(value+1)*C.DAY-8*3600000;midnight=setTimeout(refreshClock,Math.max(100,next-Date.now()+100));
}
$('year').onchange=e=>select(C.date(+e.target.value,C.parts(state.month)[1],1));$('month').onchange=e=>select(C.date(C.parts(state.month)[0],+e.target.value,1));$('previous').onclick=()=>shift(-1);$('next').onclick=()=>shift(1);$('today').onclick=()=>{refreshClock();select(state.today);showFeedback(text('已回到今天','Back to today'));};$('mode').onchange=e=>{state.holidaysOnly=e.target.value==='1';render();};
$('calendar').addEventListener('keydown',e=>{if(e.target.tagName==='SELECT')return;const step={ArrowLeft:-1,ArrowRight:1,ArrowUp:-7,ArrowDown:7}[e.key];if(step){e.preventDefault();select(state.selected+step,true);}if(e.key==='PageUp'||e.key==='PageDown'){e.preventDefault();shift(e.key==='PageUp'?-1:1);}});
function context(value){
    document.documentElement.dataset.skin = ['clear-sky', 'warm-workbench', 'rose-white', 'lavender', 'minimal'].includes(value.skin) ? value.skin : 'classic';
    document.documentElement.dataset.theme = value.theme;state.english=value.language==='en';document.body.classList.toggle('dark',value.theme==='dark');labels();render();}
function dispose(){disposed=true;clearTimeout(midnight);updater?.stop();subscriptions.forEach(f=>f());}
window.addEventListener('pagehide',dispose,{once:true});
labels();render();
if(bridge){
 subscriptions.push(bridge.onContextChanged(context),bridge.lifecycle.onResume(refreshClock),bridge.lifecycle.onClockChanged(refreshClock));
 bridge.getContext().then(context);
 updater=new window.HolidayUpdater(engine,bridge,render);
 updater.load().then(()=>{if(!disposed)refreshClock();});
}
})();
