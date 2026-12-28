import { test } from 'node:test';
import assert from 'node:assert/strict';
import { webcrypto } from 'node:crypto';
import { handle, indiaDate } from './worker.mjs';
globalThis.crypto ??= webcrypto;
const now = new Date('2026-12-27T19:00:00Z');
const id = '12345678-1234-4123-8123-123456789abc';
const input = { id, capturedAt: now.toISOString(), locationCapturedAt: now.toISOString(),
  latitude: 18.7, longitude: 73.8, accuracy: 12, amountPaise: 120050,
  fuelType: 'CNG', vehicleNumber: 'MH 12 AB 1234', pumpName: 'Test pump', address: 'Chakan', driverName: 'Forged', driverId: 'admin' };
class Bucket {
  objects = new Map();
  async head(key) { return this.objects.get(key) || null; }
  async get(key) { return this.head(key); }
  async put(key, body, options = {}) {
    if (options.onlyIf && this.objects.has(key)) return null;
    const value = { key, body, customMetadata: options.customMetadata }; this.objects.set(key, value); return value;
  }
  async delete(key) { this.objects.delete(key); }
  async list(options) { return { objects: [...this.objects.values()].filter(o => o.key.startsWith(options.prefix)), truncated: false }; }
}
function setup(dispatches = [{driverId:'driver',dispatchDate:'2026-12-28',status:'assigned',vehicleNo:'MH 12 AB 1234'}]) {
 const env = { SUPABASE_URL: 'https://db.test', SUPABASE_ANON_KEY: 'test', FUEL_BUCKET: new Bucket() };
 const fetcher = async url => {
   if (new URL(url).searchParams.get('role') === 'eq.delivery_dispatch') {
     assert.equal(new URL(url).searchParams.get('phone'),'eq.driver');
     const offset=Number(new URL(url).searchParams.get('offset'));
     return Response.json(dispatches.slice(offset, offset+500).map(d=>({password:JSON.stringify(d)})));
   }
   const key = new URL(url).searchParams.get('id').slice(3);
   const users = { driver: {id:'driver', name:'Driver One', role:'driver', password:'secret:::meta', isActive:true},
    admin: {id:'admin', name:'Admin', role:'superAdmin', password:'secret', isActive:true},
    office: {id:'office', name:'Office', role:'office', password:'secret', isActive:true},
    inactive: {id:'inactive', name:'Inactive', role:'driver', password:'secret', isActive:false},
    cfg_vehicles: {password: JSON.stringify({items:['MH 12 AB 1234'],updatedAt:now.toISOString()})} };
   return Response.json(users[key] ? [users[key]] : []);
 };
 const request = (path, role='driver', method='GET', data=input, password='secret') => {
   const headers = role ? {'x-staff-auth': Buffer.from(JSON.stringify({id:role,password,role:'superAdmin'})).toString('base64')} : {};
   let body;
   if (method === 'POST') { body = new FormData(); body.append('entry', JSON.stringify(data)); body.append('photo',new Blob([new Uint8Array([255,216,255,224,0,1,2])]),'fuel.jpg'); }
   return handle(new Request('https://fuel.test'+path,{method,headers,body}),env,fetcher,now);
 };
 return {env,request};
}
test('IST date rolls at India midnight', () => {
 assert.equal(indiaDate('2026-12-27T18:29:59Z'),'2026-12-27');
 assert.equal(indiaDate('2026-12-27T18:30:00Z'),'2026-12-28');
});
test('unauthenticated, wrong credentials, inactive and office denied', async () => {
 const {request}=setup();
 for (const role of [null,'inactive']) assert.equal((await request('/entries',role)).status,401);
 assert.equal((await request('/vehicles','driver','GET',input,'wrong')).status,401);
 assert.equal((await request('/entries','office')).status,403);
});
test('driver can upload but cannot list, retrieve or delete any photo', async () => {
 const {request,env}=setup();
 assert.equal((await request('/entries','driver','POST')).status,201);
 const key=`entries/2026-12-28/${id}.jpg`;
 const saved=JSON.parse(env.FUEL_BUCKET.objects.get(key).customMetadata.entry);
 assert.equal(saved.driverId,'driver'); assert.equal(saved.driverName,'Driver One');
 for (const [path,method] of [['/entries','GET'],[`/entries/2026-12-28/${id}/photo`,'GET'],[`/entries/2026-12-28/${id}`,'DELETE']]) {
   assert.equal((await request(path,'driver',method)).status,403);
 }
});
test('admin date list, private photo and delete; retry cannot resurrect deleted receipt', async () => {
 const {request}=setup(); await request('/entries','driver','POST');
 assert.equal((await (await request('/entries?date=2026-12-27','admin')).json()).entries.length,0);
 const list=await (await request('/entries','admin')).json(); assert.equal(list.entries.length,1);
 const photo=await request(`/entries/2026-12-28/${id}/photo`,'admin'); assert.equal(photo.status,200); assert.match(photo.headers.get('cache-control'),/no-store/);
 assert.equal((await request('/entries','admin','POST')).status,403);
 assert.equal((await request(`/entries/2026-12-28/${id}`,'admin','DELETE')).status,200);
 assert.equal((await request(`/entries/2026-12-28/${id}/photo`,'admin')).status,404);
 assert.equal((await request('/entries','driver','POST')).status,409);
});
test('retries are idempotent; changed entries cannot overwrite a saved entry', async () => {
 const {request,env}=setup(); await request('/entries','driver','POST');
 assert.equal((await request('/entries','driver','POST')).status,200);
 assert.equal(env.FUEL_BUCKET.objects.size,1);
 assert.equal((await request('/entries','driver','POST',{...input,amountPaise:2})).status,409);
});
test('station name is optional for new uploads and old clients remain compatible', async () => {
 for (const pumpName of [undefined, '', 'Test pump']) {
   const {request,env}=setup();
   assert.equal((await request('/entries','driver','POST',{...input,pumpName})).status,201);
   const saved=JSON.parse(env.FUEL_BUCKET.objects.get(`entries/2026-12-28/${id}.jpg`).customMetadata.entry);
   assert.equal(saved.pumpName,pumpName || '');
 }
});
test('invalid amount, oversized pump, unlisted vehicle, stale GPS and null payload rejected', async () => {
 const {request}=setup();
 for (const data of [null,{...input,amountPaise:0},{...input,amountPaise:1.2},{...input,pumpName:'x'.repeat(121)},{...input,vehicleNumber:'UNKNOWN'}, {...input,accuracy:151},{...input,locationCapturedAt:'2026-12-25T00:00:00Z'}]) {
   assert.equal((await request('/entries','driver','POST',data)).status,400);
 }
 assert.equal((await request('/entries?date=2026-02-30','admin')).status,400);
});

