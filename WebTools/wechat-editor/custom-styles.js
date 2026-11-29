/* Article styles are data, not executable CSS supplied by an editor. */
window.WechatStyles = (() => {
  'use strict';
  const copy = value => JSON.parse(JSON.stringify(value));
  const keys = new Set([
    'container','h1','h2','h3','h4','h5','h6','p','strong','em','a','ul','ol','li',
    'blockquote','code','pre','hr','img','table','th','td','tr','del',
    '.chapter-number','p.image-paragraph','.image-block','.image-caption',
    '.wf-heading-wrap','.wf-list-marker','.wf-list-body','.wf-list-bullet','.wf-list-number',
    '.wf-quote-mark','.wf-code-frame','.wf-code-header','.wf-code-dot'
  ]);
  const colors = ['accent','text','background','headingColor','linkColor','quoteColor','quoteBackground','tableBackground','tableBorder'];
  const linked = ['headingColor','linkColor','quoteColor','quoteBackground','tableBackground','tableBorder'];
  const ranges = {size:[14,20],line:[1.5,2.2],gap:[8,32],padding:[0,32],tracking:[0,2],h1Size:[20,48],h2Size:[18,32],h3Size:[16,26],h4Size:[14,24],h5Size:[13,22],h6Size:[12,20],listGap:[0,18],listIndent:[16,40],imageRadius:[0,24],imageGap:[8,40],codeSize:[11,17],codeRadius:[0,16]};
  const choices = {font:['sans','serif'],align:['left','justify'],indent:[0,2],headingWeight:[400,500,600,650,700,800,900],headingAlign:['left','center'],headingDecoration:['original','none','bar','line','block'],strongStyle:['original','body','accent','highlight'],quoteStyle:['original','bar','card','plain'],ruleStyle:['original','solid','dashed'],ruleWidth:['original','short','full'],tableDensity:['original','compact','regular','relaxed'],codeTheme:['original','light','dark']};
  const DEFAULT_ID = 'wf-business-blue';
  const builtinIDs = Object.keys(STYLES);
  const allowedProperties = new Set();
  const allowedImages = new Set();
  const declaration = css => {const el=document.createElement('div');el.style.cssText=css;return el.style;};
  // Schema 1 keeps its CSS vocabulary even if a future built-in theme drops a property.
  for (const property of "-webkit-background-clip background background-clip background-color background-image background-size border border-bottom border-collapse border-image border-left border-radius border-right border-spacing border-top box-shadow color display filter font-family font-size font-style font-weight height letter-spacing line-height list-style list-style-type margin max-height max-width opacity overflow overflow-x padding padding-bottom padding-left padding-top position text-align text-decoration text-decoration-color text-indent text-shadow text-transform text-underline-offset width word-break word-wrap white-space box-sizing min-height clear vertical-align overflow-wrap".split(' ')) {
    allowedProperties.add(property);
    const style=declaration(property+':initial');
    for(let i=0;i<style.length;i++)allowedProperties.add(style[i]);
  }
  for (const property of ['float','transform','table-layout']) allowedProperties.add(property);
  // Allow the two historical ornaments when validating existing article snapshots.
  for(const css of ["margin: 36px auto; border: none; height: 24px; background: url(\"data:image/svg+xml,%3Csvg width='100' height='30' xmlns='http://www.w3.org/2000/svg'%3E%3Cpath d='M0,15 Q25,0 50,15 T100,15' stroke='%23c0392b' stroke-width='2' fill='none'/%3E%3C/svg%3E\") repeat-x center; background-size: 80px 24px; max-width: 240px;","margin: 36px auto; border: none; text-align: center; height: 20px; background: url(\"data:image/svg+xml,%3Csvg width='80' height='20' xmlns='http://www.w3.org/2000/svg'%3E%3Ctext x='40' y='12' text-anchor='middle' font-size='20' fill='%232c2c2c'%3E⁂%3C/text%3E%3C/svg%3E\") no-repeat center; background-size: 80px 20px;"])allowedImages.add(declaration(css).backgroundImage);
  function validateBase(base) {
    if(!base||typeof base!=='object'||Array.isArray(base)||typeof base.container!=='string')throw Error('style_invalid');
    const result={};
    for(const [selector,css] of Object.entries(base)) {
      if(!keys.has(selector)||typeof css!=='string'||css.length>12000||/[<>]|@import|expression\s*\(/i.test(css))throw Error('style_invalid');
      const parsed=declaration(css);
      if(css.trim()&&!parsed.length)throw Error('style_invalid');
      for(let i=0;i<parsed.length;i++) {
        const property=parsed[i],value=parsed.getPropertyValue(property);
        if(!allowedProperties.has(property)||(/url\(/i.test(value)&&!allowedImages.has(value)))throw Object.assign(Error('style_invalid'),{field:selector+'.'+property});
      }
      result[selector]=css;
    }
    if(new TextEncoder().encode(JSON.stringify(result)).length>48*1024)throw Error('style_invalid');
    return result;
  }
  function validateValues(values) {
    if(!values||typeof values!=='object'||Array.isArray(values))throw Error('style_invalid');
    const result={};
    for(const [key,value] of Object.entries(values)) {
      let valid=false;
      if(colors.includes(key))valid=typeof value==='string'&&(/^#[a-f0-9]{6}$/i.test(value)||(linked.includes(key)&&value==='auto'));
      else if(ranges[key])valid=typeof value==='number'&&Number.isFinite(value)&&value>=ranges[key][0]&&value<=ranges[key][1];
      else if(choices[key])valid=choices[key].includes(value);
      else if(['underline','imageBorder'].includes(key))valid=typeof value==='boolean';
      if(!valid)throw Error('style_invalid');
      result[key]=value;
    }
    return result;
  }
  function validate(value) {
    if(!value||value.format!==1||typeof value.id!=='string'||value.id.length>100||typeof value.name!=='string'||!value.name.trim()||Array.from(value.name).length>40||typeof value.baseID!=='string'||value.baseID.length>100)throw Error('style_invalid');
    return {format:1,id:value.id,name:value.name.trim(),baseID:value.baseID,base:validateBase(value.base),values:validateValues(value.values)};
  }
  function builtin(id) {id=Object.hasOwn(STYLES,id)?id:DEFAULT_ID;return {format:1,id,name:STYLES[id].name,baseID:id,base:copy(STYLES[id].styles),values:{}};}
  function builtins() {return builtinIDs.map(builtin);}
  function name(id,english=false) {return english?STYLES[id]?.englishName:STYLES[id]?.name;}
  function hex(value,fallback='#3f3f3f') {
    if(/^#[0-9a-f]{6}$/i.test(value))return value.toLowerCase();
    if(/^#[0-9a-f]{3}$/i.test(value))return '#'+[...value.slice(1)].map(c=>c+c).join('');
    const match=value.match(/^rgb\(\s*(\d+)[, ]+\s*(\d+)[, ]+\s*(\d+)\s*\)$/i);
    return match?'#'+match.slice(1).map(n=>Number(n).toString(16).padStart(2,'0')).join(''):fallback;
  }
  function tint(color,ratio=.92) {return '#'+color.slice(1).match(/../g).map(v=>Math.round(parseInt(v,16)*(1-ratio)+255*ratio).toString(16).padStart(2,'0')).join('');}
  const structured = base => Object.hasOwn(base,'.wf-heading-wrap');
  const accentOf = base => hex(declaration(base[structured(base)?'.wf-list-marker':'a']||'').color,'#3498db');
  function controls(snapshot) {
    const styles=resolve(snapshot),get=(selector,key,fallback='')=>declaration(styles[selector]||'').getPropertyValue(key)||fallback;
    const num=(selector,key,fallback)=>{const value=parseFloat(get(selector,key));return Number.isFinite(value)?value:fallback;};
    const layout=structured(snapshot.base),framedCode=!!styles['.wf-code-frame'],accent=snapshot.values.accent||accentOf(snapshot.base);
    return {accent,text:hex(get('p','color',get('container','color'))),background:hex(get('container','background-color'),'#ffffff'),font:/serif/.test(get('container','font-family'))&&!/sans-serif/.test(get('container','font-family'))?'serif':'sans',size:num('container','font-size',16),line:num('p','line-height',num('container','line-height',1.8)),gap:layout||snapshot.base['.chapter-number']?num('p','margin-bottom',24):num('p','margin-top',16),padding:num('container','padding-left',12),align:get('p','text-align')==='justify'?'justify':'left',indent:get('p','text-indent')==='2em'?2:0,tracking:num('container','letter-spacing',0),...Object.fromEntries([1,2,3,4,5,6].map(n=>['h'+n+'Size',num('h'+n,'font-size',26-2*n)])),headingColor:hex(get('h2','color')),headingWeight:num('h2','font-weight',600),headingAlign:get('h2','text-align')==='center'?'center':'left',headingDecoration:'original',strongStyle:'original',linkColor:hex(get('a','color'),accent),underline:get('a','text-decoration-line')==='underline',quoteStyle:'original',quoteColor:hex(get('blockquote','border-left-color'),accent),quoteBackground:hex(get('blockquote','background-color'),tint(accent)),listGap:num('li',layout?'margin-bottom':'margin-top',8),listIndent:layout?num('.wf-list-marker','width',24):num('ul','padding-left',24),imageRadius:num('img','border-top-left-radius',0),imageGap:snapshot.base['.image-block']?num('.image-block','margin-top',24):num('img','margin-top',20),imageBorder:!['','none','0px'].includes(get('img','border-left-width')),ruleStyle:'original',ruleWidth:'original',tableBackground:hex(get('th','background-color'),tint(accent)),tableBorder:hex(get('td','border-left-color'),'#e0e0e0'),tableDensity:'original',codeTheme:'original',codeSize:framedCode||layout?num('pre','font-size',13):14,codeRadius:num(framedCode?'.wf-code-frame':'pre','border-top-left-radius',0),...Object.fromEntries(Object.entries(snapshot.values).filter(([,v])=>v!=='auto'))};
  }
  function resolve(snapshot) {
    if(typeof snapshot==='string')return STYLES[snapshot]?.styles||STYLES[DEFAULT_ID].styles;
    const styles=copy(snapshot.base),v=snapshot.values,has=key=>Object.hasOwn(v,key),layout=structured(snapshot.base),baseAccent=accentOf(snapshot.base),accent=v.accent||baseAccent;
    const set=(selectors,properties)=>{for(const selector of selectors.split(',')){const style=declaration(styles[selector]||'');for(const [key,value] of Object.entries(properties))style.setProperty(key,String(value),'important');styles[selector]=style.cssText;}};
    const color=(key,fallback=accent)=>v[key]&&v[key]!=='auto'?v[key]:fallback;
    if(has('accent')&&layout) {
      const rgb=hex=>hex.slice(1).match(/../g).map(n=>parseInt(n,16)),before=rgb(baseAccent),after=rgb(accent);
      for(const [selector,css] of Object.entries(styles)) styles[selector]=css.replace(/#[a-f\d]{6}\b/gi,value=>value.toLowerCase()===baseAccent?accent:value).replace(/(rgba?\()\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)/gi,(value,open,r,g,b)=>[r,g,b].every((n,i)=>Number(n)===before[i])?open+after.join(','):value);
      if(baseAccent!==accent)set('a',{'color':accent,'border-bottom-color':accent});
    }
    if(has('accent')&&!layout) {set('a',{'color':accent,'border-bottom-color':accent});set('strong',{'color':accent});set('h1,h2,h3,h4,h5,h6',{'border-color':accent,'color':accent});for(const selector of ['h1','h2','h3','h4','h5','h6','strong']){const original=declaration(snapshot.base[selector]||'');if((original.backgroundColor&&!['transparent','rgba(0, 0, 0, 0)'].includes(original.backgroundColor))||(original.backgroundImage&&original.backgroundImage!=='none'))set(selector,{'background':tint(accent)});}set('blockquote',{'border-left-color':color('quoteColor'),'background-color':color('quoteBackground',tint(accent))});set('th',{'background-color':color('tableBackground',tint(accent))});}
    if(has('text'))set('container,p,li,td',{'color':v.text});
    if(has('background'))set(layout?'container,p,ul,ol,table,td,.wf-heading-wrap':'container',{'background':v.background});
    if(has('font'))set('container,p,h1,h2,h3,h4,h5,h6,blockquote,th,td',{'font-family':v.font==='serif'?'Georgia,"Songti SC","STSong",serif':'-apple-system,BlinkMacSystemFont,"PingFang SC","Segoe UI",sans-serif'});
    if(has('size'))set('container,p,li,blockquote',{'font-size':v.size+'px'});
    if(has('line'))set('container,p,li,blockquote',{'line-height':v.line});
    if(has('gap'))set('p',{'margin-top':layout||styles['.chapter-number']?'0':v.gap+'px','margin-bottom':v.gap+'px'});
    if(has('padding'))set('container',{'padding-left':v.padding+'px','padding-right':v.padding+'px'});
    if(has('align'))set('p',{'text-align':v.align});
    if(has('indent'))set('p',{'text-indent':v.indent+'em'});
    if(has('tracking'))set('container,p',{'letter-spacing':v.tracking+'px'});
    for(let n=1;n<=6;n++)if(has('h'+n+'Size'))set('h'+n,{'font-size':v['h'+n+'Size']+'px'});
    if(has('headingWeight'))set('h1,h2,h3,h4,h5,h6',{'font-weight':v.headingWeight});
    if(has('headingAlign'))set('h1,h2,h3,h4,h5,h6',{'text-align':v.headingAlign});
    if(has('headingColor')&&(!layout||v.headingColor!=='auto'))set('h1,h2,h3,h4,h5,h6',{'color':color('headingColor')});
    if(v.headingDecoration&&v.headingDecoration!=='original') {
      set('h2',{'border':'none','background':'transparent','padding':'0','box-shadow':'none'});
      if(layout)set('h2',{'display':'block','border-radius':'0'});
      if(v.headingDecoration==='bar')set('h2',{'border-left':`4px solid ${accent}`,'padding-left':'12px'});
      if(v.headingDecoration==='line')set('h2',{'border-bottom':`2px solid ${accent}`,'padding-bottom':'8px'});
      if(v.headingDecoration==='block')set('h2',{'background':tint(accent),'padding':'10px 12px','border-radius':'4px'});
      if(!has('headingColor'))set('h2',{'color':accent});
    }
    if(v.strongStyle&&v.strongStyle!=='original'){set('strong',{'color':v.strongStyle==='body'?(v.text||hex(declaration(styles.container).color)):accent,'background':v.strongStyle==='highlight'?tint(accent):'transparent','padding':v.strongStyle==='highlight'?'1px 3px':'0'});if(layout)set('strong',{'border':'none'});}
    if(has('linkColor')&&(!layout||v.linkColor!=='auto'))set('a',{'color':color('linkColor'),'border-bottom-color':color('linkColor')});
    if(has('underline'))set('a',{'text-decoration':v.underline?'underline':'none','border-bottom':'none'});
    if(v.quoteStyle&&v.quoteStyle!=='original')set('blockquote',{'border':v.quoteStyle==='card'?`1px solid ${tint(color('quoteColor'),.7)}`:'none','border-left':v.quoteStyle==='bar'?`3px solid ${color('quoteColor')}`:'none','background':v.quoteStyle==='plain'?'transparent':color('quoteBackground',tint(accent)),'padding':v.quoteStyle==='plain'?'4px 16px':'12px 16px','border-radius':v.quoteStyle==='card'?'8px':'0'});
    if(layout&&v.quoteStyle&&v.quoteStyle!=='original')set('blockquote',{'box-shadow':'none'});
    if(has('quoteColor')&&(!layout||v.quoteColor!=='auto'))set('blockquote',{'border-color':color('quoteColor')});
    if(has('quoteBackground')&&v.quoteStyle!=='plain'&&(!layout||v.quoteBackground!=='auto'))set('blockquote',{'background':color('quoteBackground',tint(accent))});
    if(has('listGap'))set('li',{'margin-top':layout?'0':v.listGap+'px','margin-bottom':v.listGap+'px'});
    if(has('listIndent')){if(layout){set('.wf-list-marker',{'width':v.listIndent+'px'});set('.wf-list-body',{'margin-left':v.listIndent+'px'});}else set('ul,ol',{'padding-left':v.listIndent+'px'});}
    if(has('imageRadius'))set('img',{'border-radius':v.imageRadius+'px'});
    if(has('imageGap'))set(styles['.image-block']?'.image-block':'img',{'margin-top':v.imageGap+'px','margin-bottom':v.imageGap+'px'});
    if(has('imageBorder'))set('img',{'border':v.imageBorder?`1px solid ${tint(accent,.7)}`:'none'});
    if(v.ruleStyle&&v.ruleStyle!=='original')set('hr',{'background':'none','height':'0','border':'none','border-top':`1px ${v.ruleStyle} ${tint(accent,.4)}`});
    if(v.ruleWidth&&v.ruleWidth!=='original')set('hr',{'width':v.ruleWidth==='short'?'26%':'100%','max-width':'100%','margin-left':'auto','margin-right':'auto'});
    if(has('tableBackground')&&(!layout||v.tableBackground!=='auto'))set('th',{'background':color('tableBackground',tint(accent))});
    if(has('tableBorder')&&(!layout||v.tableBorder!=='auto'))set('table,th,td,tr',{'border-color':color('tableBorder',tint(accent,.75))});
    if(v.tableDensity&&v.tableDensity!=='original')set('th,td',{'padding':({compact:'6px 8px',regular:'10px 12px',relaxed:'14px 16px'})[v.tableDensity]});
    const framedCode=!!styles['.wf-code-frame'];
    if(v.codeTheme&&v.codeTheme!=='original'){set(framedCode?'pre,.wf-code-frame':'pre',{'background':v.codeTheme==='dark'?'#242c38':'#f3f5f8','box-shadow':'none'});if(framedCode)set('.wf-code-header',{'background':v.codeTheme==='dark'?'#334155':'#e2e8f0'});}
    if(has('codeRadius'))set(framedCode?'.wf-code-frame':'pre',{'border-radius':v.codeRadius+'px'});
    return styles;
  }
  class Store {
    constructor(storage) {this.storage=storage;this.data={format:1,defaultID:DEFAULT_ID,styles:[]};this.loaded=false;this.busy=false;}
    async load() {
      const text=await this.storage.readText('preferences/article-styles.json');
      if(text!==null&&text!==undefined) {
        const value=JSON.parse(text);
        if(value.format!==1||!Array.isArray(value.styles)||typeof value.defaultID!=='string')throw Error('style_invalid');
        const styles=value.styles.map(validate),ids=new Set(),names=new Set();
        for(const s of styles){if(!/^custom-[a-z0-9-]+$/i.test(s.id)||ids.has(s.id)||names.has(s.name.toLocaleLowerCase()))throw Error('style_invalid');ids.add(s.id);names.add(s.name.toLocaleLowerCase());}
        this.data={format:1,defaultID:Object.hasOwn(STYLES,value.defaultID)||ids.has(value.defaultID)?value.defaultID:DEFAULT_ID,styles};
      }
      this.loaded=true;
    }
    get(id) {const found=this.data.styles.find(s=>s.id===id);return found?copy(found):Object.hasOwn(STYLES,id)?builtin(id):null;}
    defaultStyle() {return this.get(this.data.defaultID)||builtin(DEFAULT_ID);}
    async commit(data) {
      if(!this.loaded)throw Error('style_unavailable');if(this.busy)throw Error('style_busy');
      const text=JSON.stringify(data);if(new TextEncoder().encode(text).length>128*1024)throw Error('style_quota');
      this.busy=true;try{await this.storage.writeText('preferences/article-styles.json',text);this.data=copy(data);}finally{this.busy=false;}
    }
    async save(snapshot) {const item=validate(snapshot);if(!/^custom-[a-z0-9-]+$/i.test(item.id))throw Error('style_invalid');const data=copy(this.data);if(data.styles.some(s=>s.id!==item.id&&s.name.toLocaleLowerCase()===item.name.toLocaleLowerCase()))throw Error('style_duplicate');const index=data.styles.findIndex(s=>s.id===item.id);if(index<0)data.styles.push(item);else data.styles[index]=item;await this.commit(data);return copy(item);}
    async remove(id) {const data=copy(this.data);data.styles=data.styles.filter(s=>s.id!==id);if(data.defaultID===id)data.defaultID=DEFAULT_ID;await this.commit(data);}
    async setDefault(id) {if(!this.get(id))throw Error('style_invalid');await this.commit({...copy(this.data),defaultID:id});}
  }
  return Object.freeze({copy,builtin,builtins,defaultID:DEFAULT_ID,name,validate,validateValues,controls,resolve,tint,linked,ranges,choices,Store});
})();
