(() => {
  'use strict';
  const $ = id => document.getElementById(id), T = window.Translator, bridge = window.toolbox;
  let english = false, session, toast = '', composing = false;
  const copied = new Map();
  const t = (zh,en) => english ? en : zh;
  const languages = [['zh','中文','Chinese'],['en','英语','English'],['ja','日语','Japanese'],['ko','韩语','Korean'],['fr','法语','French'],['de','德语','German'],['es','西班牙语','Spanish'],['ru','俄语','Russian']];
  const name = id => { const entry = languages.find(x => x[0] === id); return entry ? entry[english ? 2 : 1] : t('自动识别','Auto-detect'); };
  const errors = {
    empty:['请先输入要翻译的文本。','Enter some text first.'], too_large:['文本超过 3,000 字符或 12 KiB，请缩短后重试。','Text exceeds 3,000 characters or 12 KiB. Please shorten it.'],
    clipboard_loaded:['已从剪贴板填入并翻译。','Clipboard text loaded for translation.'],
    credential_missing:['请先在设置中填写此渠道的个人密钥。','Add your personal API key for this service in Settings.'], credential_or_request_invalid:['无法读取密钥，请检查钥匙串或重新配置。','Cannot read the key. Check Keychain or configure it again.'],
    unauthorized:['服务拒绝请求，请检查密钥或稍后重试。','Request denied. Check your key or try again later.'], rate_limited:['此渠道请求过于频繁或额度不足，请稍后重试。','Service rate or quota limit reached. Try again later.'],
    access_denied:['服务平台返回接口访问权限不足，请检查账户与密钥的接口、模型授权。','The provider reports insufficient API access. Check API and model permissions for your account and key.'],
    request_forbidden:['服务拒绝访问，请检查代理/VPN、网络出口及账户访问限制。仅凭 403 无法判断密钥或模型权限。','Access was denied. Check your proxy/VPN, network route and account restrictions. HTTP 403 alone does not identify a key or model permission issue.'],
    model_unavailable:['接口路径或模型不存在，请检查地址和模型 ID。','Endpoint or model not found. Check the URL and model ID.'],
    request_invalid:['服务不接受当前参数，请检查模型配置与高级选项。','The service rejected these parameters. Check model configuration and advanced options.'],
    quota_exceeded:['服务账户余额或额度不足，请在服务平台检查账户状态。','The service account has insufficient balance or quota. Check your account with the provider.'],
    model_busy:['当前模型访问量过大，请稍后重试或在设置中选择其他渠道。','This model is busy. Retry later or select another service in Settings.'],
    key_product_mismatch:['此 API Key 仅适用于编程套餐，请在设置中填写开放平台 API Key。','This API key is restricted to a coding plan. Add an Open Platform API key in Settings.'],
    content_rejected:['服务未接受本次翻译内容，请调整文本后重试。','The service rejected this content. Edit the text and retry.'],
    invalid_response:['模型未返回可用译文，请稍后重试。','The model did not return a valid translation. Please retry.'],
    service_unavailable:['此渠道服务暂时不可用，请稍后重试。','This service is temporarily unavailable. Please retry later.'],
    network_error:['无法连接翻译服务，请检查网络后重试。','Cannot connect to the translation service. Check your connection and retry.'],
    configuration_changed:['模型配置已更改，请重新翻译。','Model configuration changed. Translate again.'],
    address_denied:['接口地址不在支持范围内，请使用公网 HTTPS 或本机回环地址。','Use public HTTPS or a local loopback endpoint.'],
    tls_error:['服务证书验证失败，请检查接口地址。','Server certificate validation failed. Check the endpoint URL.'],
    redirect_denied:['接口返回重定向，请填写最终请求地址。','The endpoint redirected the request. Enter the final request URL.'],
    local_unavailable:['本机模型服务未启动，或端口不正确。','The local model server is offline or the port is incorrect.'],
    timeout:['翻译请求超时，请稍后重试。','The translation request timed out. Please retry later.'],
    web_changed:['暂时无法解析此渠道的结果，网页接口可能已调整。','This service’s response could not be read. Its web interface may have changed.'],
    cancelled:['已停止，可重试。','Stopped. You can retry.'], output_too_large:['译文超过长度限制，未显示不完整内容。','Translation exceeds the output limit; partial content was not shown.'],
    no_channels:['请在设置中选择至少一个翻译渠道。','Select at least one service in Settings.'], permission_denied:['读取未获允许，已保留当前输入。可使用 ⌘V 粘贴。','Read was not permitted. Input was preserved; paste with ⌘V.']
  };
  const message = code => errors[code]?.[english ? 1 : 0] || t('翻译未完成，请稍后重试。','Translation could not be completed. Please retry later.');
  function element(tag, className, text) { const e = document.createElement(tag); if(className)e.className = className;if(text !== undefined)e.textContent=text;return e; }
  function button(text, action, disabled=false) { const b=element('button','',text); b.disabled=disabled;b.onclick=action;return b; }
  const input=$('input'), mirror=$('input-mirror'), caret=$('input-caret');
  let caretFrame=0;
  function updateCaret() {
    cancelAnimationFrame(caretFrame);
    caretFrame=requestAnimationFrame(()=>{
      caret.hidden=true;
      if (document.activeElement !== input || !document.hasFocus() || input.selectionStart !== input.selectionEnd) return;
      // Include the remaining text so words wrap exactly as they do in the textarea.
      mirror.textContent=input.value.slice(0,input.selectionStart);
      const marker=element('span','',input.value.slice(input.selectionStart) || '\u200b');
      mirror.append(marker);
      const rect=marker.getClientRects()[0];
      input.classList.toggle('custom-caret',!!rect);
      if (!rect) return;
      const bounds=mirror.getBoundingClientRect(), height=parseFloat(getComputedStyle(input).fontSize);
      caret.style.left=(rect.left-bounds.left-input.scrollLeft)+'px';
      caret.style.top=(rect.top-bounds.top-input.scrollTop+(rect.height-height)/2)+'px';
      caret.style.height=height+'px';
      caret.hidden=false;
      caret.getAnimations().forEach(animation=>{animation.currentTime=0;});
    });
  }
  for(const event of ['input','select','selectionchange','scroll','focus','blur','keyup','pointerup','compositionupdate','compositionend'])input.addEventListener(event,updateCaret);
  document.addEventListener('selectionchange',updateCaret);
  window.addEventListener('focus',updateCaret);window.addEventListener('blur',updateCaret);
  const caretResize=new ResizeObserver(updateCaret);caretResize.observe(input);
  window.addEventListener('pagehide',()=>{cancelAnimationFrame(caretFrame);caretResize.disconnect();});
  function render() {
    if (!session) return;
    if (!composing && $('input').value !== session.text) $('input').value = session.text;
    updateCaret();
    $('source').value=session.source; $('target').value=session.target;
    const count = [...new Intl.Segmenter(undefined,{granularity:'grapheme'}).segment(session.text)].length;
    $('count').textContent = count.toLocaleString() + ' / 3,000';
    const oversized = count > 3000 || new TextEncoder().encode(session.text).length > 12288;
    $('count').classList.toggle('over',oversized); $('translate').disabled = !session.text.trim() || oversized || !T.channels(session.settings).length;
    const selected = T.channels(session.settings), d = T.direction(session.text,session.source,session.target);
    $('direction').textContent = name(d.from) + ' → ' + name(d.to);
    $('services').textContent = t('文本将发送至：','Text will be sent to: ') + (selected.length ? selected.map(p => p[english?'en':'zh']).join(' · ') : t('尚未选择渠道','No services selected'));
    $('note').textContent = toast || (session.note ? message(session.note) : '');
    $('note').classList.toggle('info', !toast && session.note === 'clipboard_loaded');
    $('stop').disabled = !session.cards.some(c => ['loading','queued'].includes(c.status));
    $('results').replaceChildren();
    if (!session.cards.length) {
      const empty=element('div','empty'),img=element('img');img.src='icon.png';img.alt='';empty.append(img,element('h2','',selected.length?t('等待你的第一句话','Start with a few words'):t('请选择翻译渠道','Choose a translation service')),element('p','',selected.length?t('输入或粘贴文本，按 ⌘Enter 开始翻译。','Type or paste text, then press ⌘Enter.'):message('no_channels')));$('results').append(empty);
    }
    for (const card of session.cards) {
      const stale = card.key !== session.signature(), box=element('article','result' + (card.provider.key?' ai':'')), head=element('div','result-head');
      head.append(element('span','symbol',card.provider.key?'AI':card.provider.id==='youdao'?'译':'B'),element('strong','',card.provider[english?'en':'zh']),element('span','badge',stale?t('原文或设置已更改','Input or settings changed'):card.provider.key?t('模型翻译','AI translation'):t('网页翻译','Web translation')));box.append(head);
      if (card.provider.key) head.querySelector('strong').title = card.provider.model + ' · ' + card.provider.url;
      if (card.status === 'loading') { box.append(element('div','skeleton'),element('div','skeleton')); }
      else box.append(element('p',card.status === 'error'?'error':'',card.status === 'success'?card.text:card.status==='queued'?t('等待翻译…','Waiting…'):message(card.status==='stopped'?'cancelled':card.error)));
      if (card.status === 'error' && card.errorInfo) box.append(element('small','',`HTTP ${card.errorInfo.status}` + (card.errorInfo.providerCode ? ` · ${t('服务错误码','Service code')} ${card.errorInfo.providerCode}` : '')));
      const actions=element('div','result-footer');
      actions.append(element('small','',card.status==='success'?`${(card.ms/1000).toFixed(1)} s`:''));
      if (['loading','queued'].includes(card.status)) actions.append(button(t('停止','Stop'),()=>session.stop(card.provider.id)));
      else if (card.status !== 'success') actions.append(button(t('重试','Retry'),()=>session.retry(card.provider.id),stale || !selected.some(p=>p.id===card.provider.id)));
      if (card.status === 'success') actions.append(button(t('作为原文','Use as source'),()=>{session.edit(card.text,card.to,card.from === 'auto'?'smart':card.from);$('input').focus();}),button(copied.has(card)?t('已复制','Copied'):t('复制','Copy'),async()=>{
        try {
          await bridge.clipboard.writeText(card.text);
          clearTimeout(copied.get(card));
          copied.set(card,setTimeout(()=>{copied.delete(card);render();},2000));render();
        } catch { notify(t('复制失败，请重试。','Copy failed. Please retry.')); }
      }));
      box.append(actions);$('results').append(box);
    }
    bridge.lifecycle.setDirty(!!session.text).catch(()=>{});
  }
  function notify(text) { toast=text;render();setTimeout(()=>{toast='';render();},2500); }
  function context(value) {
    document.documentElement.dataset.skin = ['clear-sky', 'warm-workbench', 'rose-white', 'lavender', 'minimal'].includes(value.skin) ? value.skin : 'classic';
    document.documentElement.dataset.theme = value.theme;
    english=value.language==='en';document.documentElement.lang=english?'en':'zh-CN';document.body.classList.toggle('dark',value.theme==='dark');
    document.querySelectorAll('[data-zh]').forEach(e=>e.textContent=e.dataset[english?'en':'zh']);
    $('input').placeholder=t('在这里输入，或按 ⌘V 粘贴文本…','Type here, or paste text with ⌘V…');
    for(const id of ['source','target']){const list=id==='source'?[['auto','自动识别','Auto-detect'],...languages]:[['smart','智能互译','Smart direction'],...languages];$(id).replaceChildren(...list.map(([value,zh,en])=>new Option(t(zh,en),value)));$(id).value=session?.[id] || (id==='source'?'auto':'smart');}
    render();
  }
  if (!bridge) { context({language:'zh-CN',theme:'light'});$('note').textContent='请从 zbox 打开此轻应用。浏览器预览不连接翻译服务。';$('translate').disabled=true;return; }
  session = new window.TranslationSession(bridge,T.createClient(bridge.network,window.CryptoJS),render);
  $('input').addEventListener('compositionstart',()=>{composing=true;session.clipboardRevision++;});
  $('input').addEventListener('compositionend',()=>{composing=false;session.edit($('input').value);render();});
  $('input').addEventListener('input',()=>{toast='';session.edit($('input').value);});
  for(const id of ['source','target'])$(id).addEventListener('change',()=>session.edit(session.text,$('source').value,$('target').value));
  $('clear').onclick=()=>{session.edit('');session.cards=[];render();$('input').focus();};
  $('swap').onclick=()=>{const d=T.direction(session.text,session.source,session.target);session.edit(session.text,d.to,d.from==='auto'?'smart':d.from);$('source').value=session.source;$('target').value=session.target;};
  $('translate').onclick=()=>{session.note='';session.translate();};$('stop').onclick=()=>session.stop();
  document.addEventListener('keydown',e=>{if(e.metaKey&&e.key==='Enter'&&!composing&&!e.isComposing&&e.keyCode!==229){e.preventDefault();session.translate();}});
  window.addEventListener('pagehide',()=>{copied.forEach(clearTimeout);copied.clear();session.close();});
  bridge.onContextChanged(context);bridge.settings.onChanged(s=>session.configure(s));
  Promise.all([bridge.getContext(),bridge.settings.get()]).then(([c,s])=>{session.configure(s);context(c);bridge.lifecycle.onOpen(event=>session.open(event));}).catch(()=>notify(t('初始化失败，请重新打开轻应用。','Initialization failed. Please reopen the app.')));
})();