test('vehicles come from this driver dispatch assignments', async () => {
 const {request}=setup(); assert.deepEqual((await (await request('/vehicles')).json()).vehicles,['MH 12 AB 1234']);
});

test('unassigned driver gets no fleet fallback and cannot submit', async () => {
 const {request}=setup([]);
 assert.deepEqual((await (await request('/vehicles')).json()).vehicles,[]);
 assert.equal((await request('/entries','driver','POST')).status,400);
});
test('latest dispatch day excludes old, future, cancelled and other drivers; delivered stays usable', async () => {
 const dispatches=[
  {driverId:'driver',dispatchDate:'2026-12-25',status:'assigned',vehicleNo:'OLD'},
  {driverId:'driver',dispatchDate:'2026-12-28T00:00:00.000',status:'delivered_paid',vehicleNo:'MH 12 AB 1234'},
  {driverId:'driver',dispatchDate:'2026-12-28',status:'assigned',vehicleNo:'MH 12 AB 1234'},
  {driverId:'driver',dispatchDate:'2026-12-28',status:'cancelled',vehicleNo:'CANCELLED'},
  {driverId:'driver',dispatchDate:'2026-12-29',status:'assigned',vehicleNo:'FUTURE'},
  {driverId:'another-id',dispatchDate:'2026-12-28',status:'assigned',vehicleNo:'OTHER'},
 ];
 const {request}=setup(dispatches);
 assert.deepEqual((await (await request('/vehicles')).json()).vehicles,['MH 12 AB 1234']);
 assert.equal((await request('/entries','driver','POST',{...input,vehicleNumber:'OLD'})).status,400);
 assert.equal((await request('/entries','driver','POST')).status,201);
 dispatches.splice(0,dispatches.length);
 assert.equal((await request('/entries','driver','POST')).status,200,'confirmed upload retry survives reassignment');
});
test('assignments paginate and do not expose old vehicle when latest assignment is cancelled', async () => {
 const dispatches=Array.from({length:501},()=>({driverId:'driver',dispatchDate:'2026-12-25',status:'assigned',vehicleNo:'OLD'}));
 dispatches.push({driverId:'driver',dispatchDate:'2026-12-28',status:'cancelled',vehicleNo:'NEW'});
 const {request}=setup(dispatches);
 assert.deepEqual((await (await request('/vehicles')).json()).vehicles,[]);
});
