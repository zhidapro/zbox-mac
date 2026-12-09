window.__imageRegression = null;
window.__largeProgress = 'Loading sample';
(async()=>{
  let file;
  if(window.__largeFixture){const loader=document.createElement('script');loader.src='sample.js';await new Promise((resolve,reject)=>{loader.onload=resolve;loader.onerror=reject;document.head.appendChild(loader)});const bytes=Uint8Array.from(atob(window.__largeSample),c=>c.charCodeAt(0));window.__largeSample=null;file=new File([bytes],'large.jpg',{type:'image/jpeg'})}
  else{let c=document.createElement('canvas');c.width=7680;c.height=4320;let ctx=c.getContext('2d');ctx.fillStyle='#f00';ctx.fillRect(0,0,3840,4320);ctx.fillStyle='#00f';ctx.fillRect(3840,0,3840,4320);file=new File([await new Promise(r=>c.toBlob(r,'image/jpeg',.8))],'large.jpg',{type:'image/jpeg'});c.width=c.height=1}
  let results=[];
  const check=(ok,message)=>{if(!ok)throw Error(message)};
  const run=async(name,fn)=>{window.__largeProgress=name;let start=Date.now();try{await fn();results.push({name,ok:true,ms:Date.now()-start})}catch(e){results.push({name,ok:false,error:String(e.message||e)})}};
  const tool=name=>{document.querySelector(`[data-tool="${name}"]`).click();if(previewCancel)previewCancel()};
  const change=(selector,value)=>{let el=document.querySelector(selector);check(el,'missing '+selector);if(el.type==='checkbox')el.checked=value;else el.value=String(value);el.dispatchEvent(new Event('input',{bubbles:true}));el.dispatchEvent(new Event('change',{bubbles:true}));if(previewCancel)previewCancel()};
  await run('import original and remove settings',async()=>{check(!document.querySelector('#settings'),'extra settings button remains');await addFiles([file]);check(items.length===1,'image not imported: '+document.querySelector('.zbox-feedback').textContent);check(items[0].image.naturalWidth===7680&&items[0].image.naturalHeight===4320,'wrong original dimensions')});
  if(items.length)await run('full-size preview',async()=>{let end=Date.now()+45000;while(Date.now()<end&&!document.querySelector('#meta').textContent.includes('7680 × 4320'))await new Promise(r=>setTimeout(r,100));check(document.querySelector('#meta').textContent.includes('7680 × 4320'),'preview failed: '+document.querySelector('.zbox-feedback').textContent);check(document.querySelector('#preview').width>0,'empty preview')});
  const execute=async(name,setup,verify)=>{tool(name);if(setup)setup();let r=await runImageWorker(name,[items[0]],preparedOptions());await verify(r);};
  const dims=(w,h)=>async r=>{check(r[0].width===w&&r[0].height===h,'wrong dimensions '+r[0].width+'x'+r[0].height);check(r[0].blob.size>0,'empty output');let u=URL.createObjectURL(r[0].blob),img=new Image();try{img.src=u;await img.decode();check(img.width===w&&img.height===h,'output cannot decode at full size')}finally{URL.revokeObjectURL(u)}};
  if(items.length){
   await run('compress original at full size',()=>execute('compress',null,dims(7680,4320)));
   await run('export original through bridge',async()=>{let saved=[],chunks=new Map(),id=0;const real=window.toolbox;window.toolbox={...real,files:{chooseExportDirectory:async()=>true,finishExport:async()=>true,writeExport:async(name,key)=>{saved.push({name,blob:new Blob(chunks.get(key),{type:'image/jpeg'})});chunks.delete(key);return name}},transfer:{begin:async()=>{let key=String(++id);chunks.set(key,[]);return key},append:async({id,data})=>chunks.get(id).push(Uint8Array.from(atob(data),c=>c.charCodeAt(0))),discard:async id=>chunks.delete(id)}};try{tool('compress');await exportAll();check(saved.length===1,'export failed: '+document.querySelector('.zbox-feedback').textContent);await dims(7680,4320)([{width:7680,height:4320,blob:saved[0].blob}])}finally{window.toolbox=real}});
   await run('crop original',()=>execute('crop',null,dims(4320,4320)));
   await run('watermark original at full size',()=>execute('watermark',null,dims(7680,4320)));
   await run('rotate original at full size',()=>execute('flip',()=>change('#rotation',90),dims(4320,7680)));
   await run('stitch original',()=>execute('stitch',null,dims(7680,4320)));
   await run('resize original',()=>execute('resize',()=>{change('#width',1920)},dims(1920,1080)));
   await run('convert original to PNG',()=>execute('convert',()=>change('#format','png'),dims(7680,4320)));
   await run('convert original to WebP',()=>execute('convert',()=>change('#format','webp'),dims(7680,4320)));
   await run('grid original',()=>execute('grid',null,async r=>{check(r.length===9,'grid count');for(const x of r)check(x.blob.size>0,'empty grid piece')}));
   await run('collage original',()=>execute('collage',null,dims(600,600)));
   await run('large 15-degree rotation fits limits',async()=>{tool('flip');change('#rotation',15);let r=(await runImageWorker('flip',[items[0]],preparedOptions()))[0];check(r.width*r.height<=ImageEngine.maxPixels,'rotation exceeds limits');check(r.width>0&&r.height>0&&r.blob.size>0,'empty rotation')});
   await run('two 8K inputs in collage',async()=>{await addFiles([file]);check(items.length===2,'second image not imported');tool('collage');let r=await runImageWorker('collage',items,preparedOptions());await dims(1200,600)(r)});
   await run('two 8K inputs stitch with automatic downscale',async()=>{tool('stitch');let r=(await runImageWorker('stitch',items,preparedOptions()))[0];check(r.width*r.height<=ImageEngine.maxPixels,'stitch exceeds limits');check(r.width<7680&&r.height<8640&&r.blob.size>0,'stitch did not reduce oversized output');let u=URL.createObjectURL(r.blob),image=new Image();try{image.src=u;await image.decode();check(image.width===r.width&&image.height===r.height,'large stitch output invalid')}finally{URL.revokeObjectURL(u)}});
  }
  window.__imageRegression=JSON.stringify(results);
})().catch(error=>{window.__imageRegression=JSON.stringify([{name:'fatal',ok:false,error:String(error.stack||error)}])});
