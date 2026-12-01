(() => {
  'use strict';
  const $ = id => document.getElementById(id), enc = new TextEncoder(), dec = new TextDecoder();
  const CHUNK = 24 * 1024, IMAGE_LIMIT = 10 * 1024 * 1024;
  const IMAGE_EXTENSIONS = {'image/png':'png','image/jpeg':'jpg','image/gif':'gif','image/webp':'webp'};
  let english = false, folder = null, revision = 0, savedRevision = -1, timer = null, writing = Promise.resolve(), selected = null, pendingIntent = null, locationError = null, listRequest = 0, copyState = 'idle', copyTimer = null, previewMode = false, page = 1, pageCount = 1;
  const detail = $('detail');
  let styleUI, editorPosition;
  let doc = fresh();
  function uuid() { return crypto.randomUUID ? crypto.randomUUID() : ([1e7]+-1e3+-4e3+-8e3+-1e11).replace(/[018]/g,c => (c ^ crypto.getRandomValues(new Uint8Array(1))[0] & 15 >> c / 4).toString(16)); }
  function fresh() { return {id: uuid(), title:'', titleIsManual:false, originals:[], htmlOriginal:'', textOriginal:'', rawOriginal:null, rawName:'', assets:{}, mappings:{}, publishedSignature:'',styleSnapshot:styleUI?.store.defaultStyle()||WechatStyles.builtin(WechatStyles.defaultID)}; }
  const phrases = new Map();
  const t = (zh,en) => {phrases.set(zh,en);return english ? en : zh;};
  function status(message,error=false) { $('status').textContent = message; $('status').classList.toggle('error',error); }
  function errorText(error) { const code = error?.code || error?.message || ''; return ({archive_revision_changed:t('文章已在其他窗口更新。请先复制当前修改，关闭编辑窗口后从资料库重新打开文章。','Another window updated this article. Copy your edits, close this window, then reopen the article from the library.'),directory_not_selected:t('请先选择保存目录。','Choose a save folder first.'),directory_unavailable:t('保存目录不可用，请重新选择。','Save folder is unavailable.'),archive_missing:t('已选资料库不存在，请找回原目录后重试；没有新建空资料库。','The article library is missing. Restore its original folder and retry.'),directory_authorization_expired:t('目录授权已失效，请重新选择。','Folder access expired.'),destination_exists:t('新目录已有资料库，未覆盖原有内容。','The destination already contains an archive.'),nested_destination:t('新目录不能位于原资料库内。','The destination cannot be inside the archive.'),migration_verification_failed:t('迁移校验失败，原目录保持不变。','Migration verification failed; the old archive was kept.'),transfer_failed:t('内容超过传输限制，请减少图片或文件大小。','Content exceeds transfer limits.'),image_download_failed:t('下载失败，请重试或替换图片。','Download failed. Retry or replace the image.'),style_invalid:t('文章样式数据不受支持或已损坏，当前文章未被替换。','The article style is unsupported or damaged. The current article was kept.'),cancelled:t('已取消。','Cancelled.')})[code] || t('操作失败，请检查目录权限和磁盘空间后重试。','Operation failed. Check folder access and disk space, then retry.'); }
  function currentTitle() { return (doc.title || WechatRenderer.inferTitle($('input').value) || t('未命名文章','Untitled article')).slice(0,200); }
  function updateCopyButton() { $('copy').textContent=copyState==='busy'?t('进行中','Working…'):copyState==='copied'?t('已复制到剪切板','Copied to clipboard'):t('复制到公众号','Copy for WeChat'); }
  function setCopyState(value) { clearTimeout(copyTimer);copyState=value;updateCopyButton();if(value==='copied')copyTimer=setTimeout(()=>{copyState='idle';updateCopyButton()},2000); }
  function syncDirty(force=false) {toolbox.lifecycle.setDirty(force||!!styleUI?.dirty||(revision!==savedRevision&&(revision>0||!!$('input').value.trim())));}
  function setDirty() { revision++; syncDirty(true); $('saveState').textContent=t('未保存','Unsaved'); clearTimeout(timer); if(folder) timer=setTimeout(() => queue(() => persist(true)).catch(()=>{}),1500); }
  function queue(job) { const next=writing.catch(()=>{}).then(job); writing=next.catch(()=>{}); return next; }
  function sourceURL(key) { const id=doc.mappings[key] || (key.startsWith('zbox-image://') ? key.slice(13) : null); return id && doc.assets[id]?.url || null; }
  const syncedScroll = new WeakMap();
  let scrollSyncEnabled = true, scrollSyncChanged = false;
  function updateScrollSyncUI() {const button=$('toggleScrollSync');button.title=scrollSyncEnabled?t('关闭左右联动','Disable scroll sync'):t('开启左右联动','Enable scroll sync');button.setAttribute('aria-label',t('左右联动','Scroll sync'));button.setAttribute('aria-pressed',String(scrollSyncEnabled));}
  $('toggleScrollSync').onclick=()=>{scrollSyncChanged=true;scrollSyncEnabled=!scrollSyncEnabled;updateScrollSyncUI();if(scrollSyncEnabled)alignScroll(scrollProgress(leftScroller()));toolbox.storage.writeText('preferences/scroll-sync.txt',String(scrollSyncEnabled)).catch(()=>status(t('无法保存左右联动设置。','Could not save the scroll sync preference.'),true));};
  toolbox.storage.readText('preferences/scroll-sync.txt').then(value=>{if(!scrollSyncChanged){scrollSyncEnabled=value!=='false';updateScrollSyncUI();if(scrollSyncEnabled)alignScroll(scrollProgress(leftScroller()));}}).catch(()=>status(t('无法读取左右联动设置。','Could not read the scroll sync preference.'),true));
  const leftScroller = () => $(previewMode?'markdownPreview':'input');
  function scrollProgress(element) { const range=element.scrollHeight-element.clientHeight;return range>0?Math.max(0,Math.min(1,element.scrollTop/range)):0; }
  function setScrollProgress(element,progress) {
    const top=progress*Math.max(0,element.scrollHeight-element.clientHeight);
    if(Math.abs(element.scrollTop-top)<.5)return;
    element.scrollTop=top;
    // Scroll events arrive asynchronously; ignore only the position we applied.
    syncedScroll.set(element,element.scrollTop);
  }
  function alignScroll(progress) { if($('editorView').hidden)return;setScrollProgress(leftScroller(),progress);if(scrollSyncEnabled)setScrollProgress($('preview'),progress); }
  for(const id of ['input','markdownPreview','preview'])$(id).addEventListener('scroll',()=>{
    const source=$(id),expected=syncedScroll.get(source);
    syncedScroll.delete(source);
    if(expected!==undefined&&Math.abs(source.scrollTop-expected)<1)return;
    if(!scrollSyncEnabled||$('editorView').hidden||source.hidden||source.scrollHeight<=source.clientHeight)return;
    setScrollProgress(source===$('preview')?leftScroller():$('preview'),scrollProgress(source));
  },{passive:true});
  let previewTimer = 0;
  function schedulePreview() {
    clearTimeout(previewTimer);
    previewTimer = setTimeout(render, 55);
  }
  function render() { clearTimeout(previewTimer); const progress=scrollProgress(leftScroller()),rightProgress=scrollProgress($('preview'));$('preview').innerHTML=WechatRenderer.render($('input').value,doc.styleSnapshot,sourceURL);if(previewMode)$('markdownPreview').innerHTML=WechatRenderer.renderMarkdown($('input').value,sourceURL);alignScroll(progress);if(!scrollSyncEnabled&&!$('editorView').hidden)setScrollProgress($('preview'),rightProgress);$('count').textContent=$('input').value.length+' '+t('字符','characters'); }
  function updatePreviewUI() { const button=$('togglePreview'),label=previewMode?t('原稿','Source'):t('预览','Preview');button.title=label;button.setAttribute('aria-label',label);button.setAttribute('aria-pressed',String(previewMode));$('previewIcon').toggleAttribute('hidden',previewMode);$('sourceIcon').toggleAttribute('hidden',!previewMode);$('inputTitle').textContent=previewMode?t('Markdown 预览','Markdown preview'):t('Markdown 编辑','Markdown editor');$('markdownPreview').setAttribute('aria-label',t('Markdown 预览','Markdown preview')); }
  function setPreviewMode(value,focus=false) {const progress=scrollProgress(leftScroller());previewMode=value;$('input').hidden=value;$('markdownPreview').hidden=!value;updatePreviewUI();if(value)$('markdownPreview').innerHTML=WechatRenderer.renderMarkdown($('input').value,sourceURL);else if(focus)$('input').focus({preventScroll:true});alignScroll(progress);}
  for(const id of ['markdownPreview','preview'])$(id).addEventListener('load',()=>alignScroll(scrollProgress(leftScroller())),true);
  addEventListener('resize',()=>alignScroll(scrollProgress(leftScroller())));
  $('togglePreview').onclick=()=>setPreviewMode(!previewMode,true);
  function context(value) { english=value.language==='en';for(const id of ['status','saveState',...(imageDialogOpen?['dialogTitle','dialogMessage','dialogSafe']:[])]){const node=$(id),pair=[...phrases].find(([zh,en])=>node.textContent===zh||node.textContent===en);if(pair)node.textContent=english?pair[1]:pair[0];}document.documentElement.lang=english?'en':'zh-CN';document.documentElement.dataset.theme=value.theme==='dark'?'dark':'light';document.documentElement.dataset.skin=['clear-sky','warm-workbench','rose-white','lavender','minimal'].includes(value.skin)?value.skin:'classic'; if(value.icon)$('icon').src=value.icon;document.querySelectorAll('[data-zh]').forEach(n=>n.textContent=english?n.dataset.en:n.dataset.zh);$('search').placeholder=t('搜索文章标题','Search titles');$('search').setAttribute('aria-label',t('搜索文章标题','Search titles'));$('pageSize').setAttribute('aria-label',t('每页记录数','Items per page'));document.querySelector('.pagination').setAttribute('aria-label',t('文章分页','Article pages'));for(const [id,zh,en] of [['insertImage','插入图片','Insert image'],['clear','清空','Clear']]){$(id).title=t(zh,en);$(id).setAttribute('aria-label',t(zh,en))}updateCopyButton();updatePreviewUI();updateScrollSyncUI();refreshThemes();styleUI?.localize();render();updateFolder();if(!$('libraryView').hidden){if(selected)showDetail(selected);else emptyDetail();refreshList()} }
  toolbox.getContext().then(context);toolbox.onContextChanged(context);
  function refreshThemes() {
    $('theme').replaceChildren();
    for(const [label,items] of [[t('内置样式','Built-in styles'),WechatStyles.builtins()],[t('我的样式','My styles'),styleUI?.store.data.styles||[]]]) {
      const group=document.createElement('optgroup');group.label=label;
      for(const item of items){const option=document.createElement('option');option.value=item.id;option.textContent=STYLES[item.id]?WechatStyles.name(item.id,english):item.name;group.append(option);}
      if(items.length)$('theme').append(group);
    }
    const current=styleUI?.store.get(doc.styleSnapshot.id)||(!styleUI&&STYLES[doc.styleSnapshot.id]?WechatStyles.builtin(doc.styleSnapshot.id):null);
    const comparable=STYLES[doc.styleSnapshot.id]?{...doc.styleSnapshot,name:current?.name}:doc.styleSnapshot;
    if(current&&JSON.stringify(current)===JSON.stringify(comparable))$('theme').value=current.id;
    else {const option=document.createElement('option');option.value='article-snapshot';option.textContent=(STYLES[doc.styleSnapshot.id]?WechatStyles.name(doc.styleSnapshot.id,english):doc.styleSnapshot.name)+t(' · 随文样式',' · Article snapshot');$('theme').append(option);$('theme').value=option.value;}
  }
  styleUI=WechatStyleUI.create({t,english:()=>english,article:()=>({text:$('input').value,snapshot:doc.styleSnapshot}),sourceURL,notice:status,onDirty:()=>syncDirty(),onLibraryChange:refreshThemes,
    onOpen:()=>{editorPosition={progress:scrollProgress(leftScroller()),start:$('input').selectionStart,end:$('input').selectionEnd};$('editorView').hidden=true;$('libraryView').hidden=true;document.querySelector('.toolbar').hidden=true;},
    onClose:()=>{$('editorView').hidden=false;document.querySelector('.toolbar').hidden=false;render();if(editorPosition){$('input').setSelectionRange(editorPosition.start,editorPosition.end);alignScroll(editorPosition.progress);}},
    onApply:snapshot=>{doc.styleSnapshot=WechatStyles.copy(snapshot);refreshThemes();setDirty();render();}
  });
  styleUI.ready.then(loaded=>{if(loaded&&revision===0&&!$('input').value){doc.styleSnapshot=styleUI.store.defaultStyle();refreshThemes();render();}});
  $('adjustStyle').onclick=()=>styleUI.open(doc.styleSnapshot);
  $('manageStyles').onclick=()=>styleUI.manage();
  refreshThemes();
  function positionDialog() {if($('dialogLayer').hidden)return;const dialog=$('dialogLayer').querySelector('.dialog'),height=dialog.getBoundingClientRect().height;dialog.style.top=Math.max(16,Math.min(innerHeight/3-height/2,innerHeight-height-16))+'px';}
  addEventListener('resize',positionDialog);
  let imageDialogRequest=0, imageDialogURLs=[], imageDialogOpen=false;
  function clearDialogImages() {imageDialogOpen=false;imageDialogRequest++;imageDialogURLs.forEach(url=>URL.revokeObjectURL(url));imageDialogURLs=[];$('dialogImages').replaceChildren();$('dialogImages').hidden=true;}
  function closeDialog() {$('dialogLayer').hidden=true;clearDialogImages();}
  function dialog(title,message,danger,safe,handler,inputValue=null,onSafe=null,validate=null,primaryAction=false) { clearDialogImages(); $('dialogDanger').classList.toggle('primary',primaryAction);$('dialogSafe').classList.toggle('primary',!primaryAction); $('dialogTitle').textContent=title;$('dialogMessage').textContent=message;$('dialogMessage').hidden=!message;$('dialogDanger').textContent=danger||'';$('dialogDanger').hidden=!danger;$('dialogSafe').textContent=safe;$('dialogInput').hidden=inputValue===null;$('dialogInput').value=inputValue||'';$('dialogLayer').hidden=false;positionDialog();(inputValue===null?$('dialogSafe'):$('dialogInput')).focus();$('dialogSafe').onclick=()=>{closeDialog();if(onSafe)onSafe()};$('dialogDanger').onclick=()=>{const value=$('dialogInput').value;if(validate&&!validate(value)){$('dialogMessage').hidden=false;$('dialogMessage').textContent=t('请输入文章名称。','Enter an article name.');$('dialogInput').focus();return}closeDialog();if(handler)handler(value)}; }
  function requestTitle() { return new Promise(resolve=>dialog(t('填写文章名称','Name the article'),t('文章没有标题，请输入名称用于文章管理。','This article has no title. Enter a name for your library.'),t('保存','Save'),t('返回','Back'),value=>resolve(value.trim()),doc.rawName.replace(/\.(md|markdown)$/i,''),()=>resolve(null),value=>!!value.trim(),true)); }
  document.addEventListener('keydown',e=>{if(!$('dialogLayer').hidden&&(e.key==='Escape'||e.key==='Enter')){e.preventDefault();$('dialogSafe').click()}});
  async function upload(bytes) { const data=bytes instanceof Uint8Array?bytes:new Uint8Array(bytes), id=await toolbox.transfer.begin(data.length); try { for(let offset=0;offset<data.length;offset+=CHUNK){const piece=data.subarray(offset,Math.min(offset+CHUNK,data.length));let raw='';for(const v of piece)raw+=String.fromCharCode(v);await toolbox.transfer.append({id,offset,data:btoa(raw)});}return id; } catch(e){await toolbox.transfer.discard(id).catch(()=>{});throw e;} }
  async function downloadTransfer(info) { let offset=0,parts=[];try { while(offset<info.size){const part=await toolbox.transfer.chunk({id:info.id,offset});if(part.next<=offset||part.next>info.size)throw Error('invalid_chunk');const raw=atob(part.data), bytes=new Uint8Array(raw.length);for(let i=0;i<raw.length;i++)bytes[i]=raw.charCodeAt(i);parts.push(bytes);offset=part.next;}return new Uint8Array(await new Blob(parts).arrayBuffer()); } finally {await toolbox.transfer.discard(info.id).catch(()=>{});} }
  async function readFile(path, id=doc.id, rev=null) { return downloadTransfer(await toolbox.archive.read({id,path,...(rev?{revision:rev}:{})})); }
  function bytesDataURL(bytes,mime) { return new Promise((resolve,reject)=>{let r=new FileReader();r.onload=()=>resolve(r.result);r.onerror=()=>reject(r.error);r.readAsDataURL(new Blob([bytes],{type:mime}));}); }
  function assetExt(mime) { return Object.hasOwn(IMAGE_EXTENSIONS,mime)?IMAGE_EXTENSIONS[mime]:'bin'; }
  function addAsset(bytes,mime,name,article=doc) { if(assetExt(mime)==='bin'||bytes.length>IMAGE_LIMIT)throw Error('invalid_image');let id=uuid(), blob=new Blob([bytes],{type:mime});article.assets[id]={bytes,mime,name:name||'image',url:URL.createObjectURL(blob)};return id; }
  function releaseAssets(article=doc) { Object.values(article.assets).forEach(a=>URL.revokeObjectURL(a.url)); }
  function insertText(text) { const input=$('input'),start=input.selectionStart,end=input.selectionEnd;input.setRangeText(text,start,end,'end');input.dispatchEvent(new Event('input'));input.focus(); }
  async function addImages(files) { if($('input').readOnly)return;if(files.length&&previewMode)setPreviewMode(false,true);for(const file of files){try{const id=addAsset(new Uint8Array(await file.arrayBuffer()),file.type,file.name);insertText(`\n![${file.name.replace(/[\[\]]/g,'')||'图片'}](zbox-image://${id})\n`);}catch{status(t('仅支持 10 MiB 以内的 PNG、JPEG、GIF 或 WebP。','Use PNG, JPEG, GIF or WebP images up to 10 MiB.'),true);}}render(); }
  $('insertImage').onclick=()=>$('imageFile').click();$('imageFile').onchange=async e=>{await addImages([...e.target.files]);e.target.value='';};
  $('input').ondragover=e=>e.preventDefault();$('input').ondrop=e=>{e.preventDefault();addImages([...e.dataTransfer.files].filter(f=>f.type.startsWith('image/')))};
  $('input').onpaste=event=>{
    const data=event.clipboardData;
    // Let the textarea paste plain text natively, preserving the source and undo history.
    // HTML and image alternatives must not rewrite or append to a text selection.
    if(!data||$('input').readOnly||[...data.types].includes('text/plain'))return;
    const files=[...data.files].filter(f=>f.type.startsWith('image/')),html=data.getData('text/html'),text=data.getData('text/plain');if(!html){if(files.length){event.preventDefault();addImages(files).catch(e=>status(errorText(e),true))}return}event.preventDefault();(async()=>{const parsed=new DOMParser().parseFromString(html,'text/html'),remaining=[...files];for(const img of parsed.querySelectorAll('img')){const src=img.getAttribute('src')||'';if(src.startsWith('data:image/')){try{const match=src.match(/^data:(image\/(?:png|jpeg|gif|webp));base64,([a-z0-9+/=\s]+)$/i);if(!match)throw Error('invalid_image');const raw=atob(match[2].replace(/\s/g,'')),bytes=new Uint8Array(raw.length);for(let i=0;i<raw.length;i++)bytes[i]=raw.charCodeAt(i);for(let i=0;i<remaining.length;i++){const file=remaining[i];if(file.size!==bytes.length||file.type!==match[1].toLowerCase())continue;const candidate=new Uint8Array(await file.arrayBuffer());if(candidate.every((value,index)=>value===bytes[index])){remaining.splice(i,1);break}}const id=addAsset(bytes,match[1].toLowerCase(),'image');img.setAttribute('src','zbox-image://'+id)}catch{img.removeAttribute('src')}}else if(!/^https?:\/\//i.test(src)&&remaining.length){const file=remaining.shift();try{const id=addAsset(new Uint8Array(await file.arrayBuffer()),file.type,file.name);img.setAttribute('src','zbox-image://'+id)}catch{img.removeAttribute('src')}}}const markdown=new TurndownService({headingStyle:'atx',codeBlockStyle:'fenced'}).turndown(parsed.body.innerHTML);const first=!doc.originals.length;insertText(markdown);if(remaining.length)await addImages(remaining);if(first){doc.originals.push($('input').value);doc.htmlOriginal=html;doc.textOriginal=text}render()})().catch(e=>status(errorText(e),true));};
  $('newArticle').onclick=async()=>{try{await styleUI.ready;if(!await protectCurrent())return;releaseAssets();doc=fresh();selected=null;setPreviewMode(false);$('input').value='';refreshThemes();revision++;savedRevision=revision;syncDirty();$('saveState').textContent='';showProblems([]);render();status(t('已新建文章。','New article created.'))}catch(e){status(errorText(e),true)}};
  $('importButton').onclick=()=>$('importFile').click();$('importFile').onchange=async e=>{const file=e.target.files[0];if(!file)return;try{await styleUI.ready;if(!await protectCurrent())return;const bytes=new Uint8Array(await file.arrayBuffer());if(bytes.length>20*1024*1024)throw Error('too_large');releaseAssets();doc=fresh();setPreviewMode(false);doc.rawOriginal=bytes;doc.rawName=file.name;const text=dec.decode(bytes);doc.originals.push(text);$('input').value=text;refreshThemes();setDirty();render();}catch(err){status(errorText(err),true)}finally{e.target.value=''}};
  $('importFolderButton').onclick=()=>$('importFolder').click();
  $('importFolder').onchange=async event=>{
    const files=[...event.target.files];
    let imported;
    try {
      await styleUI.ready;
      const markdown=files.filter(file=>/\.(md|markdown)$/i.test(file.name));
      if(markdown.length!==1){status(t('请选择只包含一篇 Markdown 文章的文件夹。','Choose a folder containing exactly one Markdown article.'),true);return;}
      const original=markdown[0];
      if(!original.webkitRelativePath.includes('/')){
        status(t('请选择包含原稿和图片的文章文件夹。','Select the article folder containing the Markdown file and images.'),true);
        return;
      }
      if(original.size>20*1024*1024)throw Error('too_large');
      const bytes=new Uint8Array(await original.arrayBuffer()),text=dec.decode(bytes);
      imported=fresh();
      imported.rawOriginal=bytes;
      imported.rawName=original.name;
      imported.originals.push(text);

      const base=original.webkitRelativePath.split('/').slice(0,-1);
      const byPath=new Map(),byNormalizedPath=new Map(),imageIDs=new Map();
      const normalizedPath=path=>path.toLowerCase().normalize();
      for(const file of files){
        const path=file.webkitRelativePath,key=normalizedPath(path);
        byPath.set(path,file);
        byNormalizedPath.set(key,byNormalizedPath.has(key)?null:file);
      }
      const sources=references(text,imported.styleSnapshot);
      for(const source of sources){
        if(/^[a-z][a-z0-9+.-]*:/i.test(source)||source.startsWith('/'))continue;
        // Strip URL metadata before decoding so %23 and %3F can still be part of a filename.
        let path=source.split(/[?#]/,1)[0];
        try{path=decodeURIComponent(path)}catch{}
        if(!path||path.startsWith('/'))continue;
        const parts=[...base];
        for(const segment of path.split('/')){
          if(!segment||segment==='.')continue;
          if(segment==='..'){
            if(parts.length<=1){parts.length=0;break;}
            parts.pop();
          }else parts.push(segment);
        }
        if(!parts.length)continue;
        path=parts.join('/');
        const file=byPath.get(path)||byNormalizedPath.get(normalizedPath(path));
        if(!file||file.size>IMAGE_LIMIT)continue;
        let mime=file.type;
        if(!mime||mime==='application/octet-stream'){
          const extension=file.name.split('.').pop().toLowerCase();
          mime=Object.keys(IMAGE_EXTENSIONS).find(type=>IMAGE_EXTENSIONS[type]===(extension==='jpeg'?'jpg':extension));
        }
        if(assetExt(mime)==='bin')continue;
        try{
          if(!imageIDs.has(file))imageIDs.set(file,addAsset(new Uint8Array(await file.arrayBuffer()),mime,file.name,imported));
          imported.mappings[source]=imageIDs.get(file);
        }catch{}
      }
      if(!await protectCurrent())return;
      releaseAssets();
      doc=imported;
      setPreviewMode(false);
      $('input').value=text;
      refreshThemes();
      setDirty();
      render();
      const missing=sources.filter(source=>!sourceURL(source)&&!/^https?:\/\//i.test(source));
      pendingIntent=null;
      showProblems(missing);
      if(missing.length)status(t('已导入文章，部分本地图片无法读取。可在下方替换。','Article imported. Some local images could not be read. Replace them below.'),true);
      else status(t('已导入文章及可读取的本地图片。','Article and available local images imported.'));
    }catch(error){status(errorText(error),true)}
    finally{
      if(imported&&imported!==doc)releaseAssets(imported);
      event.target.value='';
    }
  };
  $('input').addEventListener('input',event=>{
    setDirty();
    if (event.isComposing) clearTimeout(previewTimer); else schedulePreview();
  });
  $('input').addEventListener('compositionend',schedulePreview);$('theme').onchange=()=>{const snapshot=styleUI.store.get($('theme').value);if(!snapshot)return;doc.styleSnapshot=snapshot;render();setDirty()};
  $('clear').onclick=()=>dialog(t('清空当前内容？','Clear current content?'),t('已有保存版本不会删除。','Saved versions will be kept.'),t('清空','Clear'),t('保留内容','Keep content'),()=>{$('input').value='';render();setDirty()});
  function updateFolder() {$('folderPath').textContent=folder||t('尚未选择目录','No folder selected');}
  async function protectCurrent() {clearTimeout(timer);await writing;if(revision===savedRevision||!$('input').value.trim())return true;if(folder){await queue(()=>persist(true));return true}return new Promise(resolve=>dialog(t('放弃当前未保存内容？','Discard unsaved content?'),t('当前内容尚未保存在目录中。','The current content has not been saved.'),t('放弃','Discard'),t('保留','Keep'),()=>resolve(true),null,()=>resolve(false)));}
  async function choose(migrate) {const result=await toolbox.archive.choose(migrate);folder=result;invalidateArticleList();updateFolder();return result;}
  $('choose').onclick=async()=>{try{$('input').readOnly=true;await locationReady;if(folder&&!await protectCurrent())return;clearTimeout(timer);await writing;await choose(true);locationError=null;selected=null;emptyDetail();if(revision!==savedRevision&&$('input').value.trim())await queue(()=>persist(true));await refreshList()}catch(e){if(e.code!=='cancelled')status(errorText(e),true)}finally{$('input').readOnly=false}};
  $('reveal').onclick=()=>toolbox.archive.reveal().catch(e=>status(errorText(e),true));
  function snapshot(missing=[]) {if(!doc.originals.length)doc.originals.push($('input').value);return {id:doc.id,title:currentTitle(),titleIsManual:doc.titleIsManual,originals:[...doc.originals],htmlOriginal:doc.htmlOriginal,textOriginal:doc.textOriginal,rawOriginal:doc.rawOriginal,rawName:doc.rawName,assets:{...doc.assets},mappings:{...doc.mappings},text:$('input').value,theme:doc.styleSnapshot.baseID,styleSnapshot:WechatStyles.copy(doc.styleSnapshot),rev:revision,publishedSignature:doc.publishedSignature,missing};}
  function signature(s) {return JSON.stringify(['renderer-7',s.text,s.theme,s.styleSnapshot,s.originals,s.htmlOriginal,s.textOriginal,s.rawName,s.missing,Object.keys(s.assets).sort(),Object.entries(s.mappings).sort(),s.title,s.titleIsManual]);}
  async function formatted(snap, portable) { const html=WechatRenderer.render(snap.text,snap.styleSnapshot,key=>{const id=snap.mappings[key]||(key.startsWith('zbox-image://')?key.slice(13):null);return id&&snap.assets[id]?`images/${id}.${assetExt(snap.assets[id].mime)}`:null});const dom=new DOMParser().parseFromString(html,'text/html');for(const img of dom.querySelectorAll('img[data-asset]')){let key=img.dataset.asset,id=snap.mappings[key]||(key.startsWith('zbox-image://')?key.slice(13):null),asset=snap.assets[id];if(asset)img.setAttribute('src',portable?`../images/${id}.${assetExt(asset.mime)}`:await bytesDataURL(asset.bytes,asset.mime));else if(/^https?:\/\//i.test(key))img.setAttribute('src',key);else img.removeAttribute('src');img.removeAttribute('data-asset');}for(const grid of dom.querySelectorAll('.image-grid')){if(snap.styleSnapshot.base['.wf-heading-wrap'])continue;const custom=snap.styleSnapshot.values, radius=custom.imageRadius??4, gap=custom.imageGap??20, border=custom.imageBorder===undefined?'none':custom.imageBorder?`1px solid ${WechatStyles.tint(WechatStyles.controls(snap.styleSnapshot).accent,.7)}`:'none';const columns=Number(grid.dataset.columns)||2,images=[...grid.querySelectorAll('img')],table=dom.createElement('table');table.setAttribute('style',`width:100% !important;border-collapse:collapse !important;margin:${gap}px auto !important;table-layout:fixed !important;border:none !important;background:transparent !important`);for(let offset=0;offset<images.length;offset+=columns){const row=dom.createElement('tr');for(let column=0;column<columns;column++){const cell=dom.createElement('td');cell.setAttribute('style',`padding:4px !important;vertical-align:top !important;width:${100/columns}% !important;border:none !important;background:transparent !important`);const img=images[offset+column];if(img){const wrapper=dom.createElement('div'),inner=dom.createElement('div');wrapper.setAttribute('style',`width:100% !important;height:360px !important;text-align:center !important;background-color:#f5f5f5 !important;border-radius:${radius}px !important;padding:10px !important;box-sizing:border-box !important;overflow:hidden !important;display:table !important`);inner.setAttribute('style','display:table-cell !important;vertical-align:middle !important;text-align:center !important');img.setAttribute('style',`max-width:calc(100% - 20px) !important;max-height:340px !important;width:auto !important;height:auto !important;display:inline-block !important;margin:0 auto !important;border-radius:${radius}px !important;border:${border} !important;object-fit:contain !important`);inner.append(img);wrapper.append(inner);cell.append(wrapper)}row.append(cell)}table.append(row)}grid.replaceWith(table)}
    const styledImages = !!snap.styleSnapshot.base['.wf-heading-wrap'];
    if (portable) WechatRenderer.prepareForExport(dom, styledImages);
    else WechatRenderer.prepareForClipboard(dom, styledImages);
    return dom.body.innerHTML;
  }
  function originalFiles(snap) {
    const originals = Object.create(null);
    snap.originals.forEach((text, i) => { originals[`original/${String(i + 1).padStart(3, '0')}.md`] = text; });
    if (snap.htmlOriginal) {
      originals['original/clipboard-html.txt'] = snap.htmlOriginal;
      originals['original/clipboard-plain.txt'] = snap.textOriginal;
    }
    if (snap.rawOriginal) originals['original/source.md'] = snap.rawOriginal;
    for (const [id, asset] of Object.entries(snap.assets)) originals[`images/${id}.${assetExt(asset.mime)}`] = asset.bytes;
    return originals;
  }
  async function commitFiles(snap, draft, files, metadata) {
    const reusable = {...originalFiles(snap), 'article.json':metadata}, refs = {}, retained = [], ids = [];
    const base = snap.id === doc.id && typeof toolbox.archive.saveReusing === 'function' ? doc.savedFiles : null;
    async function send(path, value) {
      const id = await upload(typeof value === 'string' ? enc.encode(value) : value);
      ids.push(id); refs[path] = id;
    }
    try {
      for (const [path, data] of Object.entries(files)) await send(path, data);
      for (const [path, value] of Object.entries(reusable)) {
        // Imported bytes are immutable. Replacing an asset creates a new ID and byte buffer.
        if (base && base.reusable[path] === value) retained.push(path);
        else await send(path, value);
      }
      const request = {id:snap.id, title:snap.title, files:refs, draft};
      let result;
      if (base) {
        const save = paths => toolbox.archive.saveReusing({...request, baseRevision:base.revision, retained:paths});
        try { result = await save(retained); }
        catch (error) {
          if (error.code !== 'archive_resource_missing') throw error;
          // Repair an incomplete current snapshot with the bytes still available in this editor.
          for (const path of retained) await send(path, reusable[path]);
          result = await save([]);
        }
      } else result = await toolbox.archive.save(request);
      invalidateArticleList();
      if (!$('libraryView').hidden) refreshList();
      if (snap.id === doc.id && result?.revision) doc.savedFiles = {revision:result.revision, reusable};
      return result;
    } catch (error) {
      for (const id of ids) await toolbox.transfer.discard(id).catch(()=>{});
      throw error;
    }
  }
  async function persist(draft, snap=snapshot(draft?references().filter(source=>!sourceURL(source)):[])) {
    if (!folder || !snap.text.trim()) return;
    try {
      const sig = draft ? null : signature(snap);
      if (!draft && sig === snap.publishedSignature) {
        const html=await formatted(snap,false), div=document.createElement('div');
        div.innerHTML=WechatRenderer.render(snap.text,snap.styleSnapshot);
        if (snap.id===doc.id && revision===snap.rev) { savedRevision=revision;syncDirty();$('saveState').textContent=t('已保存','Saved'); }
        return {files:{'versions/clipboard.html':enc.encode(html),'versions/clipboard.txt':enc.encode(div.textContent||'')},snap};
      }
      const meta={format:2,styleSnapshot:snap.styleSnapshot,title:snap.title,titleIsManual:snap.titleIsManual,theme:snap.theme,publishedSignature:draft?snap.publishedSignature:sig,missing:snap.missing,originals:snap.originals,htmlOriginal:snap.htmlOriginal,textOriginal:snap.textOriginal,rawName:snap.rawName,assets:Object.entries(snap.assets).map(([id,a])=>({id,mime:a.mime,name:a.name})),mappings:snap.mappings};
      const files={'draft.md':enc.encode(snap.text)};
      if (!draft) {
        const clipboard=await formatted(snap,false),portable=await formatted(snap,true);
        files['versions/formatted.html']=enc.encode(`<!doctype html><meta charset="utf-8">${portable}`);
        files['versions/clipboard.html']=enc.encode(clipboard);
        const div=document.createElement('div');div.innerHTML=WechatRenderer.render(snap.text,snap.styleSnapshot);
        files['versions/clipboard.txt']=enc.encode(div.textContent||'');
      }
      const result = await commitFiles(snap,draft,files,JSON.stringify(meta));
      if (snap.id===doc.id) {
        if (!draft) doc.publishedSignature=sig;
        if (revision===snap.rev) { savedRevision=revision;syncDirty();$('saveState').textContent=draft?(snap.missing.length?t('草稿已保存 · 图片待处理','Draft saved · images pending'):t('草稿已保存','Draft saved')):t('已保存','Saved'); }
      }
      return {result,files,snap};
    } catch(e) {syncDirty(true);$('saveState').textContent=t('保存失败','Save failed');status(errorText(e),true);throw e;}
  }
  function references(text=$('input').value,style=doc.styleSnapshot) {const box=document.createElement('div');box.innerHTML=WechatRenderer.render(text,style);return [...new Set([...box.querySelectorAll('img[data-asset]')].map(i=>i.dataset.asset))];}
  async function resolveImages() {const failures=[];for(const source of references()){if(sourceURL(source))continue;if(!/^https:\/\//i.test(source)){failures.push(source);continue}try{const result=await toolbox.network.image(source), bytes=await downloadTransfer(result),id=addAsset(bytes,result.mime,source.split('/').pop()||'image');doc.mappings[source]=id;}catch{failures.push(source)}}render();return failures;}
  function showProblems(failures) {$('problems').hidden=!failures.length;$('problemList').replaceChildren();for(const source of failures){let row=document.createElement('div');row.className='problem-row';let name=document.createElement('span');name.textContent=source;let replace=document.createElement('button');replace.textContent=t('替换图片','Replace');replace.onclick=()=>{let input=document.createElement('input');input.type='file';input.accept='image/png,image/jpeg,image/gif,image/webp';input.onchange=async()=>{let f=input.files[0];if(!f)return;try{doc.mappings[source]=addAsset(new Uint8Array(await f.arrayBuffer()),f.type,f.name);setDirty();render();row.remove();if(!$('problemList').children.length)$('problems').hidden=true;status(t('已替换，请再次保存。','Replaced. Save again.'))}catch{status(t('图片格式或大小不受支持。','Unsupported image or size.'),true)}};input.click()};row.append(name,replace);$('problemList').append(row);}}
  async function save(copy=false,allowIncomplete=false) {if(!$('input').value.trim())return status(t('请先输入文章。','Enter an article first.'),true);clearTimeout(timer);if(copy)setCopyState('busy');document.querySelectorAll('.toolbar button, #manageStyles, #togglePreview, #insertImage, #clear, #retry, #saveIncomplete').forEach(b=>b.disabled=true);$('input').readOnly=true;$('theme').disabled=true;try{if(!doc.title&&!WechatRenderer.inferTitle($('input').value)){const title=await requestTitle();if(!title)return;doc.title=title;doc.titleIsManual=true}await locationReady;if(!folder)await choose(true);status(t('正在检查并保存图片…','Checking and saving images…'));const missing=allowIncomplete?references().filter(source=>!sourceURL(source)):await resolveImages();if(missing.length&&!allowIncomplete){pendingIntent=copy;showProblems(missing);status(t('部分图片未能留存，请重试或替换。','Some images could not be saved. Retry or replace them.'),true);return}showProblems([]);const snap=snapshot(missing);const result=await queue(()=>persist(false,snap));if(copy&&result){const html=await upload(result.files['versions/clipboard.html']);let text;try{text=await upload(result.files['versions/clipboard.txt']);await toolbox.clipboard.writeRichText({html,text});setCopyState('copied');}catch(e){await toolbox.transfer.discard(html).catch(()=>{});if(text)await toolbox.transfer.discard(text).catch(()=>{});throw e}}status(missing.length?t('已保存不完整版本，部分图片仍为外链或缺失。','Incomplete version saved; some images remain external or missing.'):(copy?t('已保存并复制；请粘贴到公众号后台检查。','Saved and copied. Check the result in WeChat.'):t('文章和图片已保存。','Article and images saved.')),missing.length>0);}catch(e){if(e.code!=='cancelled')status(errorText(e),true)}finally{document.querySelectorAll('.toolbar button, #manageStyles, #togglePreview, #insertImage, #clear, #retry, #saveIncomplete').forEach(b=>b.disabled=false);$('input').readOnly=false;$('theme').disabled=false;if(copy&&copyState==='busy')setCopyState('idle')}}
  $('save').onclick=()=>save(false);$('copy').onclick=()=>save(true);$('retry').onclick=()=>save(!!pendingIntent);$('saveIncomplete').onclick=()=>save(!!pendingIntent,true);
  async function openArticle(item, rev=null) {
    try {
      if (item.titleInspection) await item.titleInspection;
      if (!await protectCurrent()) return;
      if (rev) await toolbox.archive.checkpoint(item.id);
      const info=await toolbox.archive.read({id:item.id,path:'article.json',...(rev?{revision:rev}:{})});
      const sourceRevision=info.revision || rev;
      const metadata=dec.decode(await downloadTransfer(info)), meta=JSON.parse(metadata);
      const text=dec.decode(await readFile('draft.md',item.id,sourceRevision));
      const manual=meta.titleIsManual===true || meta.title!==item.title;
      const next={id:item.id,title:manual?item.title:'',titleIsManual:manual,originals:meta.originals||[],htmlOriginal:meta.htmlOriginal||'',textOriginal:meta.textOriginal||'',rawName:meta.rawName||'',rawOriginal:null,assets:{},mappings:meta.mappings||{},publishedSignature:meta.publishedSignature||'',styleSnapshot:meta.styleSnapshot?WechatStyles.validate(meta.styleSnapshot):WechatStyles.builtin(meta.theme)};
      if (next.rawName) next.rawOriginal=await readFile('original/source.md',item.id,sourceRevision);
      for (const asset of meta.assets||[]) {
        const bytes=await readFile(`images/${asset.id}.${assetExt(asset.mime)}`,item.id,sourceRevision);
        next.assets[asset.id]={...asset,bytes};
      }
      for (const asset of Object.values(next.assets)) asset.url=URL.createObjectURL(new Blob([asset.bytes],{type:asset.mime}));
      if (!rev && sourceRevision) next.savedFiles={revision:sourceRevision,reusable:{...originalFiles(next),'article.json':metadata}};
      releaseAssets();doc=next;setPreviewMode(false);$('input').value=text;refreshThemes();revision++;
      if (rev) setDirty(); else {savedRevision=revision;syncDirty();$('saveState').textContent=t('已保存','Saved');}
      $('editorView').hidden=false;$('libraryView').hidden=true;document.querySelector('.toolbar').hidden=false;selected=null;emptyDetail();showProblems([]);render();
    } catch (e) {status(errorText(e),true);}
  }
  function emptyDetail() {detail.replaceChildren();detail.hidden=true;}
  async function inspectLegacyTitle(item) {
    const oldTitle=item.title,meta=JSON.parse(dec.decode(await readFile('article.json',item.id)));
    if(meta.titleIsManual===true||meta.title!==oldTitle)return;
    const text=dec.decode(await readFile('draft.md',item.id));
    if(item.title!==oldTitle||!WechatRenderer.isMisidentifiedCodeTitle(text,oldTitle))return;
    item.displayTitle=WechatRenderer.inferTitle(text)||t('未命名文章','Untitled article');
    if(selected===item){showDetail(item);await refreshList();}
  }
  function updatePagination(total) { const size=Number($('pageSize').value);pageCount=Math.max(1,Math.ceil(total/size));page=Math.min(page,pageCount);$('articleCount').textContent=t(`共 ${total} 篇`,`${total} articles`);$('pageInfo').textContent=t(`第 ${page} / ${pageCount} 页`,`Page ${page} / ${pageCount}`);$('previousPage').disabled=page<=1;$('nextPage').disabled=page>=pageCount; }
  let articleSnapshot = null;
  function invalidateArticleList() {
    articleSnapshot = null;
    listRequest++;
  }
  async function articles() {
    if (!articleSnapshot) articleSnapshot = toolbox.archive.list();
    const pending = articleSnapshot;
    try { return await pending; }
    catch (error) { if (articleSnapshot === pending) articleSnapshot = null; throw error; }
  }
  function selectArticle(item) {
    selected = item;
    if (!item) { emptyDetail(); return; }
    showDetail(item);
    item.titleInspection = inspectLegacyTitle(item).catch(error => {
      if (selected === item) status(errorText(error), true);
    });
  }
  async function refreshList() {
    const request = ++listRequest, rows = $('articles');
    function showEmpty(text) {
      const note = document.createElement('div');
      note.className = 'empty-state'; note.textContent = text; rows.replaceChildren(note);
    }
    if (!folder) {
      updatePagination(0); showEmpty(t('选择保存目录后，文章会显示在这里。', 'Choose a save folder to see your articles here.'));
      return;
    }
    try {
      const all = await articles();
      if (request !== listRequest) return;
      if (selected) {
        const current = all.find(item => item.id === selected.id);
        if (current !== selected) selectArticle(current);
      }
      const term = $('search').value.trim().toLowerCase();
      const matches = all.filter(item => item.title.toLowerCase().includes(term));
      updatePagination(matches.length); rows.replaceChildren();
      if (!matches.length) {
        showEmpty(term ? t('没有找到匹配的文章。', 'No matching articles.') : t('还没有保存的文章。', 'No saved articles yet.'));
        return;
      }
      const size = Number($('pageSize').value);
      for (const item of matches.slice((page - 1) * size, page * size)) {
        const wrap = document.createElement('div'); wrap.className = 'article-item';
        const row = document.createElement('button');
        row.className = 'article-row' + (selected === item ? ' selected' : '');
        row.setAttribute('aria-expanded', String(selected === item));
        const title = document.createElement('strong'); title.textContent = item.displayTitle || item.title;
        const time = document.createElement('small'); time.textContent = new Date((item.updatedAt + 978307200) * 1000).toLocaleString();
        const arrow = document.createElement('span'); arrow.className = 'article-chevron'; arrow.setAttribute('aria-hidden', 'true'); arrow.textContent = '›';
        row.append(title, time, arrow);
        row.onclick = () => { selectArticle(selected === item ? null : item); refreshList(); };
        wrap.append(row);
        if (selected === item) { detail.hidden = false; wrap.append(detail); }
        rows.append(wrap);
      }
    } catch (error) {
      if (request !== listRequest) return;
      updatePagination(0); showEmpty(errorText(error)); status(errorText(error), true);
    }
  }
  async function showArticleImages(item) {
    dialog(t('关联图片','Related images'),t('正在读取图片…','Loading images…'),null,t('关闭','Close'),null);
    imageDialogOpen=true;
    const request=imageDialogRequest, gallery=$('dialogImages');
    function imageError(figure) {const note=document.createElement('p');note.dataset.zh='此图片无法读取或已损坏。';note.dataset.en='This image could not be read or is damaged.';note.textContent=t(note.dataset.zh,note.dataset.en);figure.append(note);positionDialog();}
    try {
      const meta=JSON.parse(dec.decode(await readFile('article.json',item.id)));
      if(request!==imageDialogRequest)return;
      const assets=meta.assets||[];
      $('dialogMessage').textContent=assets.length?'':t('没有图片','No images');$('dialogMessage').hidden=assets.length>0;gallery.hidden=!assets.length;
      for(const asset of assets) {
        if(request!==imageDialogRequest)return;
        const figure=document.createElement('figure');gallery.append(figure);
        try {
          const bytes=await readFile(`images/${asset.id}.${assetExt(asset.mime)}`,item.id);
          if(request!==imageDialogRequest)return;
          const url=URL.createObjectURL(new Blob([bytes],{type:asset.mime})),img=document.createElement('img');imageDialogURLs.push(url);img.alt=t('文章图片','Article image');
          img.onload=()=>{if(request===imageDialogRequest)positionDialog();};
          img.onerror=()=>{if(request===imageDialogRequest){img.remove();imageError(figure);}};
          figure.prepend(img);img.src=url;
        } catch {if(request!==imageDialogRequest)return;imageError(figure);}
      }
      positionDialog();
    } catch(e) {if(request!==imageDialogRequest)return;$('dialogMessage').textContent=errorText(e);$('dialogMessage').hidden=false;positionDialog();}
  }
  function showDetail(item){const container=detail;container.hidden=false;container.replaceChildren();const content=document.createElement('div');content.className='detail-content';const h=document.createElement('h3');h.textContent=item.displayTitle||item.title;const p=document.createElement('p');p.textContent=t('原稿、编辑稿、排版结果及图片随文章保存。','Originals, drafts, formatted output and images are stored together.');const buttons=document.createElement('div');buttons.className='detail-actions';function action(label,fn){let b=document.createElement('button');b.textContent=label;b.onclick=fn;buttons.append(b)}action(t('继续编辑','Continue editing'),()=>openArticle(item));action(t('查看原稿','Original'),async()=>{try{const meta=JSON.parse(dec.decode(await readFile('article.json',item.id)));dialog(t('原始文章','Original article'),(meta.originals||[]).join('\n\n---\n\n')||t('没有原稿','No original'),null,t('关闭','Close'),null)}catch(e){status(errorText(e),true)}});action(t('查看图片','Images'),()=>showArticleImages(item));action(t('查看版本','Versions'),async()=>{try{let versions=await toolbox.archive.versions(item.id);content.querySelector('.version-list')?.remove();const list=document.createElement('div');list.className='version-list';for(const v of versions){let b=document.createElement('button');b.className='article-row';b.textContent=new Date((v.updatedAt+978307200)*1000).toLocaleString();b.onclick=()=>dialog(t('恢复此版本？','Restore this version?'),t('当前已保存内容将保留，恢复内容会在编辑器中打开。','The current saved content is retained; the version opens in the editor.'),t('恢复','Restore'),t('返回','Back'),()=>openArticle(item,v.revision));list.append(b)}content.append(list)}catch(e){status(errorText(e),true)}});action(t('重命名','Rename'),()=>dialog(t('重命名文章','Rename article'),'',t('保存','Save'),t('返回','Back'),async value=>{if(!value.trim())return;try{await toolbox.archive.rename(item.id,value.trim());invalidateArticleList();item.title=value.trim();item.displayTitle=null;if(doc.id===item.id){doc.title=item.title;doc.titleIsManual=true}showDetail(item);refreshList()}catch(e){status(errorText(e),true)}},item.displayTitle===t('未命名文章','Untitled article')?'':(item.displayTitle||item.title),null,value=>!!value.trim(),true));action(t('删除文章','Delete article'),()=>dialog(t('删除这篇文章？','Delete this article?'),t('将删除此文章的原稿、版本及受管图片，用户原文件不会删除。','The original snapshots, versions, and managed images will be deleted. Your source files remain.'),t('删除','Delete'),t('保留','Keep'),async()=>{try{if(doc.id===item.id){clearTimeout(timer);await writing}await toolbox.archive.remove(item.id);invalidateArticleList();if(doc.id===item.id){releaseAssets();doc=fresh();refreshThemes();$('input').value='';revision++;savedRevision=revision;render();syncDirty();$('saveState').textContent=''}selected=null;emptyDetail();await refreshList()}catch(e){status(errorText(e),true)}}));content.append(h,p,buttons);container.append(content);readFile('article.json',item.id).then(data=>{const meta=JSON.parse(dec.decode(data));if(selected?.id===item.id&&(meta.missing||[]).length)p.textContent=t('不完整版本：部分图片未留存，请重新打开并替换。','Incomplete version: some images are missing. Reopen and replace them.')}).catch(()=>{})}
  let pageSizeChanged=false, pageSizeWrites=Promise.resolve();
  toolbox.storage.readText('preferences/page-size.txt').then(value=>{if(!pageSizeChanged&&['10','20','50'].includes(value)){$('pageSize').value=value;if(!$('libraryView').hidden)refreshList()}}).catch(()=>status(t('无法读取每页条数设置。','Could not read the page size setting.'),true));
  $('library').onclick=async()=>{invalidateArticleList();$('editorView').hidden=true;document.querySelector('.toolbar').hidden=true;$('libraryView').hidden=false;if(!$('status').classList.contains('error'))status('');if(!selected)emptyDetail();await locationReady;await refreshList()};$('back').onclick=()=>{$('libraryView').hidden=true;$('editorView').hidden=false;document.querySelector('.toolbar').hidden=false};$('search').oninput=()=>{page=1;refreshList()};$('pageSize').onchange=()=>{pageSizeChanged=true;page=1;const value=$('pageSize').value;pageSizeWrites=pageSizeWrites.catch(()=>{}).then(()=>toolbox.storage.writeText('preferences/page-size.txt',value)).catch(()=>status(t('无法保存每页条数设置。','Could not save the page size setting.'),true));refreshList()};$('previousPage').onclick=()=>{if(page>1){page--;refreshList()}};$('nextPage').onclick=()=>{if(page<pageCount){page++;refreshList()}};
  const locationReady=toolbox.archive.location().then(value=>{folder=value;updateFolder();if(folder&&revision!==savedRevision&&$('input').value.trim()){clearTimeout(timer);timer=setTimeout(()=>queue(()=>persist(true)).catch(()=>{}),1500)}}).catch(e=>{locationError=e;updateFolder();status(errorText(e),true)});render();
})();
