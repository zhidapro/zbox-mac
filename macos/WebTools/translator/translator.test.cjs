const {test} = require('node:test');
const assert = require('node:assert/strict');
const T = require('./providers.js'), Session = require('./session.js');
const tick = () => new Promise(r => setImmediate(r));
const custom = (id='custom-a', overrides={}) => ({id,name:'My translator',model:'test-model',url:'https://example.com/v1/chat/completions',authentication:'apiKey',ready:true,revision:1,maxTokens:4096,tokenParameter:'max_tokens',messageMode:'separate',...overrides});
const settings = (models=[custom()], channels=models.map(m=>m.id).join(',')) => ({channels,userModels:JSON.stringify(models)});
function deferred() { let resolve, reject; const promise = new Promise((a,b)=>{resolve=a;reject=b;});return {promise,resolve,reject}; }
test('edits publish only the latest text so rendering never resets an IME composition',()=>{
  const observed=[];
  const session=new Session({}, {}, ()=>observed.push(session.text));
  for(const value of ['n','ni','你','你好','你好吗']){
    observed.length=0;session.edit(value);
    assert.ok(observed.length>0);assert.ok(observed.every(text=>text===value));
  }
});
test('language direction, grapheme and byte limits',()=>{
  assert.deepEqual(T.direction('你好','auto','smart'),{from:'zh',to:'en'});
  assert.deepEqual(T.direction('日本語です','auto','smart'),{from:'ja',to:'zh'});
  assert.deepEqual(T.direction('Hello','auto','smart'),{from:'auto',to:'zh'});
  assert.deepEqual(T.direction('Hello','en','ja'),{from:'en',to:'ja'});
  assert.throws(()=>T.validate('  '));assert.throws(()=>T.validate('a'.repeat(3001)));
  assert.throws(()=>T.validate('👨‍👩‍👧‍👦'.repeat(600))); // fewer than 3,000 graphemes, over byte budget
});
test('clipboard opt-in and trusted open; late reads cannot replace edits',async()=>{
  let reads=0,calls=0;const pending=deferred();
  const session=new Session({clipboard:{readText:()=>{reads++;return pending.promise;}}},{translate:async()=>{calls++;return 'result';}});
  await session.open({id:'1',readClipboard:true});assert.equal(reads,0);
  session.configure({readClipboardOnOpen:'true'});
  await session.open({id:'2',readClipboard:false});assert.equal(reads,0);
  const open=session.open({id:'3',readClipboard:true});session.edit('my draft');pending.resolve('clipboard');await open;
  assert.equal(session.text,'my draft');assert.equal(calls,0);
});
test('empty clipboard never retranslates old input; newer opens supersede old reads',async()=>{
  const a=deferred(),b=deferred();let n=0,calls=0;
  const session=new Session({clipboard:{readText:()=>++n===1?a.promise:b.promise}},{translate:async()=>{calls++;return 'result';}});
  session.configure({readClipboardOnOpen:'true'});session.edit('existing');
  const first=session.open({id:'a',readClipboard:true}),second=session.open({id:'b',readClipboard:true});
  b.resolve('  ');await second;a.resolve('old clipboard');await first;
  assert.equal(session.text,'existing');assert.equal(calls,0);
});
test('same clipboard request reuses success/in-flight; failed provider retries independently',async()=>{
  const calls=[];let rejectBing=true;
  const session=new Session({clipboard:{readText:async()=>'Hello'}},{translate:async p=>{calls.push(p.id);if(p.id==='bing'&&rejectBing)throw {code:'rate_limited'};return '你好';}});
  session.configure({readClipboardOnOpen:'true',channels:'youdao,bing'});
  await session.open({id:'1',readClipboard:true});await tick();
  assert.equal(session.cards[0].status,'success');assert.equal(session.cards[1].status,'error');
  rejectBing=false;await session.open({id:'2',readClipboard:true});await tick();
  assert.deepEqual(calls,['youdao','bing','bing']);
  await session.open({id:'3',readClipboard:true});assert.equal(calls.length,3);
  session.edit('New text');assert.notEqual(session.cards[0].key,session.signature());session.retry('youdao');assert.equal(calls.length,3);
});
test('maximum three concurrent cards, cancellation and removal preserve successful results',async()=>{
  const pending=[];let calls=0;
  const session=new Session({}, {translate:()=>{calls++;const d=deferred();pending.push(d);return d.promise;}});
  session.configure(settings([custom(),custom('custom-b')],'youdao,bing,custom-a,custom-b'));session.edit('Hello');session.translate();
  assert.equal(calls,3);assert.equal(session.cards[3].status,'queued');pending[0].resolve('你好');await tick();assert.equal(calls,4);
  session.configure({channels:'bing'});assert.equal(session.cards[0].text,'你好');assert.equal(session.cards[1].status,'stopped');
  pending.slice(1).forEach(p=>p.resolve('late'));await tick();assert.equal(session.cards[1].text,'');session.retry('youdao');assert.equal(calls,4);
});
test('disabling clipboard or closing invalidates pending read',async()=>{
  for(const action of ['disable','close']){const d=deferred();let calls=0;
    const session=new Session({clipboard:{readText:()=>d.promise}},{translate:async()=>{calls++;return 'result';}});
    session.configure({readClipboardOnOpen:'true'});const open=session.open({id:'1',readClipboard:true});
    if(action==='close')session.close();else session.configure({readClipboardOnOpen:'false'});
    d.resolve('late');await open;assert.equal(session.text,'');assert.equal(calls,0);
  }
});
test('default target updates without translating; duplicate open does not duplicate pending requests',async()=>{
  const pending=deferred();let calls=0;
  const session=new Session({clipboard:{readText:async()=>'Hello'}},{translate:()=>{calls++;return pending.promise;}});
  session.configure({readClipboardOnOpen:'true',defaultTarget:'ja'});
  assert.equal(session.target,'ja');assert.equal(calls,0);
  await session.open({id:'1',readClipboard:true});await session.open({id:'2',readClipboard:true});assert.equal(calls,1);
  session.configure({readClipboardOnOpen:'true',defaultTarget:'ko'});assert.equal(calls,1);assert.equal(session.target,'ko');
  pending.resolve('late translation');await tick();assert.equal(session.cards[0].text,'');
});
test('only Youdao defaults on; explicit empty and removed legacy IDs never fall back',()=>{
  assert.deepEqual(T.channels({}).map(p=>p.id),['youdao']);
  assert.deepEqual(T.providers.map(p=>p.id),['youdao','bing']);
  for(const channels of ['', 'glm47,glm4,spark,hunyuan'])assert.deepEqual(T.channels({channels}),[]);
  assert.deepEqual(T.channels(settings([custom()],'')),[]);
});
test('custom requests use stored model, revision, configured token parameter and message mode',async()=>{
  for(const mode of ['separate','single'])for(const parameter of ['max_tokens','max_completion_tokens']){
    const model=custom('custom-remote',{messageMode:mode,tokenParameter:parameter});let observed;
    const client=T.createClient({request:async req=>{observed=req;return {status:200,text:JSON.stringify({choices:[{message:{content:'Hello'}}]})};},cancel:async()=>{}});
    assert.equal(await client.translate(T.channels(settings([model]))[0],'你好','zh','en',new AbortController().signal),'Hello');
    const body=JSON.parse(observed.body);assert.equal(observed.endpoint,model.id);assert.equal(observed.revision,1);
    assert.equal(body.model,model.model);assert.equal(body.stream,false);assert.equal(body[parameter],4096);
    assert.equal(body.messages.length,mode==='single'?1:2);assert.equal(observed.url,undefined);assert.equal(observed.headers,undefined);
  }
});
test('generic service errors preserve bounded codes but never leak upstream text',async()=>{
  const cases=[[400,'request_invalid'],[401,'unauthorized'],[403,'request_forbidden'],[404,'model_unavailable'],[429,'rate_limited'],[503,'service_unavailable']];
  for(const [status,code] of cases)for(const upstream of [{error:{code:'blocked',message:'private secret'}},{code:'<script>private secret</script>'},'<html>private secret</html>']){
    const client=T.createClient({request:async()=>({status,text:typeof upstream==='string'?upstream:JSON.stringify(upstream)}),cancel:async()=>{}});
    await assert.rejects(client.translate(T.channels(settings())[0],'Hello','en','zh',new AbortController().signal),e=>e.code===code&&!JSON.stringify(e).includes('private secret'));
  }
});
test('custom generation never automatically retries and cancellation wins over a late response',async()=>{
  let calls=0,cancels=0;const wait=deferred(),control=new AbortController();
  const client=T.createClient({request:()=>{calls++;return wait.promise;},cancel:async()=>{cancels++;}});
  const result=client.translate(T.channels(settings())[0],'Hello','en','zh',control.signal);
  control.abort();wait.resolve({status:503,text:'unavailable'});
  await assert.rejects(result,e=>e.code==='cancelled');assert.equal(calls,1);assert.equal(cancels,1);
  const failed=T.createClient({request:async()=>{calls++;throw {code:'timeout'};},cancel:async()=>{}});
  await assert.rejects(failed.translate(T.channels(settings())[0],'Hello','en','zh',new AbortController().signal),e=>e.code==='timeout');assert.equal(calls,2);
});
test('empty, invalid and truncated custom model responses are failures',async()=>{
  for(const [text,code] of [['<html/>','invalid_response'],[JSON.stringify({choices:[{message:{content:''}}]}),'empty_response'],[JSON.stringify({choices:[{message:{content:'partial'},finish_reason:'length'}]}),'output_too_large'],[JSON.stringify({choices:[{message:{content:'x'.repeat(12289)}}]}),'output_too_large']]){
    const client=T.createClient({request:async()=>({status:200,text}),cancel:async()=>{}});
    await assert.rejects(client.translate(T.channels(settings())[0],'Hello','en','zh',new AbortController().signal),e=>e.code===code);
  }
});
test('saving, renaming, and changing configuration never translates by itself',async()=>{
  const pending=deferred();let calls=0;const session=new Session({}, {translate:()=>{calls++;return pending.promise;}});
  session.configure(settings());session.edit('Hello');assert.equal(calls,0);session.translate();assert.equal(calls,1);
  const signature=session.signature();session.configure(settings([custom('custom-a',{name:'Renamed'})]));
  assert.equal(session.signature(),signature);assert.equal(session.cards[0].provider.zh,'Renamed');assert.equal(session.cards[0].status,'loading');
  session.configure(settings([custom('custom-a',{revision:2})]));assert.notEqual(session.signature(),signature);assert.equal(session.cards[0].status,'stopped');
  pending.resolve('late old model');await tick();assert.equal(session.cards[0].text,'');assert.equal(calls,1);
  session.retry('custom-a');assert.equal(calls,1);
});
test('credential removal and deletion revoke queued requests without selecting another service',async()=>{
  for(const next of [settings([custom('custom-a',{ready:false,revision:2})],''),settings([], '')]){
    const pending=deferred();let calls=0;const session=new Session({}, {translate:()=>{calls++;return pending.promise;}});
    session.configure(settings());session.edit('Hello');session.translate();session.configure(next);
    pending.resolve('late');await tick();session.translate();assert.equal(calls,1);assert.equal(session.cards[0].text,'');assert.equal(session.note,'no_channels');
  }
});
test('missing custom key never calls transport, while a local model can omit it',async()=>{
  let calls=0;const session=new Session({}, {translate:async()=>{calls++;return 'Hello';}});
  session.configure(settings([custom('custom-a',{ready:false})]));session.edit('你好');session.translate();await tick();assert.equal(calls,0);assert.equal(session.cards[0].error,'credential_missing');
  session.configure(settings([custom('custom-a',{authentication:'none',ready:true,revision:2})]));session.translate();await tick();assert.equal(calls,1);
});
test('single-card retry is isolated and an old cancelled attempt cannot overwrite the new one',async()=>{
  const old=deferred(),fresh=deferred();let calls=0;
  const session=new Session({}, {translate:()=>++calls===1?old.promise:fresh.promise});
  session.configure(settings());session.edit('你好');session.translate();session.stop('custom-a');session.retry('custom-a');
  old.reject({code:'cancelled'});await tick();assert.equal(session.cards[0].status,'loading');
  fresh.resolve('new translation');await tick();assert.equal(session.cards[0].text,'new translation');assert.equal(calls,2);
});
