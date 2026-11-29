/* Browser checks for the source renderer. Run with the review fixture described in implementation.md. */
window.runBlueFreshChecks = async (legacy) => {
  const S=WechatStyles,R=WechatRenderer,errors=[],checks=[];
  const check=(ok,label)=>{(ok?checks:errors).push(label);};
  const holder=document.createElement('div');holder.style.width='350px';document.body.append(holder);
  const read=source=>{holder.innerHTML=R.render(source,S.builtin('blue-fresh'));return holder;};
  const source='正文示例。\n\n## 大学开始卷Token福利了\n\n正文第二段。\n\n![照片](photo "图片来自网络")\n\n![截图](screenshot)\n\n## **02** 标题强调\n\n## 2026年的变化';
  const snapshot=S.validate(S.builtin('blue-fresh'));
  check(snapshot.name==='晴蓝序章'&&S.name('blue-fresh',true)==='Sky Blue Chapters','Chinese and English names');
  check(S.controls(snapshot).gap===24&&S.controls(snapshot).imageGap===24,'custom controls show extracted spacing');
  read(source);
  const css=node=>getComputedStyle(node);
  const paragraph=holder.querySelector('p'),number=holder.querySelector('.chapter-number'),heading=holder.querySelector('h2');
  check(css(paragraph).fontSize==='15px'&&css(paragraph).lineHeight==='26.25px'&&css(paragraph).marginBottom==='24px','body typography');
  check(css(paragraph).letterSpacing==='0.5px'&&css(paragraph).color==='rgb(41, 41, 41)'&&css(paragraph).textAlign==='left','body color, tracking, alignment');
  check(css(number).fontSize==='90px'&&css(number).fontStyle==='italic'&&css(number).fontWeight==='400'&&css(number).letterSpacing==='-8.1px'&&css(number).paddingRight==='8.1px','number typography and optical padding');
  check(css(heading).fontSize==='18px'&&css(heading).fontWeight==='700'&&css(heading).marginTop==='48px'&&css(heading).marginBottom==='26px','chapter title typography and spacing');
  check([...holder.querySelectorAll('.chapter-number')].map(e=>e.textContent).join(',')==='01,02,03','auto numbering without duplicate explicit prefix');
  check(holder.querySelectorAll('h2')[2].textContent.includes('2026年的变化'),'year prefix remains content');
  check(holder.querySelectorAll('.image-block').length===2&&!holder.querySelector('.image-grid'),'images stay vertical');
  check(holder.querySelectorAll('.image-caption').length===1&&holder.querySelector('.image-caption').textContent==='图片来自网络','explicit title becomes optional caption, alt does not');
  check(css(holder.querySelector('.image-caption')).fontSize==='12px'&&css(holder.querySelector('.image-caption')).color==='rgb(41, 41, 41)','caption typography');
  check(!holder.querySelector('img[src]')&&holder.querySelectorAll('img[data-asset]').length===2,'image resolution stays inert');
  check(holder.querySelector('img').style.margin==='0px'&&holder.querySelector('img').style.borderRadius==='0px','image margin and square corners');
  read('## **01 标题强调**\n\n## 2、另一节\n\n## `03` 代码标题');
  check([...holder.querySelectorAll('.chapter-number')].map(e=>e.textContent).join(',')==='01,02,03','formatted and punctuation prefixes');
  check(holder.querySelector('h2 strong').textContent==='标题强调','title inline emphasis retained');
  check(css(holder.querySelector('h2')).marginTop==='48px','first chapter retains reference spacing');
  read('正文 ![内联图](a "不单独生成图注") 结尾\n\n![甲](a "甲图")\n![乙](b "乙图")');
  check(holder.textContent.includes('正文')&&holder.textContent.includes('结尾')&&holder.querySelectorAll('img').length===3,'inline-image prose is not discarded');
  check(holder.querySelectorAll('.image-caption').length===2&&!holder.querySelector('[data-caption]'),'multiple captions and no temporary metadata');
  read('## <script>alert(1)</script>\n\n![图](a "<img src=x onerror=alert(1)>")');
  check(!holder.querySelector('script')&&holder.querySelectorAll('img').length===1&&holder.querySelector('.image-caption').textContent.startsWith('<img'),'caption and heading text remain escaped');
  const custom={...snapshot,id:'custom-blue',name:'我的蓝色',values:{accent:'#aa3344',gap:28,imageGap:30,imageRadius:12,align:'justify',indent:2}};
  holder.innerHTML=R.render(source,S.validate(custom));
  check(css(holder.querySelector('.chapter-number')).color==='rgb(170, 51, 68)','number follows customized title color');
  check(css(holder.querySelector('p')).marginTop==='0px'&&css(holder.querySelector('p')).marginBottom==='28px','custom paragraph gap does not double');
  check(css(holder.querySelector('.image-block')).marginTop==='30px'&&css(holder.querySelector('img')).marginTop==='0px','custom image gap belongs to wrapper');
  check(css(holder.querySelector('.image-paragraph')).textAlign==='center'&&css(holder.querySelector('.image-paragraph')).textIndent==='0px','image and caption stay centered after body customization');
  check(css(holder.querySelector('img')).borderRadius==='12px','custom image radius retained');
  let saved=null;const storage={readText:async()=>saved,writeText:async(k,v)=>saved=v};
  const store=new S.Store(storage);await store.load();await store.save(custom);await store.setDefault('blue-fresh');
  const reopened=new S.Store(storage);await reopened.load();
  check(reopened.defaultStyle().id==='blue-fresh'&&R.render(source,reopened.get('custom-blue'))===R.render(source,custom),'style persistence and frozen snapshot roundtrip');
  holder.innerHTML=R.render(source,JSON.parse(JSON.stringify(snapshot)),key=>'data:image/png;base64,aA==');
  R.prepareForClipboard(holder);
  check(holder.querySelector('.chapter-number').style.fontSize==='90px'&&holder.querySelector('.image-caption').style.fontSize==='12px'&&holder.querySelector('img').getAttribute('src').startsWith('data:'),'clipboard structure uses inline styles and resolved images');
  for(const id of Object.keys(R.themes)) {
    check(S.validate(S.builtin(id)).baseID===id,'valid snapshot '+id);
    check(R.render(source,S.builtin(id))===R.render(source,id),'ID and snapshot rendering '+id);
  }
  const fixtures=[source,'# 标题 **强调** `代码`\n\n> 引用\n\n- 列表\n\n```js\nconst x = 1;\n```\n\n| A | B |\n| - | - |\n| 1 | 2 |','![a](a)\n\n![b](b)\n\n![c](c)','## 01 原标题\n\n![a](a "old title")\n\n中文**强调，**后续'];
  for(const id of Object.keys(legacy?.WechatRenderer.themes || {}))for(const [i,text]of fixtures.entries()) {
    check(R.render(text,id)===legacy.WechatRenderer.render(text,id),'unchanged old theme '+id+' fixture '+i);
  }
  holder.remove();return {passed:checks.length,errors,checks};
};
