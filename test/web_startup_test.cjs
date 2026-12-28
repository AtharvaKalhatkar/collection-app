const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const source = fs.readFileSync('web/sw.js', 'utf8');
function worker({ cached, network, failStorage = false, hangStorage = false } = {}) {
  const handlers = {}, requests = [], opened = [], background = [], messages = [];
  const response = () => new Response('app bytes', {headers: {'content-type':'text/javascript'}});
  vm.runInNewContext(source, {
    self: { location: { origin: 'https://example.test' }, registration: {scope:'https://example.test/'},
      clients: {get: async () => ({postMessage: m => messages.push(m)})},
      addEventListener: (n, f) => handlers[n] = f },
    URL, Response, Headers, AbortController, TransformStream, Date, console,
    setTimeout: (fn, ms) => setTimeout(fn, Math.min(ms, 15)), clearTimeout,
    caches: {open: async name => {
      opened.push(name);
      if (failStorage) throw Error('quota');
      if (hangStorage) return new Promise(() => {});
      return {match:async () => cached,put:async () => {}};
    }},
    fetch: async (...args) => { requests.push(args); return network ? network(...args) : response(); }
  });
  return { requests, opened, messages, async request(path, mode = 'cors') {
    let result;
    handlers.fetch({request:{method:'GET',url:'https://example.test/'+path,mode}, clientId:'test',
      respondWith:p => result=p,waitUntil:p => background.push(p)});
    return result;
  }, flush: () => Promise.all(background) };
}
test('cached release code opens without a network wait', async () => {
  const cached = new Response('cached app');
  const w = worker({cached, network: () => new Promise(() => {})});
  assert.equal(await w.request('main.dart.js'),cached);
  assert.equal(w.requests.length,0);
});
test('missing cache downloads app and streaming progress preserves every byte', async () => {
  const w=worker(); const response=await w.request('main.dart.js');
  assert.equal(await response.text(),'app bytes'); await w.flush();
  assert.equal(w.messages.at(-1).bytes,9); assert.equal(w.requests.length,1);
});
test('quota errors and hanging cache storage do not block app download', async () => {
  for (const option of [{failStorage:true},{hangStorage:true}]) {
    const w=worker(option); assert.equal(await (await w.request('main.dart.js')).text(),'app bytes');
  }
});
test('stalled bootstrap network falls back to cached current release within deadline', async () => {
  const cached=new Response('current bootstrap');
  const w=worker({cached,network:()=>new Promise(()=>{})});
  assert.equal(await w.request('flutter_bootstrap.js'),cached);
  assert.equal(w.requests[0][1].cache,'no-store');
});
test('offline empty shell returns an error rather than hanging',async()=>{
  const w=worker({network:()=>Promise.reject(Error('offline'))});
  assert.equal((await w.request('index.html','navigate')).type,'error');
});
test('bootstrap headers arriving without a body also fall back to cached code',async()=>{
  const cached=new Response('complete cached bootstrap');
  const w=worker({cached,network:async()=>new Response(new ReadableStream({start(){}}))});
  assert.equal(await w.request('flutter_bootstrap.js'),cached);
});
test('fonts use release cache; display engine remains reusable across deployments',async()=>{
  const a=worker({cached:new Response('font')});await a.request('assets/fonts/MaterialIcons-Regular.otf');
  const b=worker({cached:new Response('wasm')});await b.request('canvaskit/chromium/canvaskit.wasm');
  assert.match(a.opened[0],/^daily-collection-pwa-/);
  assert.match(b.opened[0],/^daily-collection-engine-/);
});
test('service-worker takeover never reloads before the first frame or clears user data',async()=>{
  const html=fs.readFileSync('web/index.html','utf8');
  const script=html.match(/<script>([\s\S]*?)<\/script>/)[1];
  const swHandlers={},handlers={};let reloads=0;
  const store={getItem:()=>null,setItem:()=>{},removeItem:()=>{}};
  const window={location:{href:'https://example.test/',reload:()=>reloads++,replace:()=>{}},addEventListener:(n,f)=>handlers[n]=f};
  const document={querySelector:()=>({textContent:''}),getElementById:()=>({style:{}}),addEventListener:()=>{}};
  vm.runInNewContext(script, {window,document,navigator:{serviceWorker:{controller:{},
    addEventListener:(n,f)=>swHandlers[n]=f,getRegistrations:async()=>[],
    register:async()=>({update:async()=>{}})}}, URL,console,localStorage:store,sessionStorage:store,
    setTimeout:()=>1,clearTimeout:()=>{},setInterval:()=>1,
    fetch:async()=>({ok:true,json:async()=>({deploy_id:'new'})})});
  swHandlers.controllerchange();assert.equal(reloads,0);
  window.__flutterFirstFramePainted=true;swHandlers.controllerchange();assert.equal(reloads,1);
  swHandlers.controllerchange();assert.equal(reloads,1);
  assert.ok(!script.includes('caches.delete('));assert.ok(!script.includes('localStorage.clear'));
});
test('bootstrap reports progress, runs app, and catches engine failure',async()=>{
  const code=fs.readFileSync('web/flutter_bootstrap.js','utf8').replace('{{flutter_js}}','').replace('{{flutter_build_config}}','');
  for(const fail of [false,true]) {
    const statuses=[];let options,ran=false;
    vm.runInNewContext(code,{URL,console:{error:()=>{}},window:{location:{href:'https://example.test/?app-retry=123'},setAppBootStatus:(...s)=>statuses.push(s)},
      _flutter:{buildConfig:{builds:[{mainJsPath:'main.dart.js'}]},loader:{load:o=>{options=o;return Promise.resolve();}}}});
    await options.onEntrypointLoaded({initializeEngine:async()=>{if(fail)throw Error('GPU');return{runApp:async()=>{ran=true;}};}});
    assert.equal(ran,!fail);assert.equal(statuses.at(-1)[1]===true,fail);
  }
});
